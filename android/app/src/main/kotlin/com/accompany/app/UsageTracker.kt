package com.accompany.app

import java.time.Instant
import java.time.ZoneId
import java.util.UUID

/**
 * 纯 Kotlin 的使用事件状态机：把 UsageEvents 还原成"当前前台 App / 会话 / 每日用量"。
 * 不依赖 Android 类，便于单元测试。
 *
 * 事件类型数值与 android.app.usage.UsageEvents.Event 常量一致。
 */
class UsageTracker(
    private val selfPkg: String,
    private val excluded: Set<String>,
    private val zone: ZoneId,
    private val listener: Listener,
    initial: State,
    private val labelProvider: (String) -> String? = { null },
) {
    interface Listener {
        fun addUsage(
            day: String,
            pkg: String,
            label: String?,
            ms: Long,
            launches: Int,
            firstAt: Long?,
            lastAt: Long?,
        )

        fun addSession(pkg: String, label: String?, start: Long, end: Long)

        fun addUnlock(day: String)

        fun addScreenOn(day: String, ms: Long)

        fun statsForDay(day: String): Stats
    }

    data class Stats(val unlockCount: Int, val screenOnMs: Long)

    data class State(
        val day: String,
        val currentPkg: String? = null,
        val currentLabel: String? = null,
        val currentStart: Long = 0L,
        val screenOn: Boolean = false,
        val screenOnStart: Long = 0L,
        val unlockCount: Int = 0,
        val screenOnMs: Long = 0L,
    )

    data class Snapshot(
        val currentPackage: String?,
        val currentLabel: String?,
        val screenOn: Boolean,
        val unlockCount: Int,
        val screenOnMs: Long,
        val ongoingMs: Long,
        val day: String,
    )

    @Volatile
    var state: State = initial
        private set

    // 应用切换时 Paired 的 ACTIVITY_PAUSED 常与下一个 ACTIVITY_RESUMED 同一毫秒；
    // 先记下暂停，等同包 resume 到来时合并（不拆会话），否则在下一次切换/轮询时收尾。
    private var pendingPausePkg: String? = null
    private var pendingPauseAt = 0L

    fun rolloverIfNeeded(now: Long) {
        val today = dayOf(now)
        if (today == state.day) return
        if (state.screenOn && state.screenOnStart > 0 && state.screenOnStart < now) {
            endScreenOn(now)
            val stats = listener.statsForDay(today)
            state = state.copy(
                day = today,
                unlockCount = stats.unlockCount,
                screenOnMs = stats.screenOnMs,
                screenOn = true,
                screenOnStart = now,
            )
        } else {
            val stats = listener.statsForDay(today)
            state = state.copy(
                day = today,
                unlockCount = stats.unlockCount,
                screenOnMs = stats.screenOnMs,
            )
        }
    }

    fun handle(eventType: Int, pkg: String?, ts: Long) {
        when (eventType) {
            EVENT_RESUMED -> onResumed(pkg, ts)
            EVENT_PAUSED -> onPaused(pkg, ts)
            EVENT_SCREEN_INTERACTIVE -> if (!state.screenOn) {
                state = state.copy(screenOn = true, screenOnStart = ts)
            }
            EVENT_SCREEN_NON_INTERACTIVE -> {
                closeCurrent(ts)
                endScreenOn(ts)
            }
            // 锁屏与息屏都会结束当前会话，避免把锁屏时间算进 App 用量。
            EVENT_KEYGUARD_SHOWN -> closeCurrent(ts)
            EVENT_KEYGUARD_HIDDEN -> {
                val unlockDay = dayOf(ts)
                listener.addUnlock(unlockDay)
                if (unlockDay == state.day) {
                    state = state.copy(unlockCount = state.unlockCount + 1)
                }
            }
            EVENT_DEVICE_SHUTDOWN -> {
                closeCurrent(ts)
                endScreenOn(ts)
            }
        }
    }

    /**
     * 上一次轮询留下的"已暂停但未见后续事件"说明应用确实退后台了，按暂停时间收尾。
     * 只有暂停时间严格早于 [upToExclusiveTs]（之后已有新事件）才收尾，
     * 避免同一毫秒的配对 RESUMED 在下次查询才返回时被提前拆开会话。
     */
    fun flushStalePause(upToExclusiveTs: Long = Long.MAX_VALUE) {
        val pkg = pendingPausePkg ?: return
        val at = pendingPauseAt
        if (at >= upToExclusiveTs) return
        pendingPausePkg = null
        pendingPauseAt = 0L
        if (state.currentPkg == pkg) closeCurrent(at)
    }

    /** 进程启动/回放结束后，用系统实际亮屏状态补齐缺失的亮屏事件。 */
    fun syncPower(now: Long, interactive: Boolean) {
        if (interactive) {
            if (!state.screenOn) {
                state = state.copy(screenOn = true, screenOnStart = now)
            }
        } else {
            closeCurrent(now)
            if (state.screenOn) endScreenOn(now)
        }
    }

    /** 服务销毁前把正在进行的亮屏时长落库，并保持亮屏状态继续。 */
    fun sealScreenOn(now: Long) {
        if (state.screenOn && state.screenOnStart > 0 && now > state.screenOnStart) {
            endScreenOn(now)
            state = state.copy(screenOn = true, screenOnStart = now)
        }
    }

    fun snapshot(now: Long): Snapshot {
        val cur = state
        val todayStart = startOfDay(now)
        val ongoingScreen = if (cur.screenOn && cur.screenOnStart > 0) {
            maxOf(0L, now - maxOf(cur.screenOnStart, todayStart))
        } else {
            0L
        }
        val pkg = cur.currentPkg
        val ongoingApp = if (cur.screenOn && pkg != null && cur.currentStart > 0 && isCounted(pkg)) {
            maxOf(0L, now - maxOf(cur.currentStart, todayStart))
        } else {
            0L
        }
        return Snapshot(
            currentPackage = pkg,
            currentLabel = cur.currentLabel,
            screenOn = cur.screenOn,
            unlockCount = cur.unlockCount,
            screenOnMs = cur.screenOnMs + ongoingScreen,
            ongoingMs = ongoingApp,
            day = cur.day,
        )
    }

    private fun onResumed(pkg: String?, ts: Long) {
        if (pkg.isNullOrBlank()) return
        if (!isCounted(pkg)) {
            // 桌面、系统界面、设置、权限弹窗等不算使用时长，也不对外显示为"当前应用"。
            closeCurrent(ts)
            return
        }
        val pendingPkg = pendingPausePkg
        val pendingAt = pendingPauseAt
        if (pkg == state.currentPkg) {
            pendingPausePkg = null
            pendingPauseAt = 0L
            // 同包内 Activity 切换（同毫秒或仅差几毫秒）继续原会话；
            // 真正退到后台一段时间再回来才切开。
            val sameAppSwitch = pendingPkg == pkg &&
                pendingAt > state.currentStart &&
                ts - pendingAt <= SAME_PACKAGE_MERGE_MS
            if (pendingPkg == pkg && pendingAt > state.currentStart && pendingAt < ts && !sameAppSwitch) {
                closeCurrent(pendingAt)
                openForeground(pkg, ts)
            }
            return
        }
        closeCurrent(ts)
        openForeground(pkg, ts)
    }

    private fun openForeground(pkg: String, ts: Long) {
        val label = labelProvider(pkg)
        state = state.copy(currentPkg = pkg, currentLabel = label, currentStart = ts)
        listener.addUsage(dayOf(ts), pkg, label, 0L, 1, ts, ts)
    }

    private fun onPaused(pkg: String?, ts: Long) {
        if (pkg == null || pkg != state.currentPkg) return
        pendingPausePkg = pkg
        pendingPauseAt = ts
    }

    private fun closeCurrent(ts: Long) {
        val pendingPkg = pendingPausePkg
        val pendingAt = pendingPauseAt
        pendingPausePkg = null
        pendingPauseAt = 0L
        val cur = state
        val pkg = cur.currentPkg ?: return
        val start = cur.currentStart
        val label = cur.currentLabel
        state = cur.copy(currentPkg = null, currentLabel = null, currentStart = 0L)
        val end = if (pendingPkg == pkg && pendingAt > start && pendingAt <= ts) pendingAt else ts
        if (end <= start || !isCounted(pkg)) return
        addUsageSplit(pkg, label, start, end)
        listener.addSession(pkg, label, start, end)
    }

    /** 跨午夜的会话按本地日期切开，避免整段算到前一天。 */
    private fun addUsageSplit(pkg: String, label: String?, start: Long, end: Long) {
        var cursorTs = start
        while (cursorTs < end) {
            val nextMidnight = startOfNextDay(cursorTs)
            val chunkEnd = if (nextMidnight > cursorTs) minOf(end, nextMidnight) else end
            listener.addUsage(dayOf(cursorTs), pkg, label, chunkEnd - cursorTs, 0, cursorTs, chunkEnd)
            cursorTs = chunkEnd
        }
    }

    /** 用亮屏事件区间精确结算，避免首次回填时把历史时间一次性累加。 */
    private fun endScreenOn(ts: Long) {
        val cur = state
        if (cur.screenOn && cur.screenOnStart > 0 && ts > cur.screenOnStart) {
            var cursorTs = cur.screenOnStart
            while (cursorTs < ts) {
                val nextMidnight = startOfNextDay(cursorTs)
                val chunkEnd = if (nextMidnight > cursorTs) minOf(ts, nextMidnight) else ts
                val chunkDay = dayOf(cursorTs)
                listener.addScreenOn(chunkDay, chunkEnd - cursorTs)
                if (chunkDay == cur.day) {
                    state = state.copy(screenOnMs = state.screenOnMs + (chunkEnd - cursorTs))
                }
                cursorTs = chunkEnd
            }
        }
        state = state.copy(screenOn = false, screenOnStart = 0L)
    }

    private fun isCounted(pkg: String): Boolean = pkg != selfPkg && pkg !in excluded

    private fun dayOf(ts: Long): String =
        Instant.ofEpochMilli(ts).atZone(zone).toLocalDate().toString()

    private fun startOfDay(ts: Long): Long =
        Instant.ofEpochMilli(ts).atZone(zone).toLocalDate()
            .atStartOfDay(zone).toInstant().toEpochMilli()

    private fun startOfNextDay(ts: Long): Long =
        Instant.ofEpochMilli(ts).atZone(zone).toLocalDate()
            .plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli()

    companion object {
        // 与 UsageEvents.Event 常量值一致。
        const val EVENT_RESUMED = 1 // MOVE_TO_FOREGROUND / ACTIVITY_RESUMED
        const val EVENT_PAUSED = 2 // MOVE_TO_BACKGROUND / ACTIVITY_PAUSED
        const val EVENT_SCREEN_INTERACTIVE = 15
        const val EVENT_SCREEN_NON_INTERACTIVE = 16
        const val EVENT_KEYGUARD_SHOWN = 17
        const val EVENT_KEYGUARD_HIDDEN = 18
        const val EVENT_DEVICE_SHUTDOWN = 26

        /** 同包 PAUSED→RESUMED 间隔在此范围内视为 Activity 切换，不拆会话。 */
        const val SAME_PACKAGE_MERGE_MS = 500L
    }
}

/**
 * UsageEvents 查询游标：记录上次处理到的时间戳，以及该毫秒内已处理到第几条事件。
 * 只存时间戳会丢掉同一毫秒内后到的事件（例如切应用时的 PAUSED + RESUMED）。
 */
class EventCursor(ts: Long = 0L, seq: Int = 0) {
    var ts: Long = ts
        private set
    var seq: Int = seq
        private set
    private var seenAtTs = 0

    /** 每次开始新的查询前调用，重置当前毫秒的遍历计数。 */
    fun beginPoll() {
        seenAtTs = 0
    }

    /** 返回 true 表示该事件尚未处理，应交给状态机；同时推进游标。 */
    fun accept(eventTs: Long): Boolean {
        if (eventTs < ts) return false
        if (eventTs == ts) {
            seenAtTs++
            if (seenAtTs <= seq) return false
            seq = seenAtTs
            return true
        }
        ts = eventTs
        seenAtTs = 1
        seq = 1
        return true
    }
}
