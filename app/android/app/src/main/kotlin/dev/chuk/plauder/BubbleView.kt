package dev.chuk.plauder

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.Drawable
import android.view.View
import android.view.animation.LinearInterpolator
import androidx.core.content.ContextCompat

/** The round mic bubble next to the focused text field. */
class BubbleView(context: Context) : View(context) {
    enum class State { IDLE, RECORDING, BUSY, SAVED }

    var state = State.IDLE
        set(v) {
            field = v
            if (v == State.RECORDING || v == State.BUSY) anim.start() else anim.cancel()
            invalidate()
        }

    /** 0..1, loudness of the mic, drives the ring while recording. */
    var level = 0f
        set(v) {
            field = v.coerceIn(0f, 1f)
            invalidate()
        }

    private val ink = Color.parseColor("#1B1A17")
    private val lilac = Color.parseColor("#6B4FBB")
    private val ringColor = Color.parseColor("#CBB9FF")
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val arc = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
        color = Color.WHITE
    }
    private val mic: Drawable = ContextCompat.getDrawable(context, R.drawable.ic_mic)!!
    private val stop: Drawable = ContextCompat.getDrawable(context, R.drawable.ic_stop)!!
    private val saved: Drawable = ContextCompat.getDrawable(context, R.drawable.ic_saved)!!
    private var phase = 0f
    private val anim = ValueAnimator.ofFloat(0f, 1f).apply {
        duration = 1100
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener {
            phase = it.animatedValue as Float
            invalidate()
        }
    }

    override fun onDraw(c: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val cx = w / 2
        val cy = h / 2
        val r = minOf(w, h) / 2 * 0.72f
        val d = resources.displayMetrics.density

        if (state == State.RECORDING) {
            ring.color = ringColor
            ring.alpha = (160 * (1 - phase)).toInt()
            ring.strokeWidth = 3 * d
            c.drawCircle(cx, cy, r + (4 + 10 * maxOf(level, phase * 0.6f)) * d, ring)
        }

        fill.color = if (state == State.RECORDING) lilac else ink
        fill.setShadowLayer(6 * d, 0f, 2 * d, Color.argb(70, 0, 0, 0))
        c.drawCircle(cx, cy, r, fill)

        val icon = when (state) {
            State.RECORDING -> stop
            State.SAVED -> saved
            else -> mic
        }
        if (state == State.BUSY) {
            arc.strokeWidth = 2.5f * d
            val s = r * 0.5f
            c.drawArc(RectF(cx - s, cy - s, cx + s, cy + s), phase * 360f, 270f, false, arc)
        } else {
            val s = (r * 0.95f).toInt()
            icon.setBounds((cx - s / 2).toInt(), (cy - s / 2).toInt(), (cx + s / 2).toInt(), (cy + s / 2).toInt())
            icon.draw(c)
        }
    }

    override fun onDetachedFromWindow() {
        anim.cancel()
        super.onDetachedFromWindow()
    }
}
