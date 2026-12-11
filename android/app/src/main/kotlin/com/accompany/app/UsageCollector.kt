package com.accompany.app

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.PowerManager
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

/**
 * 从 UsageStatsManager 的事件日志重建"当前前台 App / 会话 / 每日用量"。
 *
 * 关键：事件日志才是事实来源，轮询只负责实时性。即使前台服务被杀一段时间，
 * 下次启动时 `queryEvents(cursor, now)` 会把断档补回来。
 */
class UsageCollector(private val context: Context, private val db: LocalDb) {

    private val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
    private val pm = context.packageManager
    private val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
    private val selfPkg = context.packageName
    private val zone: ZoneId = ZoneId.systemDefault()

    private val excluded = mutableSetOf("com.android.systemui", "com.android.settings")
    private val launcherPkg: String? by lazy {
        pm.resolveActivity(
            Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME),
            PackageManager.MATCH_DEFAULT_ONLY,
        )?.activityInfo?.packageName
    }

    private val labelCache = HashMap<String, String?>()

    var currentPackage: String? = null
        private set
    var currentLabel: String? = null
        private set
    var screenOn: Boolean = power.isInteractive
        private set

    private var currentStart = 0L
    private var screenOnStart = if (screenOn) System.currentTimeMillis() else 0L
    private var unlockCount = 0
    private var screenOnMs = 0L
    private var day: String = today()
    private var cursor: Long = db.meta(KEY_CURSOR)?.toLongOrNull() ?: 0L
    private var lastCursorSaveAt = 0L

    init {
        val stats = db.statsForDay(day)
        unlockCount = stats.unlockCount
        screenOnMs = stats.screenOnMs
    }

    data class Snapshot(
        val currentPackage: String?,
        val currentLabel: String?,
        val screenOn: Boolean,
        val unlockCount: Int,
        val screenOnMs: Long,
        val ongoingMs: Long,
        val day: String,
    )

    /** 读取并处理自上次以来的所有事件，返回最新快照。 */
    fun poll(): Snapshot {
        val now = System.currentTimeMillis()
        rolloverIfNeeded(now)

        val begin = if (cursor == 0L) startOfToday() else cursor
        val events = usm.queryEvents(begin, now)
        val event = UsageEvents.Event()
        var processed = false
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val ts = event.timeStamp
            if (ts <= cursor) continue
            cursor = ts
            processed = true
            handle(event, ts)
        }
        // 游标不必每 3 秒落盘；没有新事件时最多一分钟存一次。
        if (processed || now - lastCursorSaveAt >= 60_000) {
            db.setMeta(KEY_CURSOR, cursor.toString())
            lastCursorSaveAt = now
        }
        return snapshot()
    }

    /** 服务销毁前把正在进行的屏幕时长与游标落盘。 */
    fun flush(now: Long = System.currentTimeMillis()) {
        if (screenOn && screenOnStart > 0 && now > screenOnStart) {
            endScreenOn(now)
            screenOn = true
            screenOnStart = now
        }
        db.setMeta(KEY_CURSOR, cursor.toString())
    }

    private fun handle(event: UsageEvents.Event, ts: Long) {
        when (event.eventType) {
            UsageEvents.Event.MOVE_TO_FOREGROUND -> onForeground(event.packageName, ts)

            UsageEvents.Event.SCREEN_INTERACTIVE -> {
                if (!screenOn) {
                    screenOn = true
                    screenOnStart = ts
                }
            }

            UsageEvents.Event.SCREEN_NON_INTERACTIVE -> {
                closeCurrent(ts)
                endScreenOn(ts)
            }

            // 锁屏与息屏都会结束当前会话，避免把锁屏时间算进 App 用量。
            UsageEvents.Event.KEYGUARD_SHOWN -> closeCurrent(ts)

            UsageEvents.Event.KEYGUARD_HIDDEN -> {
                val unlockDay = dayOf(ts)
                db.addUnlock(unlockDay)
                if (unlockDay == day) unlockCount++
            }

            UsageEvents.Event.DEVICE_SHUTDOWN -> {
                closeCurrent(ts)
                endScreenOn(ts)
                db.setMeta(KEY_CURSOR, cursor.toString())
            }
        }
    }

    private fun onForeground(pkg: String?, ts: Long) {
        if (pkg.isNullOrBlank() || pkg == currentPackage) return
        closeCurrent(ts)
        currentPackage = pkg
        currentLabel = labelOf(pkg)
        currentStart = ts
        if (isCounted(pkg)) {
            db.addUsage(dayOf(ts), pkg, currentLabel, 0L, 1, ts, ts)
        }
    }

    private fun closeCurrent(ts: Long) {
        val pkg = currentPackage ?: return
        val start = currentStart
        currentPackage = null
        currentLabel = null
        if (ts <= start || !isCounted(pkg)) return
        addUsageSplit(pkg, start, ts)
        db.insertSession(UUID.randomUUID().toString(), pkg, labelOf(pkg), start, ts)
    }

    /** 跨午夜的会话按本地日期切开，避免整段算到前一天。 */
    private fun addUsageSplit(pkg: String, start: Long, end: Long) {
        val label = labelOf(pkg)
        var cursorTs = start
        while (cursorTs < end) {
            val nextMidnight = startOfNextDay(cursorTs)
            val chunkEnd = if (nextMidnight > cursorTs) minOf(end, nextMidnight) else end
            db.addUsage(dayOf(cursorTs), pkg, label, chunkEnd - cursorTs, 0, cursorTs, chunkEnd)
            cursorTs = chunkEnd
        }
    }

    /** 用亮屏事件区间精确结算，避免首次回填时把历史时间一次性累加。 */
    private fun endScreenOn(ts: Long) {
        if (screenOn && screenOnStart > 0 && ts > screenOnStart) {
            var cursorTs = screenOnStart
            while (cursorTs < ts) {
                val nextMidnight = startOfNextDay(cursorTs)
                val chunkEnd = if (nextMidnight > cursorTs) minOf(ts, nextMidnight) else ts
                val chunkDay = dayOf(cursorTs)
                db.addScreenOn(chunkDay, chunkEnd - cursorTs)
                if (chunkDay == day) screenOnMs += chunkEnd - cursorTs
                cursorTs = chunkEnd
            }
        }
        screenOn = false
        screenOnStart = 0L
    }

    private fun rolloverIfNeeded(now: Long) {
        val today = dayOf(now)
        if (today == day) return

        if (screenOn && screenOnStart > 0 && screenOnStart < now) {
            endScreenOn(now)
            // 屏幕仍然是亮的，从零点之后重新开始累计。
            screenOn = true
            screenOnStart = now
        }

        day = today
        val stats = db.statsForDay(day)
        unlockCount = stats.unlockCount
        screenOnMs = stats.screenOnMs
    }

    private fun isCounted(pkg: String): Boolean =
        pkg != selfPkg && pkg != launcherPkg && pkg !in excluded

    private fun labelOf(pkg: String): String? {
        if (labelCache.containsKey(pkg)) return labelCache[pkg]
        val label = try {
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
        } catch (_: Exception) {
            null
        }
        labelCache[pkg] = label
        return label
    }

    private fun dayOf(ts: Long): String =
        Instant.ofEpochMilli(ts).atZone(zone).toLocalDate().toString()

    private fun today(): String = LocalDate.now(zone).toString()

    private fun startOfToday(): Long =
        LocalDate.now(zone).atStartOfDay(zone).toInstant().toEpochMilli()

    private fun startOfNextDay(ts: Long): Long =
        Instant.ofEpochMilli(ts).atZone(zone).toLocalDate()
            .plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()

    fun snapshot(): Snapshot {
        val now = System.currentTimeMillis()
        val ongoingScreen = if (screenOn && screenOnStart > 0) {
            maxOf(0L, now - maxOf(screenOnStart, startOfToday()))
        } else {
            0L
        }
        val pkg = currentPackage
        val ongoingApp = if (screenOn && pkg != null && currentStart > 0 && isCounted(pkg)) {
            maxOf(0L, now - maxOf(currentStart, startOfToday()))
        } else {
            0L
        }
        return Snapshot(
            currentPackage = pkg,
            currentLabel = currentLabel,
            screenOn = screenOn,
            unlockCount = unlockCount,
            screenOnMs = screenOnMs + ongoingScreen,
            ongoingMs = ongoingApp,
            day = day,
        )
    }

    companion object {
        private const val KEY_CURSOR = "cursor_ts"
    }
}