package com.accompany.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat

object NotificationHelper {
    const val CHANNEL_SHARING = "sharing"
    const val CHANNEL_EVENTS = "partner_events"
    const val CHANNEL_CHAT = "chat"
    const val ID_SHARING = 1001
    private const val ID_EVENT = 1002
    private const val ID_CHAT = 1003
    private const val ID_FOCUS = 1004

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
            NotificationChannel(CHANNEL_EVENTS, "伴侣动态", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "对方上线或离线时提醒"
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_CHAT, "聊天消息", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "对方发来的消息"
            },
        )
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

    fun notifyPartnerEvent(context: Context, online: Boolean, name: String?) {
        val who = name?.takeIf { it.isNotBlank() } ?: "TA"
        val title = if (online) "$who 上线了" else "$who 离线了"
        val text = if (online) "现在可以看看 TA 在用什么" else "等 TA 回来"
        val notification = NotificationCompat.Builder(context, CHANNEL_EVENTS)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_EVENT)
            .build()
        context.getSystemService(NotificationManager::class.java)?.notify(ID_EVENT, notification)
    }

    fun notifyMessage(context: Context, name: String?, text: String, openIntent: PendingIntent) {
        val who = name?.takeIf { it.isNotBlank() } ?: "TA"
        val notification = NotificationCompat.Builder(context, CHANNEL_CHAT)
            .setSmallIcon(R.drawable.ic_stat_accompany)
            .setContentTitle(who)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setContentIntent(openIntent)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .build()
        context.getSystemService(NotificationManager::class.java)?.notify(ID_CHAT, notification)
    }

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