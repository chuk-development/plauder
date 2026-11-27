package dev.chuk.plauder

import android.accessibilityservice.AccessibilityService
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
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
    }

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var wm: WindowManager? = null
    private var bubble: BubbleView? = null
    private var params: WindowManager.LayoutParams? = null
    private var target: AccessibilityNodeInfo? = null
    private var userOffsetY = 0
    private val hideLater = Runnable { hideBubble() }
    private var netCallback: ConnectivityManager.NetworkCallback? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        Log.i(TAG, "service connected")
        wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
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
        channel = MethodChannel(e.dartExecutor.binaryMessenger, "plauder/service")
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

    private fun showBubble(node: AccessibilityNodeInfo) {
        val r = Rect()
        node.getBoundsInScreen(r)
        val size = dp(52)
        val screenH = resources.displayMetrics.heightPixels
        val y = (r.bottom - size + userOffsetY).coerceIn(dp(24), screenH - size - dp(24))

        val existing = bubble
        if (existing != null) {
            params?.let {
                it.y = y
                runCatching { wm?.updateViewLayout(existing, it) }
            }
            return
        }
        val v = BubbleView(this)
        val p = WindowManager.LayoutParams(
            size, size,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = dp(6)
            this.y = y
        }
        attachTouch(v, p)
        runCatching { wm?.addView(v, p) }.onSuccess {
            bubble = v
            params = p
        }.onFailure { Log.w(TAG, "bubble failed", it) }
    }

    private fun hideBubble() {
        val b = bubble ?: return
        if (b.state == BubbleView.State.RECORDING || b.state == BubbleView.State.BUSY) return
        runCatching { wm?.removeView(b) }
        bubble = null
        params = null
    }

    /** Tap = start/stop. Drag = move the bubble up or down. */
    private fun attachTouch(v: BubbleView, p: WindowManager.LayoutParams) {
        var downY = 0f
        var startY = 0
        var moved = false
        v.setOnTouchListener { _, e ->
            when (e.action) {
                MotionEvent.ACTION_DOWN -> {
                    downY = e.rawY
                    startY = p.y
                    moved = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dy = (e.rawY - downY).toInt()
                    if (abs(dy) > dp(8)) moved = true
                    if (moved) {
                        p.y = startY + dy
                        runCatching { wm?.updateViewLayout(v, p) }
                    }
                }
                MotionEvent.ACTION_UP -> {
                    if (moved) userOffsetY += p.y - startY else onTap(v)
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
                        toast(msg ?: "Aufnahme ging nicht")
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
                        toast(msg ?: "Fehler")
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
                        toast("Gespeichert. Bitte in Plauder anmelden.")
                    }
                    map?.get("blocked") == "payment" -> {
                        v.state = BubbleView.State.SAVED
                        toast("Gespeichert. Kein Guthaben auf dem chuk.chat-Konto.")
                    }
                    else -> {
                        // Saved locally, the queue sends it when the network
                        // is back. Never lost.
                        v.state = BubbleView.State.SAVED
                        toast("Gespeichert. Wird gesendet, sobald Netz da ist.")
                    }
                }
            }
            override fun error(code: String, msg: String?, d: Any?) {
                v.state = BubbleView.State.IDLE
                toast(msg ?: "Fehler")
            }
            override fun notImplemented() {
                v.state = BubbleView.State.IDLE
            }
        })
    }

    private fun toast(m: String) = main.post { Toast.makeText(this, m, Toast.LENGTH_SHORT).show() }

    // --- writing into the field ---------------------------------------------

    private fun insert(raw: String) {
        if (Build.VERSION.SDK_INT >= 33 && insertViaInputMethod(raw)) return
        val node = target?.let { if (it.refresh()) it else null }
            ?: findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
        if (node != null && node.isEditable && insertViaSetText(node, raw)) return
        // Last way: clipboard + paste. Text is also on the clipboard then.
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("Plauder", raw))
        if (node?.performAction(AccessibilityNodeInfo.ACTION_PASTE) != true) {
            toast("Text liegt in der Zwischenablage")
        }
    }

    private fun spaced(before: CharSequence?, text: String): String {
        val prev = before?.lastOrNull() ?: return text
        return if (prev.isWhitespace() || text.firstOrNull()?.isWhitespace() == true) text else " $text"
    }

    private fun insertViaInputMethod(raw: String): Boolean {
        if (Build.VERSION.SDK_INT < 33) return false
        val ic = inputMethod?.currentInputConnection ?: return false
        val st = runCatching { ic.getSurroundingText(1, 0, 0) }.getOrNull()
        val before = st?.let {
            val end = it.selectionStart.coerceIn(0, it.text.length)
            it.text.subSequence(0, end)
        }
        ic.commitText(spaced(before, raw), 1, null)
        return true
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
