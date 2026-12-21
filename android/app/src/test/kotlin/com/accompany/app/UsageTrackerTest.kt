package com.accompany.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.ZoneId

class UsageTrackerTest {

    private data class Usage(
        val day: String,
        val pkg: String,
        val label: String?,
        val ms: Long,
        val launches: Int,
    )

    private data class Session(val pkg: String, val label: String?, val start: Long, val end: Long)

    private class FakeListener : UsageTracker.Listener {
        val usages = mutableListOf<Usage>()
        val sessions = mutableListOf<Session>()
        val unlocks = mutableListOf<String>()
        val screenOns = mutableListOf<Pair<String, Long>>()
        val stats = mutableMapOf<String, UsageTracker.Stats>()

        override fun addUsage(
            day: String,
            pkg: String,
            label: String?,
            ms: Long,
            launches: Int,
            firstAt: Long?,
            lastAt: Long?,
        ) {
            usages += Usage(day, pkg, label, ms, launches)
        }

        override fun addSession(pkg: String, label: String?, start: Long, end: Long) {
            sessions += Session(pkg, label, start, end)
        }

        override fun addUnlock(day: String) {
            unlocks += day
        }

        override fun addScreenOn(day: String, ms: Long) {
            screenOns += day to ms
        }

        override fun statsForDay(day: String): UsageTracker.Stats =
            stats[day] ?: UsageTracker.Stats(0, 0L)

        fun msFor(pkg: String): Long = usages.filter { it.pkg == pkg }.sumOf { it.ms }
    }

    private val zone = ZoneId.of("UTC")
    private val listener = FakeListener()

    private fun at(iso: String): Long = Instant.parse(iso).toEpochMilli()

    private fun tracker(
        initial: UsageTracker.State = UsageTracker.State(day = "2026-01-01"),
        excluded: Set<String> = setOf("com.android.systemui", "com.android.launcher3"),
    ): UsageTracker = UsageTracker(
        selfPkg = "com.accompany.app",
        excluded = excluded,
        zone = zone,
        listener = listener,
        initial = initial,
        labelProvider = { pkg -> "label:$pkg" },
    )

    private fun UsageTracker.resumed(pkg: String, ts: Long) =
        handle(UsageTracker.EVENT_RESUMED, pkg, ts)

    private fun UsageTracker.paused(pkg: String, ts: Long) =
        handle(UsageTracker.EVENT_PAUSED, pkg, ts)

    @Test
    fun sameMillisecondPauseAndResumeAttributesToTheNewApp() {
        val t0 = at("2026-01-01T10:00:00Z")
        val t1 = t0 + 5_000
        val t2 = t1 + 3_000
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t1)
        // 换应用时两条事件通常是同一毫秒。
        tracker.resumed("app.b", t1)
        tracker.paused("app.b", t2)
        tracker.flushStalePause()

