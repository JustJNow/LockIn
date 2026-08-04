package com.joppebergmans.buzzee.blocker

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import java.time.ZoneId

/**
 * Rebuilds the current window's usage from `UsageStatsManager`.
 *
 * The AccessibilityService only sees what happens while it is alive. Android
 * restarts it after a reboot, an app update, or a low-memory kill — and without
 * this, every restart would hand back a full untouched quota. Replaying the
 * system's own event log is the only way to know what happened while we were
 * not running.
 *
 * Runs once per window per rule, tracked via [BlockerStore.isReconciled].
 */
class UsageReconciler(context: Context) {

    private val appContext = context.applicationContext
    private val usageStatsManager =
        appContext.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager

    fun reconcile(
        store: BlockerStore,
        nowMillis: Long,
        zone: ZoneId = ZoneId.systemDefault(),
    ) {
        val rules = store.rules()
        if (rules.isEmpty()) return

        // Group by window type so each distinct window is queried once.
        for (window in rules.map { it.window }.distinct()) {
            val windowStart = QuotaEngine.windowStart(nowMillis, window, zone)
            if (store.isReconciled(window, windowStart)) continue

            val trackedPackages = rules.filter { it.window == window }
                .map { it.packageName }
                .toSet()

            val measured = foregroundSeconds(trackedPackages, windowStart, nowMillis)
            for ((packageName, seconds) in measured) {
                // Raise, never lower: the live ticker may already have counted
                // more than the system log has flushed.
                store.raiseTo(packageName, window, windowStart, seconds)
            }
            store.markReconciled(window, windowStart)
        }
    }

    /**
     * Foreground seconds per package between [from] and [to], by pairing
     * resume/pause events.
     *
     * A package already foreground when the window opened has no resume event
     * inside the range, so its first pause is counted from [from].
     */
    private fun foregroundSeconds(
        packages: Set<String>,
        from: Long,
        to: Long,
    ): Map<String, Int> {
        if (packages.isEmpty()) return emptyMap()

        val totals = mutableMapOf<String, Long>()
        val openedAt = mutableMapOf<String, Long>()

        val events = usageStatsManager.queryEvents(from, to)
        val event = UsageEvents.Event()

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val packageName = event.packageName ?: continue
            if (packageName !in packages) continue

            when (event.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED ->
                    openedAt[packageName] = event.timeStamp

                UsageEvents.Event.ACTIVITY_PAUSED,
                UsageEvents.Event.ACTIVITY_STOPPED,
                -> {
                    val start = openedAt.remove(packageName) ?: from
                    totals[packageName] = (totals[packageName] ?: 0L) +
                        (event.timeStamp - start).coerceAtLeast(0L)
                }
            }
        }

        // Anything still open at `to` is counted up to now.
        for ((packageName, start) in openedAt) {
            totals[packageName] = (totals[packageName] ?: 0L) + (to - start).coerceAtLeast(0L)
        }

        return totals.mapValues { (_, millis) -> (millis / 1000L).toInt() }
    }
}
