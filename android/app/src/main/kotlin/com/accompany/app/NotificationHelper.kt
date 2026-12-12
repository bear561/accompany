package com.accompany.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person

object NotificationHelper {
    const val CHANNEL_SHARING = "sharing"
    const val CHANNEL_CHAT = "chat_v2"
    const val CHANNEL_PRESENCE_ONLINE = "presence_online_v2"
    const val CHANNEL_PRESENCE_OFFLINE = "presence_offline_v2"
    const val ID_SHARING = 1001
    const val ID_CHAT = 1003
    private const val ID_FOCUS = 1004
    const val ID_PRESENCE_ONLINE = 1005
    const val ID_PRESENCE_OFFLINE = 1006
    private const val LEGACY_CHANNEL_CHAT = "chat"
    private const val LEGACY_CHANNEL_EVENTS = "partner_events"
    private const val PENDING_FLAGS =
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

    data class ChatLine(val text: String, val at: Long)

    fun createChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_SHARING, "共享状态", NotificationManager.IMPORTANCE_LOW).apply {
                description = "常驻通知，表明正在与伴侣互相共享"
                setShowBadge(false)
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_CHAT, "聊天消息", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "对方发来的消息，响铃并震动"
                setSound(notificationSound(), soundAttributes())
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 250, 150, 250)
                setShowBadge(true)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_PRESENCE_ONLINE,
                "伴侣上线",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "对方上线时提醒"
                setSound(notificationSound(), soundAttributes())
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 400)
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(
                CHANNEL_PRESENCE_OFFLINE,
                "伴侣离线",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "对方离线时静默提示"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            },
        )
        // 旧渠道重要性无法再调高，删除后由新的 *_v2 渠道接替。
        nm.deleteNotificationChannel(LEGACY_CHANNEL_CHAT)
        nm.deleteNotificationChannel(LEGACY_CHANNEL_EVENTS)
    }

    fun sharing(
        context: Context,
        paused: Boolean,
        detail: String?,
        toggleIntent: PendingIntent,
        openIntent: PendingIntent,
    ): Notification {
        val title = if (paused) "已暂停共享" else "正在与伴侣互相共享"
        val text = detail ?: if (paused) "对方暂时看不到你的状态" else "在线状态与 App 使用"
        return NotificationCompat.Builder(context, CHANNEL_SHARING)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openIntent)
            .setOngoing(!paused)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .addAction(R.drawable.ic_stat_accompany, if (paused) "恢复共享" else "暂停共享", toggleIntent)
            .build()
    }

    fun notifySharing(context: Context, notification: Notification) {
        context.getSystemService(NotificationManager::class.java)?.notify(ID_SHARING, notification)
    }

    /** 旧调用点兼容；新代码用 notifyMessages 传多条。 */
    fun notifyMessage(context: Context, name: String?, text: String, openIntent: PendingIntent) {
        notifyMessages(context, name, listOf(ChatLine(text, System.currentTimeMillis())), 1, openIntent)
    }

    fun notifyMessages(
        context: Context,
        name: String?,
        lines: List<ChatLine>,
        count: Int,
        openIntent: PendingIntent,
        silent: Boolean = false,
    ) {
        val who = name?.takeIf { it.isNotBlank() } ?: "TA"
        val person = Person.Builder().setName(who).setImportant(true).build()
        val style = NotificationCompat.MessagingStyle(person)
        val recent = lines.takeLast(3)
        for (line in recent) style.addMessage(line.text, line.at, person)
        val latest = recent.lastOrNull()
        val countLabel = if (count >= 99) "99+" else count.toString()
        val subText = if (count > 1) "$countLabel 条新消息" else "新消息"

        val builder = NotificationCompat.Builder(context, CHANNEL_CHAT)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setColor(0xFFE96A8B.toInt())
            .setContentTitle(who)
            .setContentText(latest?.text ?: "新消息")
            .setStyle(style)
            .setSubText(subText)
            .setNumber(count)
            .setWhen(latest?.at ?: System.currentTimeMillis())
            .setShowWhen(true)
            .setContentIntent(openIntent)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setBadgeIconType(NotificationCompat.BADGE_ICON_SMALL)
        if (silent) builder.setSilent(true).setOnlyAlertOnce(true)

        // 锁屏只看到条数，不暴露正文。
        val publicVersion = NotificationCompat.Builder(context, CHANNEL_CHAT)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle(who)
            .setContentText(subText)
            .setContentIntent(openIntent)
            .setAutoCancel(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()
        builder.setPublicVersion(publicVersion)

        context.getSystemService(NotificationManager::class.java)?.notify(ID_CHAT, builder.build())
    }

    fun notifyPartnerEvent(
        context: Context,
        online: Boolean,
        name: String?,
        openIntent: PendingIntent,
    ) {
        val who = name?.takeIf { it.isNotBlank() } ?: "TA"
        val spec = presenceNotificationSpec(online)
        val title = if (online) "$who 上线了" else "$who 离线了"
        val text = if (online) "现在可以看看 TA 在用什么" else "等 TA 回来"
        val nm = context.getSystemService(NotificationManager::class.java)
        // 上线/离线互斥，避免通知栏同时留着两条矛盾记录。
        nm?.cancel(if (online) ID_PRESENCE_OFFLINE else ID_PRESENCE_ONLINE)
        val builder = NotificationCompat.Builder(context, spec.channel)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openIntent)
            .setAutoCancel(true)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .setPriority(
                if (online) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_LOW,
            )
        if (spec.alertOnce) builder.setOnlyAlertOnce(true)
        if (spec.silent) builder.setSilent(true)
        nm?.notify(spec.id, builder.build())
    }

    /** 旧调用点兼容；新代码显式传 openIntent。 */
    fun notifyPartnerEvent(context: Context, online: Boolean, name: String?) {
        notifyPartnerEvent(context, online, name, statusIntent(context))
    }

    fun cancelChat(context: Context) {
        context.getSystemService(NotificationManager::class.java)?.cancel(ID_CHAT)
    }

    fun cancelPartnerEvents(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java) ?: return
        nm.cancel(ID_PRESENCE_ONLINE)
        nm.cancel(ID_PRESENCE_OFFLINE)
    }

    fun notifyTest(context: Context, openIntent: PendingIntent) {
        notifyMessages(
            context,
            "测试消息",
            listOf(ChatLine("这是一条测试通知，看到它说明通知正常", System.currentTimeMillis())),
            1,
            openIntent,
        )
    }

    fun channelStatus(context: Context): Map<String, Any?> {
        val nm = context.getSystemService(NotificationManager::class.java)
        fun channel(id: String): Map<String, Any?>? {
            val channel = nm?.getNotificationChannel(id) ?: return null
            return mapOf(
                "id" to channel.id,
                "name" to channel.name.toString(),
                "importance" to channel.importance,
            )
        }
        return mapOf(
            "enabled" to NotificationManagerCompat.from(context).areNotificationsEnabled(),
            "chat" to channel(CHANNEL_CHAT),
            "presence_online" to channel(CHANNEL_PRESENCE_ONLINE),
            "presence_offline" to channel(CHANNEL_PRESENCE_OFFLINE),
        )
    }

    fun chatIntent(context: Context): PendingIntent = tabIntent(context, "chat", 21)

    fun statusIntent(context: Context): PendingIntent = tabIntent(context, "status", 22)

    private fun tabIntent(context: Context, tab: String, requestCode: Int): PendingIntent =
        PendingIntent.getActivity(
            context,
            requestCode,
            Intent(context, MainActivity::class.java)
                .putExtra(MainActivity.EXTRA_TAB, tab)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PENDING_FLAGS,
        )

    private fun notificationSound(): Uri? =
        RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)

    private fun soundAttributes(): AudioAttributes =
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

    fun notifyFocus(context: Context, detail: String, openIntent: PendingIntent, endIntent: PendingIntent) {
        val notification = NotificationCompat.Builder(context, CHANNEL_SHARING)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle("一起专注中")
            .setContentText(detail)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .addAction(R.drawable.ic_stat_accompany, "结束专注", endIntent)
            .build()
        context.getSystemService(NotificationManager::class.java)?.notify(ID_FOCUS, notification)
    }

    fun cancelFocus(context: Context) {
        context.getSystemService(NotificationManager::class.java)?.cancel(ID_FOCUS)
    }
}