package dev.chuk.plauder

import android.Manifest
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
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
                    "setupState" -> result.success(setupState())
                    "openAppInfo" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.fromParts("package", packageName, null)
                            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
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

    /**
     * What the setup guide shows. `restricted`: Android 13+ blocks the
     * accessibility switch for apps that did not come from an app store
     * (APK from the browser). We cannot read that block directly, so: true
     * when the app came from no store.
     */
    private fun setupState(): Map<String, Any> {
        val installer = runCatching {
            if (Build.VERSION.SDK_INT >= 30) {
                packageManager.getInstallSourceInfo(packageName).installingPackageName
            } else {
                @Suppress("DEPRECATION")
                packageManager.getInstallerPackageName(packageName)
            }
        }.getOrNull()
        val stores = setOf("com.android.vending", "org.fdroid.fdroid", "com.aurora.store")
        val pm = getSystemService(POWER_SERVICE) as PowerManager
        return mapOf(
            "accessibility" to accessibilityEnabled(),
            "microphone" to (checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED),
            "restricted" to (Build.VERSION.SDK_INT >= 33 && installer !in stores),
            "battery" to pm.isIgnoringBatteryOptimizations(packageName),
        )
    }
}
