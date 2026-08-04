package com.joppebergmans.buzzee.blocker

import java.time.Instant
import java.time.ZoneId
import java.time.temporal.ChronoUnit

/** Mirrors the `QuotaWindow` enum in the Drift schema. */
enum class QuotaWindow {
    HOURLY,
    DAILY;

    companion object {
        /** Parses the lowercase form Drift's `textEnum` stores. */
        fun fromStorage(value: String): QuotaWindow =
            if (value.equals("daily", ignoreCase = true)) DAILY else HOURLY
    }
}

/**
 * One quota rule, mirroring a `blocking_rules` row.
 *
 * Native never reads SQLite — Flutter pushes the rule set over the platform
 * channel and [BlockerStore] caches it. This is the cached shape.
 */
data class BlockingRule(
    val packageName: String,
    val quotaMinutes: Int,
    val window: QuotaWindow,
    val enabled: Boolean,
)

/**
 * All of the blocker's arithmetic, and deliberately none of its Android.
 *
 * Kept free of Android imports so it runs under plain JVM unit tests — the
 * alternative is that the one part with real logic can only be exercised by
 * installing the app and waiting an hour.
 */
object QuotaEngine {

    /**
     * Start of the quota window containing [nowMillis], as an epoch millisecond.
     *
     * Boundaries are computed in [zone] and then converted, never by truncating
     * the UTC epoch. The spec is "ten minutes per *clock* hour": in a zone like
     * `Asia/Kolkata` (+05:30) epoch truncation would bucket on the half hour,
     * so the quota would reset at 09:30, 10:30, ... instead of on the hour.
     */
    fun windowStart(nowMillis: Long, window: QuotaWindow, zone: ZoneId): Long {
        val now = Instant.ofEpochMilli(nowMillis).atZone(zone)
        val start = when (window) {
            QuotaWindow.HOURLY -> now.truncatedTo(ChronoUnit.HOURS)
            // Not truncatedTo(DAYS): on a spring-forward day midnight may not
            // exist, and atStartOfDay resolves that to the first valid instant.
            QuotaWindow.DAILY -> now.toLocalDate().atStartOfDay(zone)
        }
        return start.toInstant().toEpochMilli()
    }

    /**
     * Start of the *next* window — i.e. the moment the quota resets.
     *
     * Derived by adding to the zoned start rather than adding a fixed number of
     * milliseconds, so a 23- or 25-hour DST day still ends on a clock boundary.
     */
    fun windowEnd(nowMillis: Long, window: QuotaWindow, zone: ZoneId): Long {
        val start = Instant.ofEpochMilli(windowStart(nowMillis, window, zone)).atZone(zone)
        val end = when (window) {
            QuotaWindow.HOURLY -> start.plusHours(1)
            QuotaWindow.DAILY -> start.plusDays(1)
        }
        return end.toInstant().toEpochMilli()
    }

    /** How long until the quota resets. Never negative. */
    fun millisUntilReset(nowMillis: Long, window: QuotaWindow, zone: ZoneId): Long =
        (windowEnd(nowMillis, window, zone) - nowMillis).coerceAtLeast(0L)

    /**
     * Whether [rule] should be blocking right now, given [secondsUsed] in the
     * current window.
     *
     * A disabled rule never blocks, but callers still record its usage — the
     * usage graph should stay honest whether or not enforcement is on.
     */
    fun isExhausted(rule: BlockingRule, secondsUsed: Int): Boolean {
        if (!rule.enabled) return false
        if (rule.quotaMinutes <= 0) return true
        return secondsUsed >= rule.quotaMinutes * 60
    }
}
