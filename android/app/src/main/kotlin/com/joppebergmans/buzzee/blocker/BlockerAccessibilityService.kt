package com.joppebergmans.buzzee.blocker

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import java.time.ZoneId

/**
 * The blocker. Watches which app is in the foreground, accrues time against its
 * quota, and raises [BlockOverlay] when the quota runs out.
 *
 * An AccessibilityService rather than a polling foreground service because it is
 * event-driven — the overlay appears the moment the app opens instead of up to a
 * poll interval later — and because Android keeps it bound, so blocking survives
 * Buzzee itself being killed. It declares `canRetrieveWindowContent="false"` and
 * only asks for window-state changes: it learns package names and genuinely
 * cannot read screen content.
 */
class BlockerAccessibilityService : AccessibilityService() {

    private lateinit var store: BlockerStore
    private lateinit var overlay: BlockOverlay
    private lateinit var reconciler: UsageReconciler

    private val handler = Handler(Looper.getMainLooper())
    private val zone: ZoneId get() = ZoneId.systemDefault()

    private var currentPackage: String? = null
    private var segmentStart = 0L
    private var ticking = false

    private val ticker = object : Runnable {
        override fun run() {
            evaluate()
            if (ticking) handler.postDelayed(this, TICK_MS)
        }
    }

    /**
     * Window events stop while the screen is off, so without this a phone
     * locked on Instagram would burn its whole quota in a pocket.
     */
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    flush()
                    stopTicking()
                    overlay.hide()
                    currentPackage = null
                }
                Intent.ACTION_SCREEN_ON -> {
                    segmentStart = System.currentTimeMillis()
                }
            }
        }
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        store = BlockerStore(this)
        overlay = BlockOverlay(this)
        reconciler = UsageReconciler(this)

        registerReceiver(
            screenReceiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(Intent.ACTION_SCREEN_ON)
            },
        )

        // The service may have been restarted mid-window (reboot, app update,
        // low-memory kill). Rebuild what was used before we existed, otherwise
        // every restart is a fresh quota.
        runCatching { reconciler.reconcile(store, System.currentTimeMillis(), zone) }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val packageName = event.packageName?.toString() ?: return
        if (packageName in IGNORED_PACKAGES || packageName == getPackageName()) return
        if (packageName == currentPackage) return

        // Foreground app changed: close out the old segment before switching.
        flush()
        currentPackage = packageName
        segmentStart = System.currentTimeMillis()

        if (overlay.isShowing() && overlay.blockedPackage != packageName) overlay.hide()

        if (store.ruleFor(packageName) != null) {
            // Evaluate immediately so a package that is already over quota is
            // blocked on open rather than one tick later.
            evaluate()
            startTicking()
        } else {
            stopTicking()
        }
    }

    override fun onInterrupt() = Unit

    override fun onDestroy() {
        flush()
        stopTicking()
        if (::overlay.isInitialized) overlay.hide()
        runCatching { unregisterReceiver(screenReceiver) }
        super.onDestroy()
    }

    // -- Accounting ----------------------------------------------------------

    /** Books the time since [segmentStart] against the current app, if tracked. */
    private fun flush() {
        val packageName = currentPackage ?: return
        val rule = store.ruleFor(packageName) ?: return
        val now = System.currentTimeMillis()
        if (now <= segmentStart) return
        segmentStart += accrue(packageName, rule.window, segmentStart, now)
    }

    /**
     * Adds elapsed time to the right bucket(s), returning the milliseconds
     * actually booked.
     *
     * Two things this has to get right. A segment can straddle a window
     * boundary, so it is split rather than dumped into one bucket. And whole
     * seconds are booked while the sub-second remainder is handed back to the
     * caller — truncating every five-second tick would quietly lose up to a
     * second per tick, which is twelve minutes an hour.
     */
    private fun accrue(packageName: String, window: QuotaWindow, from: Long, to: Long): Long {
        var cursor = from
        while (cursor < to) {
            val windowStart = QuotaEngine.windowStart(cursor, window, zone)
            val windowEnd = QuotaEngine.windowEnd(cursor, window, zone)
            val sliceEnd = minOf(to, windowEnd)
            val seconds = ((sliceEnd - cursor) / 1000L).toInt()

            if (seconds > 0) store.addSeconds(packageName, window, windowStart, seconds)

            if (sliceEnd == windowEnd) {
                // Crossing a boundary: drop the sub-second tail once per hour.
                cursor = windowEnd
            } else {
                cursor += seconds * 1000L
                break
            }
        }
        return cursor - from
    }

    private fun evaluate() {
        val packageName = currentPackage ?: return
        val rule = store.ruleFor(packageName)
        if (rule == null) {
            stopTicking()
            return
        }

        flush()

        val now = System.currentTimeMillis()
        val windowStart = QuotaEngine.windowStart(now, rule.window, zone)
        val used = store.seconds(packageName, rule.window, windowStart)

        if (QuotaEngine.isExhausted(rule, used)) {
            overlay.show(
                packageName = packageName,
                appLabel = labelFor(packageName),
                quotaMinutes = rule.quotaMinutes,
                millisUntilReset = QuotaEngine.millisUntilReset(now, rule.window, zone),
            )
            // Nothing is being consumed behind a full-screen block screen.
            stopTicking()
        } else if (overlay.blockedPackage == packageName) {
            // The window rolled over while the overlay was up.
            overlay.hide()
            startTicking()
        }
    }

    private fun startTicking() {
        if (ticking) return
        ticking = true
        handler.postDelayed(ticker, TICK_MS)
    }

    private fun stopTicking() {
        ticking = false
        handler.removeCallbacks(ticker)
    }

    private fun labelFor(packageName: String): String = runCatching {
        val info = packageManager.getApplicationInfo(packageName, PackageManager.GET_META_DATA)
        packageManager.getApplicationLabel(info).toString()
    }.getOrDefault(packageName)

    private companion object {
        const val TICK_MS = 5_000L

        /**
         * The shade and other system windows raise window-state changes without
         * the foreground app actually changing. Treating them as a switch would
         * tear the overlay down while the blocked app is still on screen.
         */
        val IGNORED_PACKAGES = setOf(
            "com.android.systemui",
            "android",
        )
    }
}
