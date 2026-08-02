package com.joppebergmans.buzzee

import android.app.AppOpsManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.PowerManager
import android.os.Process
import android.provider.Settings
import android.text.TextUtils
import com.joppebergmans.buzzee.blocker.BlockOverlay
import com.joppebergmans.buzzee.blocker.BlockerAccessibilityService
import com.joppebergmans.buzzee.blocker.BlockerStore
import com.joppebergmans.buzzee.blocker.toJson
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {

    private val channelName = "buzzee/blocker"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissions" -> result.success(
                mapOf(
                    "usageStats" to hasUsageAccess(),
                    "overlay" to Settings.canDrawOverlays(this),
                    "accessibility" to isAccessibilityServiceEnabled(),
                    "batteryExempt" to isIgnoringBatteryOptimizations(),
                ),
            )

            "openUsageAccessSettings" ->
                result.success(launch(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)))

            "openOverlaySettings" ->
                result.success(launch(BlockOverlay.overlaySettingsIntent(this)))

            "openAccessibilitySettings" ->
                result.success(launch(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)))

            "requestBatteryExemption" -> result.success(
                launch(
                    Intent(
                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        Uri.parse("package:$packageName"),
                    ),
                ),
            )

            "installedApps" -> result.success(installedApps())

            "syncRules" -> {
                val json = call.arguments as? String
                if (json == null) {
                    result.error("bad_args", "syncRules expects a JSON array string", null)
                } else {
                    BlockerStore(this).saveRules(json)
                    result.success(null)
                }
            }

            "drainUsage" -> result.success(
                BlockerStore(this).drain(System.currentTimeMillis()).toJson(),
            )

            else -> result.notImplemented()
        }
    }

    // -- Permissions ---------------------------------------------------------

    private fun hasUsageAccess(): Boolean {
        val appOps = getSystemService(APP_OPS_SERVICE) as AppOpsManager
        val mode = appOps.unsafeCheckOpNoThrow(
            AppOpsManager.OPSTR_GET_USAGE_STATS,
            Process.myUid(),
            packageName,
        )
        return mode == AppOpsManager.MODE_ALLOWED
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
        return power.isIgnoringBatteryOptimizations(packageName)
    }

    /**
     * Whether our accessibility service is switched on.
     *
     * Read from the secure setting rather than tracked in the app, because the
     * user can turn it off in Settings at any time and we would never hear.
     */
    private fun isAccessibilityServiceEnabled(): Boolean {
        val expected = "$packageName/${BlockerAccessibilityService::class.java.name}"
        val enabled = Settings.Secure.getString(
            contentResolver,
            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ) ?: return false

        val splitter = TextUtils.SimpleStringSplitter(':')
        splitter.setString(enabled)
        return splitter.any { it.equals(expected, ignoreCase = true) }
    }

    private fun launch(intent: Intent): Boolean = runCatching {
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    }.getOrDefault(false)

    // -- App picker ----------------------------------------------------------

    /**
     * Launchable apps, for the rule picker. Backed by the `<queries>` LAUNCHER
     * filter in the manifest rather than QUERY_ALL_PACKAGES.
     *
     * Icons are shipped as PNG bytes once; Flutter caches them for the session,
     * since re-encoding every icon on each rebuild would hammer the channel.
     */
    private fun installedApps(): List<Map<String, Any?>> {
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return packageManager.queryIntentActivities(intent, 0)
            .asSequence()
            .mapNotNull { resolveInfo ->
                val activityInfo = resolveInfo.activityInfo ?: return@mapNotNull null
                val appPackage = activityInfo.packageName
                if (appPackage == packageName) return@mapNotNull null
                mapOf(
                    "packageName" to appPackage,
                    "label" to resolveInfo.loadLabel(packageManager).toString(),
                    "icon" to runCatching {
                        resolveInfo.loadIcon(packageManager).toPngBytes()
                    }.getOrNull(),
                )
            }
            .distinctBy { it["packageName"] }
            .sortedBy { (it["label"] as String).lowercase() }
            .toList()
    }

    private fun Drawable.toPngBytes(sizePx: Int = 96): ByteArray {
        val bitmap = if (this is BitmapDrawable && bitmap != null) {
            Bitmap.createScaledBitmap(bitmap, sizePx, sizePx, true)
        } else {
            Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888).also { output ->
                val canvas = Canvas(output)
                setBounds(0, 0, canvas.width, canvas.height)
                draw(canvas)
            }
        }
        return ByteArrayOutputStream().use { stream ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
            stream.toByteArray()
        }
    }
}