        assertEquals(5_000L, listener.msFor("app.a"))
        assertEquals(3_000L, listener.msFor("app.b"))
        assertNull(tracker.state.currentPkg)
        assertEquals(
            listOf(
                Session("app.a", "label:app.a", t0, t1),
                Session("app.b", "label:app.b", t1, t2),
            ),
            listener.sessions,
        )
    }

    @Test
    fun samePackageActivitySwitchAtSameMillisecondDoesNotSplitSession() {
        val t0 = at("2026-01-01T10:00:00Z")
        val t1 = t0 + 4_000
        val t2 = t0 + 10_000
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t1)
        tracker.resumed("app.a", t1)
        tracker.paused("app.a", t2)
        tracker.flushStalePause()

        assertEquals(10_000L, listener.msFor("app.a"))
        assertEquals(listOf(Session("app.a", "label:app.a", t0, t2)), listener.sessions)
        assertEquals(1, listener.usages.count { it.launches > 0 })
    }

    @Test
    fun samePackageActivitySwitchWithinAFewMillisecondsDoesNotSplitSession() {
        val t0 = at("2026-01-01T10:00:00Z")
        val t1 = t0 + 4_000
        val t2 = t0 + 9_000
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t1)
        // 部分 ROM 的 Activity 切换时间戳相差几毫秒。
        tracker.resumed("app.a", t1 + 8)
        tracker.paused("app.a", t2)
        tracker.flushStalePause(t2 + 1)

        assertEquals(listOf(Session("app.a", "label:app.a", t0, t2)), listener.sessions)
        assertEquals(9_000L, listener.msFor("app.a"))
        assertEquals(1, listener.usages.count { it.launches > 0 })
    }

    @Test
    fun pausedAppStopsCountingEvenBeforeNextAppResumes() {
        val t0 = at("2026-01-01T10:00:00Z")
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t0 + 1_000)
        tracker.resumed("app.b", t0 + 4_000)
        tracker.paused("app.b", t0 + 6_000)
        tracker.flushStalePause()

        assertEquals(1_000L, listener.msFor("app.a"))
        assertEquals(2_000L, listener.msFor("app.b"))
        assertEquals(
            listOf(
                Session("app.a", "label:app.a", t0, t0 + 1_000),
                Session("app.b", "label:app.b", t0 + 4_000, t0 + 6_000),
            ),
            listener.sessions,
        )
    }

    @Test
    fun excludedPackagesAreNeverReportedAsCurrentApp() {
        val t0 = at("2026-01-01T10:00:00Z")
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t0 + 1_000)
        tracker.resumed("com.android.launcher3", t0 + 1_000)

        assertNull(tracker.state.currentPkg)
        assertNull(tracker.state.currentLabel)
        assertEquals(1_000L, listener.msFor("app.a"))
        assertEquals(0L, listener.msFor("com.android.launcher3"))
        assertEquals(1, listener.sessions.size)

        tracker.resumed("app.b", t0 + 2_000)
        assertEquals("app.b", tracker.state.currentPkg)
        assertEquals("label:app.b", tracker.state.currentLabel)
    }

    @Test
    fun restoredStateContinuesCountingAcrossServiceRestart() {
        val t0 = at("2026-01-01T10:00:00Z")
        val initial = UsageTracker.State(
            day = "2026-01-01",
            currentPkg = "app.a",
            currentLabel = "label:app.a",
            currentStart = t0,
            screenOn = true,
            screenOnStart = t0 - 1_000,
            unlockCount = 2,
            screenOnMs = 500,
        )
        val tracker = tracker(initial)

        tracker.paused("app.a", t0 + 3_000)
        tracker.flushStalePause()

        assertEquals(listOf(Session("app.a", "label:app.a", t0, t0 + 3_000)), listener.sessions)
        val snap = tracker.snapshot(t0 + 3_000)
        assertEquals(0L, snap.ongoingMs)
        assertEquals(500L + 4_000L, snap.screenOnMs)
        assertNull(snap.currentPackage)

        tracker.handle(UsageTracker.EVENT_SCREEN_NON_INTERACTIVE, null, t0 + 5_000)
        assertEquals(listOf("2026-01-01" to 6_000L), listener.screenOns)
        assertFalse(tracker.state.screenOn)
    }

    @Test
    fun usageAcrossMidnightIsSplitByLocalDay() {
        val t0 = at("2026-01-01T23:59:00Z")
        val tracker = tracker(UsageTracker.State(day = "2026-01-01"))

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t0 + 120_000)
        tracker.flushStalePause()

        assertEquals(
            60_000L,
            listener.usages.filter { it.day == "2026-01-01" }.sumOf { it.ms },
        )
        assertEquals(
            60_000L,
            listener.usages.filter { it.day == "2026-01-02" }.sumOf { it.ms },
        )
        assertEquals(1, listener.sessions.size)
        assertEquals(120_000L, listener.sessions.single().end - listener.sessions.single().start)
    }

    @Test
    fun sameMillisecondResumeArrivingInNextPollStillMerges() {
        val t0 = at("2026-01-01T10:00:00Z")
        val t1 = t0 + 4_000
        val t2 = t0 + 10_000
        val tracker = tracker()

        tracker.resumed("app.a", t0)
        tracker.paused("app.a", t1)
        // 游标停在 t1：同一毫秒的 RESUMED 可能下次查询才返回，不能先收尾。
        tracker.flushStalePause(t1)
        assertEquals("app.a", tracker.state.currentPkg)

        tracker.resumed("app.a", t1)
        tracker.paused("app.a", t2)
        tracker.flushStalePause(t2 + 1)

        assertEquals(listOf(Session("app.a", "label:app.a", t0, t2)), listener.sessions)
        assertEquals(10_000L, listener.msFor("app.a"))
    }

    @Test
    fun eventCursorDoesNotDropLaterEventsAtTheSameTimestamp() {
        val cursor = EventCursor()

        // 第一次查询只返回了同一毫秒的前 3 条事件。
        cursor.beginPoll()
        assertTrue(cursor.accept(100))
        assertTrue(cursor.accept(100))
        assertTrue(cursor.accept(100))
        assertEquals(100L, cursor.ts)
        assertEquals(3, cursor.seq)

        // 下次查询从同一时间戳重放，前 3 条跳过，第 4 条必须被处理。
        cursor.beginPoll()
        assertFalse(cursor.accept(100))
        assertFalse(cursor.accept(100))
        assertFalse(cursor.accept(100))
        assertTrue(cursor.accept(100))
        assertEquals(4, cursor.seq)
        assertFalse(cursor.accept(99))
        assertTrue(cursor.accept(101))
        assertEquals(101L, cursor.ts)
        assertEquals(1, cursor.seq)
    }
}
