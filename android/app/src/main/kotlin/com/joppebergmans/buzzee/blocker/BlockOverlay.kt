package com.joppebergmans.buzzee.blocker

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Build
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.util.concurrent.TimeUnit

/**
 * The full-screen block screen, drawn over whichever app ran out of quota.
 *
 * Built in code rather than inflated: it is one centred column, and a layout
 * resource would drag in theme resolution that an overlay window does not have.
 */
class BlockOverlay(context: Context) {

    private val appContext = context.applicationContext
    private val windowManager =
        appContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager

    private var view: View? = null

    /** The package currently being blocked, or null when nothing is shown. */
    var blockedPackage: String? = null
        private set

    fun isShowing(): Boolean = view != null

    /** Whether the user has granted "Display over other apps". */
    fun canDraw(): Boolean = Settings.canDrawOverlays(appContext)

    fun show(packageName: String, appLabel: String, quotaMinutes: Int, millisUntilReset: Long) {
        if (!canDraw()) return
        // Already up for this app: refresh the countdown rather than stacking
        // a second window.
        if (view != null && blockedPackage == packageName) {
            updateCountdown(millisUntilReset)
            return
        }
        hide()

        val content = buildView(appLabel, quotaMinutes, millisUntilReset)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            // API 26+. minSdk is 26 partly for this.
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            // Focusable and not touch-modal-transparent: the overlay must
            // swallow input, or the blocked app stays usable underneath it.
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.OPAQUE,
        ).apply { gravity = Gravity.CENTER }

        try {
            windowManager.addView(content, params)
            view = content
            blockedPackage = packageName
        } catch (_: Exception) {
            // Permission revoked between canDraw() and addView, or the window
            // token died. Failing to block is bad; crashing the accessibility
            // service is worse, because then nothing blocks at all.
            view = null
            blockedPackage = null
        }
    }

    fun hide() {
        val current = view ?: return
        try {
            windowManager.removeView(current)
        } catch (_: Exception) {
            // Already detached.
        }
        view = null
        blockedPackage = null
    }

    private var countdownView: TextView? = null

    private fun updateCountdown(millisUntilReset: Long) {
        countdownView?.text = resetText(millisUntilReset)
    }

    private fun buildView(appLabel: String, quotaMinutes: Int, millisUntilReset: Long): View {
        val density = appContext.resources.displayMetrics.density
        fun dp(value: Int) = (value * density).toInt()

        return LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#F21C1B1F"))
            setPadding(dp(32), dp(32), dp(32), dp(32))
            // Consume every touch so nothing reaches the app underneath.
            isClickable = true
            isFocusable = true

            addView(
                TextView(appContext).apply {
                    text = "Time's up"
                    setTextColor(Color.WHITE)
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 30f)
                    gravity = Gravity.CENTER
                },
            )
            addView(
                TextView(appContext).apply {
                    val unit = if (quotaMinutes == 1) "minute" else "minutes"
                    text = "You've used your $quotaMinutes $unit of $appLabel."
                    setTextColor(Color.parseColor("#CCFFFFFF"))
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
                    gravity = Gravity.CENTER
                    setPadding(0, dp(12), 0, 0)
                },
            )
            addView(
                TextView(appContext).apply {
                    text = resetText(millisUntilReset)
                    setTextColor(Color.parseColor("#99FFFFFF"))
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                    gravity = Gravity.CENTER
                    setPadding(0, dp(8), 0, 0)
                    countdownView = this
                },
            )
            addView(
                Button(appContext).apply {
                    text = "Go home"
                    // The single deliberate escape hatch. An overlay with no way
                    // out means a reboot is the only exit, which turns a quota
                    // into a bricked phone.
                    setOnClickListener { goHome() }
                    val params = LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                        LinearLayout.LayoutParams.WRAP_CONTENT,
                    )
                    params.topMargin = dp(28)
                    layoutParams = params
                },
            )
        }
    }

    private fun resetText(millisUntilReset: Long): String {
        val minutes = TimeUnit.MILLISECONDS.toMinutes(millisUntilReset)
        return when {
            minutes >= 60 -> "Available again in ${minutes / 60}h ${minutes % 60}m"
            minutes >= 1 -> "Available again in $minutes min"
            else -> "Available again in under a minute"
        }
    }

    private fun goHome() {
        hide()
        val home = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        appContext.startActivity(home)
    }

    companion object {
        /** Intent that opens this app's "Display over other apps" settings page. */
        fun overlaySettingsIntent(context: Context): Intent =
            Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                android.net.Uri.parse("package:${context.packageName}"),
            ).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    // Unreachable at minSdk 26, kept so a future minSdk drop is
                    // an explicit decision rather than a silent crash.
                    action = Settings.ACTION_MANAGE_OVERLAY_PERMISSION
                }
            }
    }
}
