package com.joppebergmans.buzzee.blocker

import java.time.ZoneId
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class QuotaEngineTest {

    private val amsterdam = ZoneId.of("Europe/Amsterdam")
    private val kolkata = ZoneId.of("Asia/Kolkata")

    private fun at(zone: ZoneId, iso: String): Long =
        ZonedDateTime.parse(iso).withZoneSameInstant(zone).toInstant().toEpochMilli()

    private fun localTime(millis: Long, zone: ZoneId): String =
        java.time.Instant.ofEpochMilli(millis).atZone(zone).toLocalDateTime().toString()

    private fun rule(
        quotaMinutes: Int = 10,
        window: QuotaWindow = QuotaWindow.HOURLY,
        enabled: Boolean = true,
    ) = BlockingRule("com.instagram.android", quotaMinutes, window, enabled)

    // -- Window boundaries ---------------------------------------------------

    @Test
    fun `hourly window starts on the local clock hour`() {
        val now = at(amsterdam, "2026-08-02T14:37:41+02:00")
        val start = QuotaEngine.windowStart(now, QuotaWindow.HOURLY, amsterdam)
        assertEquals("2026-08-02T14:00", localTime(start, amsterdam))
    }

    @Test
    fun `a moment exactly on the hour belongs to the window it opens`() {
        val now = at(amsterdam, "2026-08-02T14:00:00+02:00")
        assertEquals(now, QuotaEngine.windowStart(now, QuotaWindow.HOURLY, amsterdam))
        // ...and has a full hour left, not zero.
        assertEquals(
            3_600_000L,
            QuotaEngine.millisUntilReset(now, QuotaWindow.HOURLY, amsterdam),
        )
    }

    @Test
    fun `half-hour-offset zones still bucket on the clock hour`() {
        // The bug this guards: truncating the UTC epoch would put the boundary
        // at 09:30 local in +05:30, so the quota would reset half past every
        // hour instead of on the hour.
        val now = at(kolkata, "2026-08-02T09:45:00+05:30")
        val start = QuotaEngine.windowStart(now, QuotaWindow.HOURLY, kolkata)

        assertEquals("2026-08-02T09:00", localTime(start, kolkata))
        assertEquals(
            "boundary should sit at :30 past in UTC terms",
            1_800_000L,
            Math.floorMod(start, 3_600_000L),
        )
    }

    @Test
    fun `daily window starts at local midnight`() {
        val now = at(amsterdam, "2026-08-02T23:59:00+02:00")
        val start = QuotaEngine.windowStart(now, QuotaWindow.DAILY, amsterdam)
        assertEquals("2026-08-02T00:00", localTime(start, amsterdam))
    }

    @Test
    fun `daily window rolls at local midnight, not UTC midnight`() {
        // 00:30 local on the 3rd is 22:30 UTC on the 2nd. Bucketing on UTC
        // would still call this the 2nd.
        val now = at(amsterdam, "2026-08-03T00:30:00+02:00")
        val start = QuotaEngine.windowStart(now, QuotaWindow.DAILY, amsterdam)
        assertEquals("2026-08-03T00:00", localTime(start, amsterdam))
    }

    // -- DST -----------------------------------------------------------------

    @Test
    fun `spring forward day is 23 hours long`() {
        // Amsterdam 2026-03-29: 02:00 jumps to 03:00.
        val now = at(amsterdam, "2026-03-29T12:00:00+02:00")
        val start = QuotaEngine.windowStart(now, QuotaWindow.DAILY, amsterdam)
        val end = QuotaEngine.windowEnd(now, QuotaWindow.DAILY, amsterdam)

        assertEquals("2026-03-29T00:00", localTime(start, amsterdam))
        assertEquals("2026-03-30T00:00", localTime(end, amsterdam))
        assertEquals(23 * 3_600_000L, end - start)
    }

    @Test
    fun `fall back day is 25 hours long`() {
        // Amsterdam 2026-10-25: 03:00 falls back to 02:00.
        val now = at(amsterdam, "2026-10-25T12:00:00+01:00")
        val start = QuotaEngine.windowStart(now, QuotaWindow.DAILY, amsterdam)
        val end = QuotaEngine.windowEnd(now, QuotaWindow.DAILY, amsterdam)
        assertEquals(25 * 3_600_000L, end - start)
    }

    @Test
    fun `the repeated hour on a fall-back day is two distinct buckets`() {
        // 02:30 happens twice, once at +02:00 and once at +01:00. If both
        // resolved to the same bucket you would get two hours of Instagram on
        // one hour's quota, once a year.
        val firstPass = at(amsterdam, "2026-10-25T02:30:00+02:00")
        val secondPass = at(amsterdam, "2026-10-25T02:30:00+01:00")

        val firstStart = QuotaEngine.windowStart(firstPass, QuotaWindow.HOURLY, amsterdam)
        val secondStart = QuotaEngine.windowStart(secondPass, QuotaWindow.HOURLY, amsterdam)

        assertTrue("the two 02:00 hours must not share a bucket", firstStart != secondStart)
        assertEquals(3_600_000L, secondStart - firstStart)
    }

    @Test
    fun `every hourly window is exactly one real hour`() {
        // Walk the whole fall-back day; each bucket must be 3600s of real time
        // even though the wall clock repeats an hour.
        var cursor = at(amsterdam, "2026-10-25T00:00:00+02:00")
        val dayEnd = at(amsterdam, "2026-10-26T00:00:00+01:00")
        var buckets = 0

        while (cursor < dayEnd) {
            val end = QuotaEngine.windowEnd(cursor, QuotaWindow.HOURLY, amsterdam)
            assertEquals(
                "bucket starting at ${localTime(cursor, amsterdam)}",
                3_600_000L,
                end - QuotaEngine.windowStart(cursor, QuotaWindow.HOURLY, amsterdam),
            )
            cursor = end
            buckets++
        }
        assertEquals(25, buckets)
    }

    // -- Reset countdown -----------------------------------------------------

    @Test
    fun `millisUntilReset counts down to the next clock hour`() {
        val now = at(amsterdam, "2026-08-02T14:40:00+02:00")
        assertEquals(
            20 * 60_000L,
            QuotaEngine.millisUntilReset(now, QuotaWindow.HOURLY, amsterdam),
        )
    }

    // -- Exhaustion ----------------------------------------------------------

    @Test
    fun `quota is not exhausted one second early`() {
        assertFalse(QuotaEngine.isExhausted(rule(quotaMinutes = 10), secondsUsed = 599))
    }

    @Test
    fun `quota is exhausted exactly at the limit`() {
        assertTrue(QuotaEngine.isExhausted(rule(quotaMinutes = 10), secondsUsed = 600))
    }

    @Test
    fun `a disabled rule never blocks however much is used`() {
        assertFalse(
            QuotaEngine.isExhausted(rule(quotaMinutes = 10, enabled = false), secondsUsed = 99_999),
        )
    }

    @Test
    fun `a zero-minute quota blocks immediately`() {
        assertTrue(QuotaEngine.isExhausted(rule(quotaMinutes = 0), secondsUsed = 0))
    }

    // -- Storage parsing -----------------------------------------------------

    @Test
    fun `window parses the lowercase form Drift stores`() {
        assertEquals(QuotaWindow.HOURLY, QuotaWindow.fromStorage("hourly"))
        assertEquals(QuotaWindow.DAILY, QuotaWindow.fromStorage("daily"))
    }
}
