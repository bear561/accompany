package com.accompany.app

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * 手机本地库：用量增量、会话队列、每日统计、同步游标。
 * 上传前先落本地，进程被杀也不会丢数据。
 *
 * 注意：这里手写 upsert 而不用 `ON CONFLICT DO UPDATE`，
 * 因为 minSdk 26 自带的 SQLite 3.18 还不支持 UPSERT（需要 3.24 / Android 11）。
 */
class LocalDb(context: Context) : SQLiteOpenHelper(context.applicationContext, DB_NAME, null, 1) {

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE usage (
                day TEXT NOT NULL,
                package TEXT NOT NULL,
                label TEXT,
                ms INTEGER NOT NULL DEFAULT 0,
                launches INTEGER NOT NULL DEFAULT 0,
                first_at INTEGER,
                last_at INTEGER,
                PRIMARY KEY (day, package)
            )
            """.trimIndent(),
        )
        db.execSQL(
            """
            CREATE TABLE sessions (
                id TEXT PRIMARY KEY,
                package TEXT NOT NULL,
                label TEXT,
                started_at INTEGER NOT NULL,
                ended_at INTEGER NOT NULL,
                duration_ms INTEGER NOT NULL,
                uploaded INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent(),
        )
        db.execSQL(
            """
            CREATE TABLE stats (
                day TEXT PRIMARY KEY,
                unlock_count INTEGER NOT NULL DEFAULT 0,
                screen_on_ms INTEGER NOT NULL DEFAULT 0,
                battery_avg INTEGER
            )
            """.trimIndent(),
        )
        db.execSQL("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)")
        db.execSQL("CREATE INDEX idx_sessions_uploaded ON sessions(uploaded, ended_at)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    private inline fun <T> inTransaction(block: (SQLiteDatabase) -> T): T {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val result = block(db)
            db.setTransactionSuccessful()
            return result
        } finally {
            db.endTransaction()
        }
    }

    // ---- usage ----

    fun addUsage(day: String, pkg: String, label: String?, ms: Long, launches: Int, firstAt: Long?, lastAt: Long?) {
        if (ms <= 0 && launches <= 0) return
        inTransaction { db ->
            var exists = false
            db.rawQuery(
                "SELECT ms, launches, first_at, last_at FROM usage WHERE day = ? AND package = ?",
                arrayOf(day, pkg),
            ).use { c ->
                if (c.moveToFirst()) {
                    exists = true
                    val oldFirst = if (c.isNull(2)) null else c.getLong(2)
                    val oldLast = if (c.isNull(3)) null else c.getLong(3)
                    val first = listOfNotNull(oldFirst, firstAt).minOrNull()
                    val last = listOfNotNull(oldLast, lastAt).maxOrNull()

                    val values = ContentValues().apply {
                        put("ms", c.getLong(0) + ms)
                        put("launches", c.getInt(1) + launches)
                        if (label != null) put("label", label)
                        if (first != null) put("first_at", first) else putNull("first_at")
                        if (last != null) put("last_at", last) else putNull("last_at")
                    }
                    db.update("usage", values, "day = ? AND package = ?", arrayOf(day, pkg))
                }
            }
            if (!exists) {
                val values = ContentValues().apply {
                    put("day", day)
                    put("package", pkg)
                    put("label", label)
                    put("ms", ms)
                    put("launches", launches)
                    if (firstAt != null) put("first_at", firstAt) else putNull("first_at")
                    if (lastAt != null) put("last_at", lastAt) else putNull("last_at")
                }
                db.insertWithOnConflict("usage", null, values, SQLiteDatabase.CONFLICT_REPLACE)
            }
        }
    }

    data class UsageRow(
        val day: String,
        val pkg: String,
        val label: String?,
        val ms: Long,
        val launches: Int,
        val firstAt: Long?,
        val lastAt: Long?,
    )

    fun usageForDay(day: String): List<UsageRow> {
        val out = mutableListOf<UsageRow>()
        readableDatabase.rawQuery(
            "SELECT day, package, label, ms, launches, first_at, last_at FROM usage WHERE day = ? ORDER BY ms DESC",
            arrayOf(day),
        ).use { c ->
            while (c.moveToNext()) {
                out += UsageRow(
                    day = c.getString(0),
                    pkg = c.getString(1),
                    label = if (c.isNull(2)) null else c.getString(2),
                    ms = c.getLong(3),
                    launches = c.getInt(4),
                    firstAt = if (c.isNull(5)) null else c.getLong(5),
                    lastAt = if (c.isNull(6)) null else c.getLong(6),
                )
            }
        }
        return out
    }

    // ---- stats ----

    fun addUnlock(day: String) {
        inTransaction { db ->
            val current = statsForDay(day)
            val values = ContentValues().apply {
                put("day", day)
                put("unlock_count", current.unlockCount + 1)
                put("screen_on_ms", current.screenOnMs)
                if (current.batteryAvg != null) put("battery_avg", current.batteryAvg) else putNull("battery_avg")
            }
            db.insertWithOnConflict("stats", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        }
    }

    fun addScreenOn(day: String, ms: Long) {
        if (ms <= 0) return
        inTransaction { db ->
            val current = statsForDay(day)
            val values = ContentValues().apply {
                put("day", day)
                put("unlock_count", current.unlockCount)
                put("screen_on_ms", current.screenOnMs + ms)
                if (current.batteryAvg != null) put("battery_avg", current.batteryAvg) else putNull("battery_avg")
            }
            db.insertWithOnConflict("stats", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        }
    }

    fun setBattery(day: String, level: Int) {
        inTransaction { db ->
            val current = statsForDay(day)
            val values = ContentValues().apply {
                put("day", day)
                put("unlock_count", current.unlockCount)
                put("screen_on_ms", current.screenOnMs)
                put("battery_avg", level)
            }
            db.insertWithOnConflict("stats", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        }
    }

    data class StatsRow(val unlockCount: Int, val screenOnMs: Long, val batteryAvg: Int?)

    fun statsForDay(day: String): StatsRow {
        readableDatabase.rawQuery(
            "SELECT unlock_count, screen_on_ms, battery_avg FROM stats WHERE day = ?",
            arrayOf(day),
        ).use { c ->
            if (c.moveToFirst()) {
                return StatsRow(c.getInt(0), c.getLong(1), if (c.isNull(2)) null else c.getInt(2))
            }
        }
        return StatsRow(0, 0, null)
    }

    // ---- sessions ----

    fun insertSession(id: String, pkg: String, label: String?, startedAt: Long, endedAt: Long) {
        val duration = endedAt - startedAt
        if (duration <= 0) return
        val values = ContentValues().apply {
            put("id", id)
            put("package", pkg)
            put("label", label)
            put("started_at", startedAt)
            put("ended_at", endedAt)
            put("duration_ms", duration)
            put("uploaded", 0)
        }
        writableDatabase.insertWithOnConflict("sessions", null, values, SQLiteDatabase.CONFLICT_IGNORE)
    }

    data class SessionRow(
        val id: String,
        val pkg: String,
        val label: String?,
        val startedAt: Long,
        val endedAt: Long,
        val durationMs: Long,
    )

    fun unuploadedSessions(limit: Int = 200): List<SessionRow> {
        val out = mutableListOf<SessionRow>()
        readableDatabase.rawQuery(
            "SELECT id, package, label, started_at, ended_at, duration_ms FROM sessions WHERE uploaded = 0 ORDER BY ended_at LIMIT ?",
            arrayOf(limit.toString()),
        ).use { c ->
            while (c.moveToNext()) {
                out += SessionRow(
                    id = c.getString(0),
                    pkg = c.getString(1),
                    label = if (c.isNull(2)) null else c.getString(2),
                    startedAt = c.getLong(3),
                    endedAt = c.getLong(4),
                    durationMs = c.getLong(5),
                )
            }
        }
        return out
    }

    fun markSessionsUploaded(ids: List<String>) {
        if (ids.isEmpty()) return
        val placeholders = ids.joinToString(",") { "?" }
        writableDatabase.execSQL(
            "UPDATE sessions SET uploaded = 1 WHERE id IN ($placeholders)",
            ids.toTypedArray(),
        )
    }

    // ---- meta ----

    fun meta(key: String): String? {
        readableDatabase.rawQuery("SELECT value FROM meta WHERE key = ?", arrayOf(key)).use { c ->
            return if (c.moveToFirst()) c.getString(0) else null
        }
    }

    fun setMeta(key: String, value: String) {
        val values = ContentValues().apply {
            put("key", key)
            put("value", value)
        }
        writableDatabase.insertWithOnConflict("meta", null, values, SQLiteDatabase.CONFLICT_REPLACE)
    }

    fun setMetas(values: Map<String, String>) {
        if (values.isEmpty()) return
        inTransaction { db ->
            for ((key, value) in values) {
                val row = ContentValues().apply {
                    put("key", key)
                    put("value", value)
                }
                db.insertWithOnConflict("meta", null, row, SQLiteDatabase.CONFLICT_REPLACE)
            }
        }
    }

    /** 保留 180 天日聚合、14 天会话；定期调用即可。 */
    fun cleanup(now: Long) {
        writableDatabase.execSQL("DELETE FROM sessions WHERE uploaded = 1 AND ended_at < ?", arrayOf(now - 14L * 86_400_000))
        writableDatabase.execSQL("DELETE FROM usage WHERE day < date('now', '-180 day')")
        writableDatabase.execSQL("DELETE FROM stats WHERE day < date('now', '-180 day')")
    }

    companion object {
        private const val DB_NAME = "accompany_local.db"
    }
}