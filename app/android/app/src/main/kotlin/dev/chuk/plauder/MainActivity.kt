package dev.chuk.plauder

import android.content.ComponentName
import android.content.Intent
import android.provider.Settings
import android.text.TextUtils
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "plauder/app")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "accessibilityEnabled" -> result.success(accessibilityEnabled())
                    "openAccessibilitySettings" -> {
                        startActivity(
                            Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(null)
                    }
                    "bubbleScale" -> result.success(
                        bubblePrefs().getFloat("scale", 1f).toDouble()
                    )
                    "setBubbleScale" -> {
                        val v = (call.arguments as? Number)?.toFloat() ?: 1f
                        bubblePrefs().edit().putFloat("scale", v).apply()
                        result.success(null)
                    }
                    "resetBubblePosition" -> {
                        bubblePrefs().edit().remove("x").remove("y").apply()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun bubblePrefs() =
        getSharedPreferences(PlauderAccessibilityService.PREFS, MODE_PRIVATE)

    private fun accessibilityEnabled(): Boolean {
        val me = ComponentName(this, PlauderAccessibilityService::class.java)
        val enabled = Settings.Secure.getString(
            contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
        ) ?: return false
        val split = TextUtils.SimpleStringSplitter(':')
        split.setString(enabled)
        for (s in split) {
            if (ComponentName.unflattenFromString(s) == me) return true
        }
        return false
    }
}
