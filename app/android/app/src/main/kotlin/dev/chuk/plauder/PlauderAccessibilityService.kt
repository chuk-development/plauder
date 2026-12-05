package dev.chuk.plauder

import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.PixelFormat
import android.net.ConnectivityManager
import android.net.Network
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Toast
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs

/**
 * Dictation in any app, the way Wispr Flow does it on Android:
 * no own keyboard. An AccessibilityService watches which text field has
 * input focus, shows a small bubble next to it, and writes the result into
 * that field (InputConnection on API 33+, else ACTION_SET_TEXT, else paste).
 *
 * Recording, the offline queue and the database run in Dart, in a headless
 * Flutter engine started here (entry point `serviceMain`).
 */
class PlauderAccessibilityService : AccessibilityService() {
    companion object {
        private const val TAG = "Plauder"
        const val PREFS = "plauder_bubble"
    }

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var wm: WindowManager? = null
    private var bubble: BubbleView? = null
    private var params: WindowManager.LayoutParams? = null
    private var target: AccessibilityNodeInfo? = null
    private lateinit var prefs: SharedPreferences
    private val prefsListener = SharedPreferences.OnSharedPreferenceChangeListener { p, key ->
        when (key) {
            "scale" -> bubble?.scale = p.getFloat("scale", 1f)
            "x", "y" -> if (!p.contains("x")) {
                // "Reset position" in the app: follow the text field again.
                target?.let { t -> bubble?.let { placeNextTo(t) } }
            }
        }
    }
    private val hideLater = Runnable { hideBubble() }
    private var netCallback: ConnectivityManager.NetworkCallback? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        Log.i(TAG, "service connected")
        wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.registerOnSharedPreferenceChangeListener(prefsListener)
        startEngine()
        watchNetwork()
    }

    /** Network back: the offline queue sends waiting dictations at once. */
    private fun watchNetwork() {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                main.post { channel?.invokeMethod("kick", null) }
            }
        }
        runCatching { cm.registerDefaultNetworkCallback(cb) }.onSuccess { netCallback = cb }
    }

    private fun startEngine() {
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationComplete(applicationContext, null)
        val e = FlutterEngine(applicationContext)
        e.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "serviceMain")
        )
        engine = e
        val ch = MethodChannel(e.dartExecutor.binaryMessenger, "plauder/service")
        // Dart sends the mic level while it records; it drives the bars.
        ch.setMethodCallHandler { call, result ->
            if (call.method == "level") {
                val v = (call.arguments as? Number)?.toFloat() ?: 0f
                bubble?.let { if (it.state == BubbleView.State.RECORDING) it.pushLevel(v) }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        channel = ch
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        if (event.packageName?.toString() == packageName) return
        if (bubble?.state == BubbleView.State.RECORDING || bubble?.state == BubbleView.State.BUSY) return
        val focus = findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (focus != null && focus.isEditable && !focus.isPassword) {
            Log.d(TAG, "editable focus in ${event.packageName}")
            target = focus
            main.removeCallbacks(hideLater)
            showBubble(focus)
        } else if (bubble != null) {
            // Short grace time: focus jumps around while a field opens.
            main.removeCallbacks(hideLater)
            main.postDelayed(hideLater, 400)
        }
    }

    override fun onInterrupt() {}

    override fun onDestroy() {
        runCatching { prefs.unregisterOnSharedPreferenceChangeListener(prefsListener) }
        hideBubble()
        netCallback?.let {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            runCatching { cm.unregisterNetworkCallback(it) }
        }
        MicService.stop(this)
        engine?.destroy()
        engine = null
        super.onDestroy()
    }

    // --- bubble --------------------------------------------------------------

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()

    private val screenW get() = resources.displayMetrics.widthPixels
    private val screenH get() = resources.displayMetrics.heightPixels

    /** Default place: at the right edge, level with the bottom of the field. */
    private fun placeNextTo(node: AccessibilityNodeInfo) {
        val v = bubble ?: return
        val p = params ?: return
        if (prefs.contains("x")) return
        val r = Rect()
        node.getBoundsInScreen(r)
        p.x = screenW - p.width - dp(6)
        p.y = r.bottom - p.height
        clampAndUpdate(v, p)
    }

    private fun clampAndUpdate(v: BubbleView, p: WindowManager.LayoutParams) {
        p.x = p.x.coerceIn(0, maxOf(0, screenW - p.width))
        p.y = p.y.coerceIn(dp(24), maxOf(dp(24), screenH - p.height - dp(24)))
        runCatching { wm?.updateViewLayout(v, p) }
    }

    private fun showBubble(node: AccessibilityNodeInfo) {
        if (bubble != null) {
            placeNextTo(node)
            return
        }
        val v = BubbleView(this)
        v.scale = prefs.getFloat("scale", 1f)
        val (w, h) = v.wantedSize()
        val p = WindowManager.LayoutParams(
            w, h,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            // No FLAG_SPLIT_TOUCH: a second finger next to the bubble still
            // reaches it, so a pinch can resize it.
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = prefs.getInt("x", screenW - w - dp(6))
            y = prefs.getInt("y", 0)
        }
        // Pill <-> round: grow or shrink away from the nearer screen edge.
        v.onSizeWanted = { nw, nh ->
            val pp = params
            if (pp != null && (pp.width != nw || pp.height != nh)) {
                val rightSide = pp.x + pp.width / 2 > screenW / 2
                if (rightSide) pp.x += pp.width - nw
                pp.y += (pp.height - nh) / 2
                pp.width = nw
                pp.height = nh
                clampAndUpdate(v, pp)
            }
        }
        attachTouch(v, p)
        runCatching { wm?.addView(v, p) }.onSuccess {
            bubble = v
            params = p
            if (!prefs.contains("x")) placeNextTo(node) else clampAndUpdate(v, p)
        }.onFailure { Log.w(TAG, "bubble failed", it) }
    }

    private fun hideBubble() {
        val b = bubble ?: return
        if (b.state == BubbleView.State.RECORDING || b.state == BubbleView.State.BUSY) return
        runCatching { wm?.removeView(b) }
        bubble = null
        params = null
    }

    /**
     * Tap = start/stop. Drag = move it anywhere (the place is kept).
     * Pinch = bigger or smaller (kept too).
     */
    private fun attachTouch(v: BubbleView, p: WindowManager.LayoutParams) {
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        var scaling = false
        val pinch = ScaleGestureDetector(this, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
            override fun onScaleBegin(d: ScaleGestureDetector): Boolean {
                scaling = true
                return true
            }
            override fun onScale(d: ScaleGestureDetector): Boolean {
                v.scale = v.scale * d.scaleFactor
                return true
            }
            override fun onScaleEnd(d: ScaleGestureDetector) {
                prefs.edit().putFloat("scale", v.scale).apply()
            }
        })
        v.setOnTouchListener { _, e ->
            pinch.onTouchEvent(e)
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX
                    downY = e.rawY
                    startX = p.x
                    startY = p.y
                    moved = false
                    scaling = false
                }
                MotionEvent.ACTION_MOVE -> {
                    if (!scaling && e.pointerCount == 1) {
                        val dx = (e.rawX - downX).toInt()
                        val dy = (e.rawY - downY).toInt()
                        if (abs(dx) > dp(8) || abs(dy) > dp(8)) moved = true
                        if (moved) {
                            p.x = startX + dx
                            p.y = startY + dy
                            clampAndUpdate(v, p)
                        }
                    }
                }
                MotionEvent.ACTION_UP -> {
                    if (moved && !scaling) {
                        prefs.edit().putInt("x", p.x).putInt("y", p.y).apply()
                    } else if (!moved && !scaling) {
                        onTap(v)
                    }
                }
            }
            true
        }
    }

    private fun buzz() {
        val vib = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator ?: return
        vib.vibrate(VibrationEffect.createOneShot(18, 120))
    }

    private fun onTap(v: BubbleView) {
        val ch = channel ?: return
        when (v.state) {
            BubbleView.State.IDLE, BubbleView.State.SAVED -> {
                target = findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: target
                MicService.start(this)
                buzz()
                v.state = BubbleView.State.RECORDING
                ch.invokeMethod("start", null, object : MethodChannel.Result {
                    override fun success(result: Any?) {}
                    override fun error(code: String, msg: String?, d: Any?) {
                        MicService.stop(this@PlauderAccessibilityService)
                        v.state = BubbleView.State.IDLE
                        toast(msg ?: "Could not record")
                    }
                    override fun notImplemented() {
                        v.state = BubbleView.State.IDLE
                    }
                })
            }
            BubbleView.State.RECORDING -> {
                buzz()
                v.state = BubbleView.State.BUSY
                ch.invokeMethod("stop", null, object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        // Mic is closed: end the microphone service now, not
                        // after the transcript.
                        MicService.stop(this@PlauderAccessibilityService)
                        val id = (result as? Number)?.toInt()
                        if (id == null) {
                            v.state = BubbleView.State.IDLE
                            return
                        }
                        awaitResult(ch, v, id)
                    }
                    override fun error(code: String, msg: String?, d: Any?) {
                        MicService.stop(this@PlauderAccessibilityService)
                        v.state = BubbleView.State.IDLE
                        toast(msg ?: "Error")
                    }
                    override fun notImplemented() {
                        MicService.stop(this@PlauderAccessibilityService)
                        v.state = BubbleView.State.IDLE
                    }
                })
            }
            BubbleView.State.BUSY -> {}
        }
    }

    private fun awaitResult(ch: MethodChannel, v: BubbleView, id: Int) {
        ch.invokeMethod("result", id, object : MethodChannel.Result {
            override fun success(result: Any?) {
                val map = result as? Map<*, *>
                val text = map?.get("text") as? String
                when {
                    text != null -> {
                        if (text.isNotBlank()) insert(text)
                        v.state = BubbleView.State.IDLE
                    }
                    map?.get("blocked") == "auth" -> {
                        v.state = BubbleView.State.SAVED
                        toast("Saved. Please sign in to Plauder.")
                    }
                    map?.get("blocked") == "payment" -> {
                        v.state = BubbleView.State.SAVED
                        toast("Saved. No credits on your chuk.chat account.")
                    }
                    else -> {
                        // Saved locally, the queue sends it when the network
                        // is back. Never lost.
                        v.state = BubbleView.State.SAVED
                        toast("Saved. Sends when you are online.")
                    }
                }
            }
            override fun error(code: String, msg: String?, d: Any?) {
                v.state = BubbleView.State.IDLE
                toast(msg ?: "Error")
            }
            override fun notImplemented() {
                v.state = BubbleView.State.IDLE
            }
        })
    }

    private fun toast(m: String) = main.post { Toast.makeText(this, m, Toast.LENGTH_SHORT).show() }

    // --- writing into the field ---------------------------------------------

    /**
     * Writes the text into the field. Each way is checked afterwards: some
     * apps report success but keep the field unchanged. When no way surely
     * worked, the text goes to the clipboard, so a long press on the field
     * can paste it.
     */
    private fun insert(raw: String) {
        if (Build.VERSION.SDK_INT >= 33) {
            when (insertViaInputMethod(raw)) {
                Inserted.YES -> return
                // Sent, but the field cannot be read back. Do not send it a
                // second time (double text), only put it on the clipboard.
                Inserted.UNSURE -> return toClipboard(raw)
                Inserted.NO -> {}
            }
        }
        val node = target?.let { if (it.refresh()) it else null }
            ?: findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (node != null && node.isEditable && insertViaSetText(node, raw)) return
        toClipboard(raw)
    }

    private fun toClipboard(raw: String) {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("Plauder", raw))
        toast("Copied. Long press the field to paste.")
    }

    private enum class Inserted { YES, NO, UNSURE }

    private fun spaced(before: CharSequence?, text: String): String {
        val prev = before?.lastOrNull() ?: return text
        return if (prev.isWhitespace() || text.firstOrNull()?.isWhitespace() == true) text else " $text"
    }

    private fun insertViaInputMethod(raw: String): Inserted {
        if (Build.VERSION.SDK_INT < 33) return Inserted.NO
        val ic = inputMethod?.currentInputConnection ?: return Inserted.NO
        val st = runCatching { ic.getSurroundingText(1, 0, 0) }.getOrNull()
        val before = st?.let {
            val end = it.selectionStart.coerceIn(0, it.text.length)
            it.text.subSequence(0, end)
        }
        val ins = spaced(before, raw)
        // commitText gives no answer here (void), so only the read back tells.
        if (runCatching { ic.commitText(ins, 1, null) }.isFailure) return Inserted.NO
        val after = runCatching { ic.getSurroundingText(ins.length, 0, 0) }.getOrNull()
            ?: return Inserted.UNSURE
        val end = after.selectionStart.coerceIn(0, after.text.length)
        return if (after.text.subSequence(0, end).toString().endsWith(ins)) Inserted.YES
        else Inserted.UNSURE
    }

    private fun insertViaSetText(node: AccessibilityNodeInfo, raw: String): Boolean {
        val current = if (node.isShowingHintText) "" else (node.text?.toString() ?: "")
        var s = node.textSelectionStart
        var e = node.textSelectionEnd
        if (s < 0 || e < 0 || s > current.length || e > current.length) {
            s = current.length
            e = current.length
        }
        val ins = spaced(current.substring(0, minOf(s, e)), raw)
        val next = current.substring(0, minOf(s, e)) + ins + current.substring(maxOf(s, e))
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, next)
        }
        if (!node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) return false
        // Some apps say yes but ignore it (or reset the field). Read it back.
        if (node.refresh() && node.text?.toString()?.contains(ins) != true) return false
        val cursor = minOf(s, e) + ins.length
        node.performAction(
            AccessibilityNodeInfo.ACTION_SET_SELECTION,
            Bundle().apply {
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, cursor)
                putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, cursor)
            }
        )
        return true
    }
}
