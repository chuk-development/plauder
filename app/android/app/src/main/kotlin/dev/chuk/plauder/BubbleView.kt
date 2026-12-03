package dev.chuk.plauder

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.os.SystemClock
import android.view.View
import android.view.animation.LinearInterpolator
import androidx.core.content.ContextCompat

/**
 * The floating dictation bubble. Idle: a round mic button. Recording: the
 * same pill as on the Linux desktop (red dot, live level bars, elapsed time).
 * Busy: the pill with a spinner and "Writing".
 *
 * [scale] sets the size (pinch on the bubble, or Settings in the app).
 */
class BubbleView(context: Context) : View(context) {
    enum class State { IDLE, RECORDING, BUSY, SAVED }

    var onSizeWanted: ((Int, Int) -> Unit)? = null

    var scale = 1f
        set(v) {
            field = v.coerceIn(MIN_SCALE, MAX_SCALE)
            requestSize()
            invalidate()
        }

    var state = State.IDLE
        set(v) {
            val was = field
            field = v
            if (v == State.RECORDING && was != State.RECORDING) {
                levels.fill(0f)
                startedAt = SystemClock.elapsedRealtime()
            }
            if (v == State.RECORDING || v == State.BUSY) anim.start() else anim.cancel()
            requestSize()
            invalidate()
        }

    /** 0..1, loudness of the mic. Each value is one new bar on the right. */
    fun pushLevel(v: Float) {
        System.arraycopy(levels, 1, levels, 0, levels.size - 1)
        levels[levels.size - 1] = v.coerceIn(0f, 1f)
        invalidate()
    }

    val isPill get() = state == State.RECORDING || state == State.BUSY

    /** Window size in pixels for the current state and scale. */
    fun wantedSize(): Pair<Int, Int> {
        val d = resources.displayMetrics.density * scale
        return if (isPill) Pair((PILL_W * d).toInt(), (PILL_H * d).toInt())
        else Pair((ROUND * d).toInt(), (ROUND * d).toInt())
    }

    private fun requestSize() {
        val (w, h) = wantedSize()
        onSizeWanted?.invoke(w, h)
    }

    private val levels = FloatArray(22)
    private var startedAt = 0L

    // Same colours as the desktop pill (lib/ui/overlay.dart).
    private val bg = Color.parseColor("#1B1A17")
    private val fg = Color.parseColor("#F2EFE7")
    private val lilac = Color.parseColor("#CBB9FF")
    private val red = Color.parseColor("#E5675A")
    private val border = Color.argb(0x33, 255, 255, 255)

    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val bar = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = fg
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.NORMAL)
        fontFeatureSettings = "tnum"
    }
    private val arc = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        color = fg
    }
    private val mic: Drawable = ContextCompat.getDrawable(context, R.drawable.ic_mic)!!
    private val saved: Drawable = ContextCompat.getDrawable(context, R.drawable.ic_saved)!!
    private var phase = 0f
    private val anim = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 900
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener {
            phase = it.animatedValue as Float
            invalidate()
        }
    }

    override fun onDraw(c: Canvas) {
        val d = resources.displayMetrics.density * scale
        if (isPill) drawPill(c, d) else drawRound(c, d)
    }

    private fun drawRound(c: Canvas, d: Float) {
        val w = width.toFloat()
        val h = height.toFloat()
        val cx = w / 2
        val cy = h / 2
        val r = minOf(w, h) / 2 - 3 * d
        fill.color = bg
        fill.setShadowLayer(4 * d, 0f, 1.5f * d, Color.argb(90, 0, 0, 0))
        c.drawCircle(cx, cy, r, fill)
        stroke.color = border
        stroke.strokeWidth = 1 * d
        c.drawCircle(cx, cy, r, stroke)
        val icon = if (state == State.SAVED) saved else mic
        val s = (r * 1.0f).toInt()
        icon.setBounds((cx - s / 2).toInt(), (cy - s / 2).toInt(), (cx + s / 2).toInt(), (cy + s / 2).toInt())
        icon.draw(c)
    }

    private fun drawPill(c: Canvas, d: Float) {
        val w = width.toFloat()
        val h = height.toFloat()
        val inset = 2 * d
        val rect = RectF(inset, inset, w - inset, h - inset)
        val rad = rect.height() / 2
        fill.color = bg
        fill.setShadowLayer(4 * d, 0f, 1.5f * d, Color.argb(90, 0, 0, 0))
        c.drawRoundRect(rect, rad, rad, fill)
        stroke.color = border
        stroke.strokeWidth = 1 * d
        c.drawRoundRect(rect, rad, rad, stroke)

        val padX = 16 * d
        val cy = h / 2
        text.textSize = 12 * d

        if (state == State.BUSY) {
            val label = "Writing"
            val spin = 14 * d
            val gap = 10 * d
            val tw = text.measureText(label)
            val x0 = (w - (spin + gap + tw)) / 2
            arc.strokeWidth = 2 * d
            c.drawArc(RectF(x0, cy - spin / 2, x0 + spin, cy + spin / 2), phase * 360f, 252f, false, arc)
            c.drawText(label, x0 + spin + gap, cy - (text.ascent() + text.descent()) / 2, text)
            return
        }

        // Red dot.
        fill.clearShadowLayer()
        fill.color = red
        c.drawCircle(padX + 4 * d, cy, 4 * d, fill)

        // Elapsed time, right aligned.
        val secs = ((SystemClock.elapsedRealtime() - startedAt) / 1000).toInt()
        val time = "${secs / 60}:${(secs % 60).toString().padStart(2, '0')}"
        val timeW = 34 * d
        val tw = text.measureText(time)
        c.drawText(time, w - padX - tw, cy - (text.ascent() + text.descent()) / 2, text)

        // Bars between dot and time.
        val left = padX + 8 * d + 10 * d
        val right = w - padX - timeW - 10 * d
        val n = levels.size
        val step = (right - left) / n
        val bw = maxOf(2 * d, step * 0.5f)
        val maxH = 24 * d
        bar.color = lilac
        bar.strokeWidth = bw
        for (i in 0 until n) {
            val bh = maxOf(bw, levels[i] * maxH)
            val x = left + step * i + step / 2
            c.drawLine(x, cy - bh / 2 + bw / 2, x, cy + bh / 2 - bw / 2, bar)
        }
    }

    override fun onDetachedFromWindow() {
        anim.cancel()
        super.onDetachedFromWindow()
    }

    companion object {
        const val ROUND = 52f
        const val PILL_W = 208f
        const val PILL_H = 44f
        const val MIN_SCALE = 0.7f
        const val MAX_SCALE = 1.8f
    }
}
