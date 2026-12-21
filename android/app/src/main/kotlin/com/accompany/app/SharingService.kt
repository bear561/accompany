package com.accompany.app

import android.app.PendingIntent
import android.app.KeyguardManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject

/**
 * 前台服务：采集、心跳、批量上传、接收对方状态。
 * 使用 specialUse 类型，避开 Android 15 对 dataSync 的 6 小时/24 小时上限。
 */
class SharingService : Service(), SyncClient.Listener {

    private lateinit var prefs: Prefs
    private lateinit var db: LocalDb
    private lateinit var collector: UsageCollector
    private lateinit var sync: SyncClient
    private lateinit var handlerThread: HandlerThread
    private lateinit var handler: Handler

    @Volatile private var battery = -1
    @Volatile private var charging = false
    private var lastUploadAt = 0L
    private var lastScreenOn = true
    private var lastCleanupAt = 0L
    private var lastNotifiedLabel: String? = null
    private var lastNotifiedPaused: Boolean? = null
    private var lastSavedBattery = -1
    private var lastSavedBatteryAt = 0L
    private var focusEndAt = 0L
    private var focusStrict = false
    private var strictUnlockedAt = 0L
    @Volatile private var catchUpInFlight = false
    @Volatile private var lastCatchUpAt = 0L
    @Volatile private var pendingOfflineNotify: Runnable? = null

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            battery = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
            charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
                status == BatteryManager.BATTERY_STATUS_FULL
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            try {
                doTick()
            } catch (e: Exception) {
                Log.w(TAG, "tick failed", e)
            }
            val delay = if (collector.screenOn) SCREEN_ON_INTERVAL_MS else SCREEN_OFF_INTERVAL_MS
            handler.postDelayed(this, delay)
        }
    }

    override fun onCreate() {
        super.onCreate()
        running = true
        prefs = Prefs(this)
        db = LocalDb(this)
        collector = UsageCollector(this, db)
        NotificationHelper.createChannels(this)

        registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))

        handlerThread = HandlerThread("accompany-collector").also { it.start() }
        handler = Handler(handlerThread.looper)

        sync = SyncClient(prefs, this)
        startInForeground()

        if (prefs.isPaired) sync.connect()
        handler.post(tick)
        restoreFocus()
        restoreChatNotification()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PAUSE -> setSharing(false)
            ACTION_RESUME -> setSharing(true)
            ACTION_FOCUS_END -> {
                sync.focusEnd()
                endFocusLocal()
            }
            ACTION_FOCUS_LOCAL -> {
                beginFocus(
                    endsAt = intent.getLongExtra("ends_at", 0L),
                    strict = intent.getBooleanExtra("strict", false),
                )
            }
            ACTION_FOCUS_LOCAL_END -> endFocusLocal()
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
            else -> if (prefs.isPaired && !sync.isConnected()) sync.connect()
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        running = false
        cancelPendingOffline()
        try { unregisterReceiver(batteryReceiver) } catch (_: Exception) { /* not registered */ }
        handler.removeCallbacksAndMessages(null)
        handler.post { collector.flush() }
        handlerThread.quitSafely()
        sync.disconnect()
        super.onDestroy()
    }

    private fun startInForeground() {
        val toggle = togglePendingIntent()
        val open = PendingIntent.getActivity(
            this,
            13,
            Intent(this, MainActivity::class.java),
            PENDING_FLAGS,
        )
        val notification = NotificationHelper.sharing(this, !prefs.sharingEnabled, null, toggle, open)
        val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
        ServiceCompat.startForeground(this, NotificationHelper.ID_SHARING, notification, type)
    }

    private fun togglePendingIntent(): PendingIntent {
        val action = if (prefs.sharingEnabled) ACTION_PAUSE else ACTION_RESUME
        val requestCode = if (prefs.sharingEnabled) 11 else 12
        return PendingIntent.getForegroundService(
            this,
            requestCode,
            Intent(this, SharingService::class.java).setAction(action),
            PENDING_FLAGS,
        )
    }

    private fun setSharing(enabled: Boolean) {
        prefs.sharingEnabled = enabled
        updateNotification(null)
        sync.setSharing(enabled) { ok ->
            AppEvents.emit("sharing", mapOf("enabled" to enabled, "synced" to ok))
        }
        if (enabled) sync.connect()
    }

    private fun doTick() {
        val snap = collector.poll()
        val now = System.currentTimeMillis()

        if (battery >= 0 && (battery != lastSavedBattery || now - lastSavedBatteryAt >= 5 * 60_000L)) {
            db.setBattery(snap.day, battery)
            lastSavedBattery = battery
            lastSavedBatteryAt = now
        }

        if (prefs.isPaired && prefs.sharingEnabled) {
            sync.sendPresence(buildPresence(snap))
            val screenOff = lastScreenOn && !snap.screenOn
            if (screenOff || now - lastUploadAt >= UPLOAD_INTERVAL_MS) upload(snap)
        }
        lastScreenOn = snap.screenOn

        updateNotification(snap.currentLabel)

        if (now - lastCleanupAt >= CLEANUP_INTERVAL_MS) {
            lastCleanupAt = now
            db.cleanup(now)
        }

        AppEvents.emit("snapshot", mapOf(
            "package" to snap.currentPackage,
            "label" to snap.currentLabel,
            "screen_on" to snap.screenOn,
            "unlock_count" to snap.unlockCount,
            "screen_on_ms" to snap.screenOnMs,
            "day" to snap.day,
        ))
    }

    private fun buildPresence(snap: UsageCollector.Snapshot): JSONObject = JSONObject().apply {
        put("online", true)
        put("screen_on", snap.screenOn)
        put("foreground_pkg", snap.currentPackage ?: JSONObject.NULL)
        put("foreground_label", snap.currentLabel ?: JSONObject.NULL)
        if (battery >= 0) put("battery", battery)
        put("charging", charging)
    }

    private fun upload(snap: UsageCollector.Snapshot) {
        val payload = JSONObject().apply {
            put("app_version", versionName())
            put("presence", buildPresence(snap))
        }

        val usage = JSONArray()
        val byPackage = LinkedHashMap<String, JSONObject>()
        for (row in db.usageForDay(snap.day)) {
            byPackage[row.pkg] = JSONObject().apply {
                put("day", row.day)
                put("package", row.pkg)
                put("label", row.label ?: JSONObject.NULL)
                put("foreground_ms", row.ms)
                put("launch_count", row.launches)
                if (row.firstAt != null) put("first_at", row.firstAt) else put("first_at", JSONObject.NULL)
                if (row.lastAt != null) put("last_at", row.lastAt) else put("last_at", JSONObject.NULL)
            }
        }

        // 正在使用的 App 还没结束，把这一段实时算进去；服务端 MAX 合并不会重复计数。
        val now = System.currentTimeMillis()
        val current = snap.currentPackage
        if (current != null && snap.ongoingMs > 0) {
            val existing = byPackage[current]
            if (existing != null) {
                existing.put("foreground_ms", existing.optLong("foreground_ms") + snap.ongoingMs)
                existing.put("last_at", now)
            } else {
                byPackage[current] = JSONObject().apply {
                    put("day", snap.day)
                    put("package", current)
                    put("label", snap.currentLabel ?: JSONObject.NULL)
                    put("foreground_ms", snap.ongoingMs)
                    put("launch_count", 0)
                    put("first_at", now - snap.ongoingMs)
                    put("last_at", now)
                }
            }
        }
        for (row in byPackage.values) usage.put(row)
        payload.put("usage_daily", usage)

        val sessionRows = db.unuploadedSessions(200)
        val sessions = JSONArray()
        for (row in sessionRows) {
            sessions.put(JSONObject().apply {
                put("id", row.id)
                put("package", row.pkg)
                put("label", row.label ?: JSONObject.NULL)
                put("started_at", row.startedAt)
                put("ended_at", row.endedAt)
                put("duration_ms", row.durationMs)
            })
        }
        payload.put("sessions", sessions)

        val stats = db.statsForDay(snap.day)
        payload.put("daily_stats", JSONObject().apply {
            put("day", snap.day)
            put("unlock_count", stats.unlockCount)
            put("screen_on_ms", stats.screenOnMs)
            if (stats.batteryAvg != null) put("battery_avg", stats.batteryAvg)
        })

        val ids = sessionRows.map { it.id }
        sync.sync(payload) { ok ->
            if (ok) {
                handler.post {
                    db.markSessionsUploaded(ids)
                    lastUploadAt = System.currentTimeMillis()
                    AppEvents.emit("synced", mapOf(
                        "usage_rows" to usage.length(),
                        "sessions" to sessionRows.size,
                        "day" to snap.day,
                    ))
                }
            }
        }
    }

    private fun updateNotification(currentLabel: String?) {
        val paused = !prefs.sharingEnabled
        if (lastNotifiedLabel == currentLabel && lastNotifiedPaused == paused) return
        lastNotifiedLabel = currentLabel
        lastNotifiedPaused = paused

        val toggle = togglePendingIntent()
        val open = PendingIntent.getActivity(
            this,
            13,
            Intent(this, MainActivity::class.java),
            PENDING_FLAGS,
        )
        val detail = when {
            paused -> null
            currentLabel != null -> "当前：$currentLabel"
            else -> "在线状态与 App 使用"
        }
        NotificationHelper.notifySharing(
            this,
            NotificationHelper.sharing(this, paused, detail, toggle, open),
        )
    }

    // ---- SyncClient.Listener ----

    override fun onConnected() {
        AppEvents.emit("connection", mapOf("connected" to true))
        // 断线期间可能在本地暂停/恢复了共享，重连后把状态同步给服务端。
        sync.setSharing(prefs.sharingEnabled)
        if (!prefs.sharingEnabled) return
        // 在采集线程上读取快照，避免跨线程读到半更新状态。
        handler.post { sync.sendPresence(buildPresence(collector.snapshot())) }
    }

    override fun onDisconnected() {
        AppEvents.emit("connection", mapOf("connected" to false))
    }

    override fun onMessage(type: String, payload: JSONObject?) {
        when (type) {
            "hello" -> {
                handleHello(payload)
                AppEvents.emit(type, payload?.toMap() ?: emptyMap())
            }
            "message" -> handlePartnerMessage(payload)
            "presence" -> {
                handlePartnerPresence(payload)
                AppEvents.emit(type, payload?.toMap() ?: emptyMap())
            }
            "focus" -> {
                handleFocus(payload)
                AppEvents.emit(type, payload?.toMap() ?: emptyMap())
            }
            "unpaired" -> {
                synchronized(chatStateLock) {
                    prefs.clearPairing()
                    chatNotifyDeduper.reset()
                }
                ChatVisibility.visible = false
                NotificationHelper.cancelChat(this)
                NotificationHelper.cancelPartnerEvents(this)
                AppEvents.emit(type, payload?.toMap() ?: emptyMap())
                handler.post { stopSelf() }
            }
            else -> AppEvents.emit(type, payload?.toMap() ?: emptyMap())
        }
    }

    private fun handleFocus(payload: JSONObject?) {
        payload ?: return
        when (payload.optString("action")) {
            "start" -> {
                // 只有本人开启过「允许对方发起专注」才会真的锁屏。
                if (!prefs.focusAllowed) return
                beginFocus(
                    endsAt = payload.optLong("ends_at", 0L),
                    // 服务端 JSON 里 strict 是数字 1/0，optBoolean 对数字会返回默认值 false。
                    strict = payload.optBoolean("strict", false) || payload.optInt("strict", 0) == 1,
                )
            }
            "end" -> endFocusLocal()
        }
    }

    private fun beginFocus(endsAt: Long, strict: Boolean) {
        android.util.Log.d(
            "AccompanyFocus",
            "beginFocus endsAt=$endsAt strict=$strict strictAllowed=${prefs.strictFocusAllowed}",
        )
        // 先保存会话状态，即使本次锁屏失败，进程重启后也能恢复。
        focusStrict = strict && prefs.strictFocusAllowed
        focusEndAt = endsAt
        prefs.focusEndAt = endsAt
        prefs.focusStrictActive = focusStrict
        val locked = Focus.lockNow(this)
        android.util.Log.d("AccompanyFocus", "beginFocus lockNow=$locked")
        val detail = buildString {
            if (focusStrict) append("严格模式 · ")
            if (endsAt > 0) append("至 ${clock(endsAt)} · ")
            append("打开陪伴可结束")
        }
        val open = PendingIntent.getActivity(
            this,
            16,
            Intent(this, MainActivity::class.java),
            PENDING_FLAGS,
        )
        val end = PendingIntent.getForegroundService(
            this,
            15,
            Intent(this, SharingService::class.java).setAction(ACTION_FOCUS_END),
            PENDING_FLAGS,
        )
        NotificationHelper.notifyFocus(this, detail, open, end)
        scheduleFocusEnd(endsAt)
        if (focusStrict) startStrictLoop() else stopStrictLoop()
    }

    private fun scheduleFocusEnd(endsAt: Long) {
        focusEndAt = endsAt
        val delay = (endsAt - System.currentTimeMillis()).coerceAtLeast(0L)
        handler.postDelayed({
            if (focusEndAt != 0L && System.currentTimeMillis() >= focusEndAt) endFocusLocal()
        }, delay)
    }

    /**
     * 严格模式：专注期间用户解锁后，如果不在「陪伴」里，宽限几秒再锁回去。
     * 用户始终可以用自己的密码解锁，也可以打开 App 点「结束」。
     */
    private val strictTick = object : Runnable {
        override fun run() {
            if (focusEndAt == 0L || !focusStrict) return
            val now = System.currentTimeMillis()
            if (now >= focusEndAt) {
                endFocusLocal()
                return
            }
            val keyguard = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            val deviceLocked = keyguard.isDeviceLocked
            when {
                deviceLocked -> strictUnlockedAt = 0L
                AppVisibility.foreground -> strictUnlockedAt = 0L
                collector.currentPackage == packageName -> strictUnlockedAt = 0L
                // 已解锁且不在「陪伴」里（包括桌面、系统页等被排除的页面）就开始倒计时。
                else -> {
                    if (strictUnlockedAt == 0L) strictUnlockedAt = now
                    if (now - strictUnlockedAt >= STRICT_GRACE_MS) {
                        android.util.Log.d("AccompanyFocus", "strictTick -> lockNow")
                        Focus.lockNow(this@SharingService)
                        strictUnlockedAt = 0L
                    }
                }
            }
            handler.postDelayed(this, STRICT_TICK_MS)
        }
    }

    private fun startStrictLoop() {
        handler.removeCallbacks(strictTick)
        strictUnlockedAt = 0L
        handler.postDelayed(strictTick, STRICT_TICK_MS)
    }

    private fun stopStrictLoop() {
        focusStrict = false
        strictUnlockedAt = 0L
        handler.removeCallbacks(strictTick)
    }

    private fun endFocusLocal() {
        focusEndAt = 0L
        prefs.focusEndAt = 0L
        prefs.focusStrictActive = false
        stopStrictLoop()
        NotificationHelper.cancelFocus(this)
    }

    /** 进程被杀后恢复进行中的专注：重新显示通知、到期结束、严格模式继续生效。 */
    private fun restoreFocus() {
        val endsAt = prefs.focusEndAt
        android.util.Log.d(
            "AccompanyFocus",
            "restoreFocus endsAt=$endsAt strictActive=${prefs.focusStrictActive} now=${System.currentTimeMillis()}",
        )
        if (endsAt <= System.currentTimeMillis()) {
            prefs.focusEndAt = 0L
            prefs.focusStrictActive = false
            return
        }
        focusEndAt = endsAt
        focusStrict = prefs.focusStrictActive && prefs.strictFocusAllowed
        val detail = buildString {
            if (focusStrict) append("严格模式 · ")
            append("至 ${clock(endsAt)} · 打开陪伴可结束")
        }
        val open = PendingIntent.getActivity(
            this,
            16,
            Intent(this, MainActivity::class.java),
            PENDING_FLAGS,
        )
        val end = PendingIntent.getForegroundService(
            this,
            15,
            Intent(this, SharingService::class.java).setAction(ACTION_FOCUS_END),
            PENDING_FLAGS,
        )
        NotificationHelper.notifyFocus(this, detail, open, end)
        scheduleFocusEnd(endsAt)
        if (focusStrict) startStrictLoop()
    }

    private fun clock(ts: Long): String =
        java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault()).format(java.util.Date(ts))

    private fun handleHello(payload: JSONObject?) {
        payload ?: return
        synchronized(chatStateLock) {
            val name = payload.optJSONObject("partner")
                ?.optString("name")
                ?.takeIf { it.isNotBlank() }
            if (name != null) prefs.partnerName = name

            val presence = payload.optJSONObject("partner_presence")
            if (presence != null) {
                prefs.lastPartnerOnline = presence.optInt("online", 0) == 1
            }

            if (prefs.lastReadAt < 0) {
                prefs.lastReadAt = payload.optLong("server_ts", System.currentTimeMillis())
            }
        }
        catchUpMessages()
    }

    private fun handlePartnerMessage(payload: JSONObject?) {
        payload ?: return
        val text = payload.optString("text").takeIf { it.isNotBlank() } ?: return
        val id = payload.optString("id")
        val at = payload.optLong("created_at", System.currentTimeMillis())
        val sender = payload.optString("sender_device_id")
        var unread = 0

        synchronized(chatStateLock) {
            val name = payload.optString("name").takeIf { it.isNotBlank() }
                ?: prefs.partnerName?.takeIf { it.isNotBlank() }
                ?: "TA"
            prefs.partnerName = name
            prefs.lastSeenAt = maxOf(prefs.lastSeenAt, at)
            unread = prefs.unreadCount

            if (sender.isNotEmpty() && sender == prefs.deviceId) {
                // 自己发的消息不计未读。
            } else if (ChatVisibility.visible) {
                prefs.lastReadAt = maxOf(prefs.lastReadAt, at)
                prefs.unreadCount = 0
                prefs.recentMessagesJson = null
                chatNotifyDeduper.reset()
                NotificationHelper.cancelChat(this)
                unread = 0
            } else {
                val lines = readRecentMessages().toMutableList()
                lines.add(JSONObject().put("id", id).put("text", text).put("created_at", at))
                writeRecentMessages(lines)
                prefs.unreadCount = minOf(prefs.unreadCount + 1, 99)
                unread = prefs.unreadCount
                if (chatNotifyDeduper.shouldNotify(unread, id)) {
                    NotificationHelper.notifyMessages(
                        this,
                        name,
                        readRecentMessages().map {
                            NotificationHelper.ChatLine(
                                it.optString("text"),
                                it.optLong("created_at"),
                            )
                        },
                        unread,
                        NotificationHelper.chatIntent(this),
                    )
                }
            }
        }

        AppEvents.emit("message", payload.toMap() + ("unread" to unread))
    }

    private fun readRecentMessages(): List<JSONObject> {
        val raw = prefs.recentMessagesJson ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            buildList {
                for (i in 0 until arr.length()) {
                    arr.optJSONObject(i)?.let { add(it) }
                }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun writeRecentMessages(lines: List<JSONObject>) {
        val arr = JSONArray()
        for (line in lines.takeLast(3)) arr.put(line)
        prefs.recentMessagesJson = arr.toString()
    }

    private fun catchUpMessages() {
        val lastRead = synchronized(chatStateLock) {
            if (prefs.lastReadAt < 0) return
            if (catchUpInFlight) return
            val now = System.currentTimeMillis()
            if (now - lastCatchUpAt < 10_000L) return
            catchUpInFlight = true
            lastCatchUpAt = now
            prefs.lastReadAt
        }
        sync.fetchMessages(lastRead) { messages ->
            handler.post {
                synchronized(chatStateLock) {
                    catchUpInFlight = false
                }
                applyCatchUp(messages)
            }
        }
    }

    private fun applyCatchUp(messages: List<JSONObject>) {
        synchronized(chatStateLock) {
            val lastRead = prefs.lastReadAt
            val partnerMessages = messages
                .filter { it.optString("sender_device_id") != prefs.deviceId }
                .filter { it.optLong("created_at", 0L) > lastRead }
                .distinctBy { it.optString("id") }
                .sortedBy { it.optLong("created_at", 0L) }

            if (partnerMessages.isEmpty()) {
                if (prefs.unreadCount == 0) NotificationHelper.cancelChat(this)
                return
            }

            val maxAt = partnerMessages.maxOf { it.optLong("created_at", 0L) }
            prefs.lastSeenAt = maxOf(prefs.lastSeenAt, maxAt)

            if (ChatVisibility.visible) {
                prefs.lastReadAt = maxOf(prefs.lastReadAt, maxAt)
                prefs.unreadCount = 0
                prefs.recentMessagesJson = null
                chatNotifyDeduper.reset()
                NotificationHelper.cancelChat(this)
                return
            }

            val count = minOf(partnerMessages.size, 99)
            val lines = partnerMessages.takeLast(3).map {
                JSONObject()
                    .put("id", it.optString("id"))
                    .put("text", it.optString("text"))
                    .put("created_at", it.optLong("created_at", 0L))
            }
            writeRecentMessages(lines)
            prefs.unreadCount = count

            val latestId = partnerMessages.last().optString("id")
            if (!chatNotifyDeduper.shouldNotify(count, latestId)) return
            NotificationHelper.notifyMessages(
                this,
                prefs.partnerName,
                lines.map {
                    NotificationHelper.ChatLine(it.optString("text"), it.optLong("created_at"))
                },
                count,
                NotificationHelper.chatIntent(this),
            )
        }
    }

    private fun restoreChatNotification() {
        synchronized(chatStateLock) {
            if (prefs.unreadCount <= 0 || ChatVisibility.visible) return
            val lines = readRecentMessages()
            if (lines.isEmpty()) return
            chatNotifyDeduper.remember(prefs.unreadCount, lines.last().optString("id"))
            NotificationHelper.notifyMessages(
                this,
                prefs.partnerName,
                lines.map {
                    NotificationHelper.ChatLine(it.optString("text"), it.optLong("created_at"))
                },
                prefs.unreadCount,
                NotificationHelper.chatIntent(this),
                silent = true,
            )
        }
    }

    private fun handlePartnerPresence(payload: JSONObject?) {
        payload ?: return
        if (!payload.optBoolean("sharing_enabled", true)) return
        val updatedAt = payload.optLong("updated_at", 0L)
        val fresh = updatedAt > 0 && System.currentTimeMillis() - updatedAt < FRESH_EVENT_MS
        if (!fresh) return

        val online = payload.optInt("online", 0) == 1
        val name = synchronized(chatStateLock) {
            if (prefs.lastPartnerOnline == online) return
            prefs.lastPartnerOnline = online
            val next = payload.optString("name").takeIf { it.isNotBlank() }
                ?: prefs.partnerName?.takeIf { it.isNotBlank() }
                ?: "TA"
            prefs.partnerName = next
            next
        }

        if (online) {
            cancelPendingOffline()
            if (AppVisibility.foreground) {
                AppEvents.emit("partner_online", mapOf("name" to name))
            } else {
                NotificationHelper.notifyPartnerEvent(
                    this,
                    true,
                    name,
                    NotificationHelper.statusIntent(this),
                )
            }
        } else if (!AppVisibility.foreground) {
            scheduleOfflineNotification(name)
        }
    }

    private fun scheduleOfflineNotification(name: String) {
        cancelPendingOffline()
        val runnable = Runnable {
            pendingOfflineNotify = null
            if (prefs.lastPartnerOnline == false && !AppVisibility.foreground) {
                NotificationHelper.notifyPartnerEvent(
                    this,
                    false,
                    name,
                    NotificationHelper.statusIntent(this),
                )
            }
        }
        pendingOfflineNotify = runnable
        handler.postDelayed(runnable, 15_000L)
    }

    private fun cancelPendingOffline() {
        pendingOfflineNotify?.let { handler.removeCallbacks(it) }
        pendingOfflineNotify = null
    }

    private fun versionName(): String? = try {
        packageManager.getPackageInfo(packageName, 0).versionName
    } catch (_: Exception) {
        null
    }

    companion object {
        private const val TAG = "SharingService"
        private const val SCREEN_ON_INTERVAL_MS = 3_000L
        private const val SCREEN_OFF_INTERVAL_MS = 60_000L
        private const val UPLOAD_INTERVAL_MS = 5 * 60_000L
        private const val CLEANUP_INTERVAL_MS = 6 * 60 * 60_000L
        private const val FRESH_EVENT_MS = 60_000L
        private const val STRICT_GRACE_MS = 5_000L
        private const val STRICT_TICK_MS = 1_000L
        private const val PENDING_FLAGS = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        private val chatStateLock = Any()
        private val chatNotifyDeduper = ChatNotifyDeduper()

        const val ACTION_START = "com.accompany.app.action.START"
        const val ACTION_PAUSE = "com.accompany.app.action.PAUSE"
        const val ACTION_RESUME = "com.accompany.app.action.RESUME"
        const val ACTION_FOCUS_END = "com.accompany.app.action.FOCUS_END"
        const val ACTION_FOCUS_LOCAL = "com.accompany.app.action.FOCUS_LOCAL"
        const val ACTION_FOCUS_LOCAL_END = "com.accompany.app.action.FOCUS_LOCAL_END"
        const val ACTION_STOP = "com.accompany.app.action.STOP"

        @Volatile
        var running: Boolean = false

        fun start(context: Context) {
            val intent = Intent(context, SharingService::class.java).setAction(ACTION_START)
            ContextCompat.startForegroundService(context, intent)
        }

        fun clearChat(context: Context) {
            synchronized(chatStateLock) {
                Prefs(context).clearPairing()
                chatNotifyDeduper.reset()
                NotificationHelper.cancelChat(context)
                NotificationHelper.cancelPartnerEvents(context)
            }
        }

        fun markChatRead(context: Context, until: Long) {
            if (!AppVisibility.foreground) return
            synchronized(chatStateLock) {
                val prefs = Prefs(context)
                if (until > 0) prefs.lastReadAt = maxOf(prefs.lastReadAt, until)
                prefs.unreadCount = 0
                prefs.recentMessagesJson = null
                chatNotifyDeduper.reset()
                NotificationHelper.cancelChat(context)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SharingService::class.java))
        }

        /** 只结束本机专注/严格模式，不再重复请求服务端。 */
        fun endLocalFocus(context: Context) {
            ContextCompat.startForegroundService(
                context,
                Intent(context, SharingService::class.java).setAction(ACTION_FOCUS_LOCAL_END),
            )
        }
    }
}

/** Flutter 未挂载时 sink 为空，服务仍然照常工作。 */
object AppEvents {
    @Volatile
    var sink: io.flutter.plugin.common.EventChannel.EventSink? = null

    fun emit(type: String, payload: Map<String, Any?>) {
        val event = mapOf("type" to type, "payload" to payload)
        Handler(Looper.getMainLooper()).post { sink?.success(event) }
    }
}

private fun JSONObject.toMap(): Map<String, Any?> {
    val map = HashMap<String, Any?>()
    for (key in keys()) {
        map[key] = when (val value = opt(key)) {
            null, JSONObject.NULL -> null
            is JSONObject -> value.toMap()
            is JSONArray -> List(value.length()) { i ->
                when (val item = value.opt(i)) {
                    JSONObject.NULL -> null
                    is JSONObject -> item.toMap()
                    else -> item
                }
            }
            else -> value
        }
    }
    return map
}