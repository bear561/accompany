package com.accompany.app

import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.PowerManager
import java.time.LocalDate
import java.time.ZoneId
import java.util.UUID

/**
 * 从 UsageStatsManager 的事件日志重建"当前前台 App / 会话 / 每日用量"。
 *
 * 关键：事件日志才是事实来源，轮询只负责实时性。即使前台服务被杀一段时间，
 * 下次启动时 `queryEvents(cursor, now)` 会把断档补回来。
 * 事件状态机在 [UsageTracker] 中；这里负责 Android 事件读取与持久化。
 */
class UsageCollector(private val context: Context, private val db: LocalDb) {

    private val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
    private val pm = context.packageManager
    private val power = context.getSystemService(Context.POWER_SERVICE) as PowerManager
    private val selfPkg = context.packageName
    private val zone: ZoneId = ZoneId.systemDefault()

    private val excluded: Set<String> by lazy {
        val set = mutableSetOf(
            "com.android.systemui",
            "com.android.settings",
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.android.packageinstaller",
            "com.google.android.packageinstaller",
            "com.android.intentresolver",
            // MIUI / HyperOS 系统弹层：权限确认、设备管理器警告、系统 UI 插件等。
            "com.miui.securitycenter",
            "com.miui.securitycore",
            "com.lbe.security.miui",
            "com.miui.packageinstaller",
            "miui.systemui.plugin",
            "com.xiaomi.aicr",
        )
        val home = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME)
        pm.queryIntentActivities(home, PackageManager.MATCH_DEFAULT_ONLY).forEach {
            it.activityInfo?.packageName?.let(set::add)
        }
        pm.resolveActivity(home, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName?.let(set::add)
        set
    }

    private val labelCache = HashMap<String, String>()

    private var cursor = EventCursor(
        ts = db.meta(KEY_CURSOR)?.toLongOrNull() ?: 0L,
        seq = db.meta(KEY_CURSOR_SEQ)?.toIntOrNull() ?: 0,
    )
    private var lastSavedState: UsageTracker.State? = null
    private var lastSaveAt = 0L

    private val tracker: UsageTracker = UsageTracker(
        selfPkg = selfPkg,
        excluded = excluded,
        zone = zone,
        listener = object : UsageTracker.Listener {
            override fun addUsage(
                day: String,
                pkg: String,
                label: String?,
                ms: Long,
                launches: Int,
                firstAt: Long?,
                lastAt: Long?,
            ) {
                db.addUsage(day, pkg, label, ms, launches, firstAt, lastAt)
            }

            override fun addSession(pkg: String, label: String?, start: Long, end: Long) {
                db.insertSession(UUID.randomUUID().toString(), pkg, label, start, end)
            }

            override fun addUnlock(day: String) = db.addUnlock(day)

            override fun addScreenOn(day: String, ms: Long) = db.addScreenOn(day, ms)

            override fun statsForDay(day: String): UsageTracker.Stats {
                val stats = db.statsForDay(day)
                return UsageTracker.Stats(stats.unlockCount, stats.screenOnMs)
            }
        },
        initial = initialState(),
        labelProvider = ::labelOf,
    )

    val currentPackage: String? get() = tracker.state.currentPkg
    val currentLabel: String? get() = tracker.state.currentLabel
    val screenOn: Boolean get() = tracker.state.screenOn

    data class Snapshot(
        val currentPackage: String?,
        val currentLabel: String?,
        val screenOn: Boolean,
        val unlockCount: Int,
        val screenOnMs: Long,
        val ongoingMs: Long,
        val day: String,
    )

    private fun initialState(): UsageTracker.State {
        val day = db.meta(KEY_DAY) ?: LocalDate.now(zone).toString()
        val stats = db.statsForDay(day)
        val savedStart = db.meta(KEY_CURRENT_START)?.toLongOrNull() ?: 0L
        val savedPkg = db.meta(KEY_CURRENT_PKG)?.takeIf { it.isNotBlank() }
        val pkg = savedPkg?.takeIf { savedStart > 0L && it != selfPkg && it !in excluded }
        val savedScreenOn = db.meta(KEY_SCREEN_ON) == "1"
        val savedScreenStart = db.meta(KEY_SCREEN_ON_START)?.toLongOrNull() ?: 0L
        val screenOn = savedScreenOn && savedScreenStart > 0L
        return UsageTracker.State(
            day = day,
            currentPkg = pkg,
            currentLabel = if (pkg != null) {
                db.meta(KEY_CURRENT_LABEL)?.takeIf { it.isNotBlank() } ?: labelOf(pkg)
            } else {
                null
            },
            currentStart = if (pkg != null) savedStart else 0L,
            screenOn = screenOn,
            screenOnStart = if (screenOn) savedScreenStart else 0L,
            unlockCount = db.meta(KEY_UNLOCK_COUNT)?.toIntOrNull() ?: stats.unlockCount,
            screenOnMs = db.meta(KEY_SCREEN_ON_MS)?.toLongOrNull() ?: stats.screenOnMs,
        )
    }

