package com.joppebergmans.lockin

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log

/**
 * PHASE 2.5 SPIKE — THROWAWAY CODE. Do not extend.
 *
 * Exists only to answer one question ahead of building the real blocker in
 * Phase 6: does polling UsageStatsManager reliably detect the current
 * foreground app on this device, including once the app is backgrounded?
 * There is no foreground service here on purpose — that correctness (and
 * the battery-exemption/Doze handling it requires) is Phase 6's job. This
 * is a plain Handler loop tied to the main thread's Looper, so it keeps
 * running only as long as the process itself stays alive; exactly when it
 * stops under Doze is the de-risking data point this spike is for.
 *
 * Detection is logged via Log.d only — check `adb logcat -s BlockerSpike`.
 * No BlockingRules/AppUsageSamples writes happen from here.
 */
object SpikeForegroundDetector {
    private const val TAG = "BlockerSpike"
    private const val INSTAGRAM_PACKAGE = "com.instagram.android"
    private const val POLL_INTERVAL_MS = 3_000L

    private val handler = Handler(Looper.getMainLooper())
    private var lastLoggedPackage: String? = null
    private var running = false

    fun start(context: Context) {
        if (running) return
        running = true
        lastLoggedPackage = null
        Log.d(TAG, "spike started, polling every ${POLL_INTERVAL_MS}ms")
        poll(context.applicationContext)
    }

    fun stop() {
        if (!running) return
        running = false
        handler.removeCallbacksAndMessages(null)
        Log.d(TAG, "spike stopped")
    }

    private fun poll(context: Context) {
        if (!running) return

        val usageStatsManager =
            context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val end = System.currentTimeMillis()
        // A small overlap so an event landing right between two polls isn't missed.
        val start = end - POLL_INTERVAL_MS * 4

        val events = usageStatsManager.queryEvents(start, end)
        val event = UsageEvents.Event()
        var latestForegroundPackage: String? = null

        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            if (event.eventType == UsageEvents.Event.MOVE_TO_FOREGROUND) {
                latestForegroundPackage = event.packageName
            }
        }

        if (latestForegroundPackage != null && latestForegroundPackage != lastLoggedPackage) {
            lastLoggedPackage = latestForegroundPackage
            val marker = if (latestForegroundPackage == INSTAGRAM_PACKAGE) " <- INSTAGRAM" else ""
            Log.d(TAG, "foreground app changed: $latestForegroundPackage$marker")
        }

        handler.postDelayed({ poll(context) }, POLL_INTERVAL_MS)
    }
}
