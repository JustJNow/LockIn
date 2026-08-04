package com.joppebergmans.buzzee.blocker

import android.content.Context
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject

/** One drained usage bucket, on its way to Drift's `app_usage_samples`. */
data class UsageSample(
    val packageName: String,
    val windowStartMillis: Long,
    val seconds: Int,
)

/**
 * The blocker's entire persistent state, in SharedPreferences.
 *
 * Native deliberately never opens `buzzee.sqlite`. Drift owns `blocking_rules`,
 * but the enforcement path has to work while no Dart isolate exists, so Flutter
 * pushes the rule set here and this is what the service reads at runtime. Usage
 * accrues here too and is drained back into Drift when the app next opens.
 */
class BlockerStore(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences("buzzee_blocker", Context.MODE_PRIVATE)

    // -- Rules ---------------------------------------------------------------

    /** Replaces the cached rule set. [json] is the array Flutter sends. */
    fun saveRules(json: String) {
        prefs.edit().putString(KEY_RULES, json).apply()
    }

    fun rules(): List<BlockingRule> {
        val raw = prefs.getString(KEY_RULES, null) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).map { index ->
                val item = array.getJSONObject(index)
                BlockingRule(
                    packageName = item.getString("packageName"),
                    quotaMinutes = item.getInt("quotaMinutes"),
                    window = QuotaWindow.fromStorage(item.getString("window")),
                    enabled = item.optBoolean("enabled", true),
                )
            }
        } catch (_: Exception) {
            // A malformed cache must not take the service down; an empty rule
            // set simply blocks nothing until Flutter pushes again.
            emptyList()
        }
    }

    fun ruleFor(packageName: String): BlockingRule? =
        rules().firstOrNull { it.packageName == packageName }

    // -- Usage ---------------------------------------------------------------

    fun addSeconds(packageName: String, window: QuotaWindow, windowStart: Long, seconds: Int) {
        if (seconds <= 0) return
        val key = usageKey(packageName, window, windowStart)
        prefs.edit().putInt(key, prefs.getInt(key, 0) + seconds).apply()
    }

    fun seconds(packageName: String, window: QuotaWindow, windowStart: Long): Int =
        prefs.getInt(usageKey(packageName, window, windowStart), 0)

    /** Raises a bucket to [seconds] without ever lowering it — see [UsageReconciler]. */
    fun raiseTo(packageName: String, window: QuotaWindow, windowStart: Long, seconds: Int) {
        val key = usageKey(packageName, window, windowStart)
        if (seconds > prefs.getInt(key, 0)) {
            prefs.edit().putInt(key, seconds).apply()
        }
    }

    /**
     * Returns every accumulated bucket, and clears only the **closed** ones.
     *
     * The current window's counter is deliberately kept. Clearing it would hand
     * back a full fresh quota every time the user opened Buzzee — which is
     * exactly the move someone reaching for Instagram would learn to make.
     * Callers upsert on `(package, windowStart)`, so re-draining a live bucket
     * updates its row rather than adding another.
     */
    fun drain(nowMillis: Long, zone: ZoneId = ZoneId.systemDefault()): List<UsageSample> {
        val samples = mutableListOf<UsageSample>()
        val staleKeys = mutableListOf<String>()

        for ((key, value) in prefs.all) {
            if (!key.startsWith(USAGE_PREFIX) || value !is Int) continue
            val parts = key.split(SEPARATOR)
            if (parts.size != 4) continue

            val packageName = parts[1]
            val window = QuotaWindow.fromStorage(parts[2])
            val windowStart = parts[3].toLongOrNull() ?: continue

            samples.add(UsageSample(packageName, windowStart, value))
            if (windowStart != QuotaEngine.windowStart(nowMillis, window, zone)) {
                staleKeys.add(key)
            }
        }

        if (staleKeys.isNotEmpty()) {
            prefs.edit().apply { staleKeys.forEach(::remove) }.apply()
        }
        return samples
    }

    /** True once the reconciler has seeded this window, so it runs once per window. */
    fun markReconciled(window: QuotaWindow, windowStart: Long) {
        prefs.edit().putLong(reconciledKey(window), windowStart).apply()
    }

    fun isReconciled(window: QuotaWindow, windowStart: Long): Boolean =
        prefs.getLong(reconciledKey(window), -1L) == windowStart

    private fun usageKey(packageName: String, window: QuotaWindow, windowStart: Long) =
        "$USAGE_PREFIX$SEPARATOR$packageName$SEPARATOR${window.name.lowercase()}$SEPARATOR$windowStart"

    private fun reconciledKey(window: QuotaWindow) =
        "reconciled$SEPARATOR${window.name.lowercase()}"

    private companion object {
        const val KEY_RULES = "rules"
        const val USAGE_PREFIX = "u"
        const val SEPARATOR = "|"
    }
}

/** Serialises drained samples for the platform channel. */
fun List<UsageSample>.toJson(): String {
    val array = JSONArray()
    forEach { sample ->
        array.put(
            JSONObject()
                .put("packageName", sample.packageName)
                .put("windowStartMillis", sample.windowStartMillis)
                .put("seconds", sample.seconds),
        )
    }
    return array.toString()
}