    /** 读取并处理自上次以来的所有事件，返回最新快照。 */
    fun poll(): Snapshot {
        val now = System.currentTimeMillis()
        tracker.rolloverIfNeeded(now)

        val begin = if (cursor.ts == 0L) startOfToday() else cursor.ts
        val events = usm.queryEvents(begin, now)
        val event = UsageEvents.Event()
        var processed = false
        cursor.beginPoll()
        while (events.hasNextEvent()) {
            events.getNextEvent(event)
            val ts = event.timeStamp
            if (!cursor.accept(ts)) continue
            processed = true
            tracker.handle(event.eventType, event.packageName, ts)
        }
        // 暂停后一直没有新事件（游标停在暂停那一毫秒），先不收尾，等同毫秒的后续事件。
        tracker.flushStalePause(cursor.ts)

        // 个别 ROM 不报亮屏事件：以系统实际状态补齐。
        tracker.syncPower(now, power.isInteractive)

        // 游标/状态不必每 3 秒落盘；没有变化时最多一分钟存一次。
        if (processed || tracker.state != lastSavedState || now - lastSaveAt >= 60_000) {
            saveState(now)
        }
        return snapshot(now)
    }

    /** 服务销毁前把正在进行的亮屏时长与状态落盘。 */
    fun flush(now: Long = System.currentTimeMillis()) {
        tracker.rolloverIfNeeded(now)
        tracker.flushStalePause()
        tracker.sealScreenOn(now)
        saveState(now)
    }

    private fun saveState(now: Long) {
        val s = tracker.state
        db.setMetas(
            mapOf(
                KEY_CURSOR to cursor.ts.toString(),
                KEY_CURSOR_SEQ to cursor.seq.toString(),
                KEY_DAY to s.day,
                KEY_CURRENT_PKG to (s.currentPkg ?: ""),
                KEY_CURRENT_LABEL to (s.currentLabel ?: ""),
                KEY_CURRENT_START to s.currentStart.toString(),
                KEY_SCREEN_ON to if (s.screenOn) "1" else "0",
                KEY_SCREEN_ON_START to s.screenOnStart.toString(),
                KEY_UNLOCK_COUNT to s.unlockCount.toString(),
                KEY_SCREEN_ON_MS to s.screenOnMs.toString(),
            ),
        )
        lastSavedState = s
        lastSaveAt = now
    }

    private fun labelOf(pkg: String): String? {
        labelCache[pkg]?.let { return it }
        val label = try {
            pm.getApplicationLabel(pm.getApplicationInfo(pkg, 0)).toString()
        } catch (_: Exception) {
            null
        }
        if (!label.isNullOrBlank()) labelCache[pkg] = label
        return label
    }

    private fun startOfToday(): Long =
        LocalDate.now(zone).atStartOfDay(zone).toInstant().toEpochMilli()

    fun snapshot(): Snapshot = snapshot(System.currentTimeMillis())

    private fun snapshot(now: Long): Snapshot {
        val s = tracker.snapshot(now)
        return Snapshot(
            currentPackage = s.currentPackage,
            currentLabel = s.currentLabel,
            screenOn = s.screenOn,
            unlockCount = s.unlockCount,
            screenOnMs = s.screenOnMs,
            ongoingMs = s.ongoingMs,
            day = s.day,
        )
    }

    companion object {
        private const val KEY_CURSOR = "cursor_ts"
        private const val KEY_CURSOR_SEQ = "cursor_seq"
        private const val KEY_DAY = "state_day"
        private const val KEY_CURRENT_PKG = "current_pkg"
        private const val KEY_CURRENT_LABEL = "current_label"
        private const val KEY_CURRENT_START = "current_start"
        private const val KEY_SCREEN_ON = "screen_on"
        private const val KEY_SCREEN_ON_START = "screen_on_start"
        private const val KEY_UNLOCK_COUNT = "unlock_count"
        private const val KEY_SCREEN_ON_MS = "screen_on_ms"
    }
}
