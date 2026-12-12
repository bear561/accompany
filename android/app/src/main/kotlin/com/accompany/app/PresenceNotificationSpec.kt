package com.accompany.app

data class PresenceNotificationSpec(
    val channel: String,
    val id: Int,
    val alertOnce: Boolean,
    val silent: Boolean,
)

/**
 * 上线是独立事件，每次都响；离线合并为静默提示。
 * 两者用不同 ID，发其中一个时取消另一个，避免通知栏留下矛盾记录。
 */
fun presenceNotificationSpec(online: Boolean): PresenceNotificationSpec =
    if (online) {
        PresenceNotificationSpec(
            channel = NotificationHelper.CHANNEL_PRESENCE_ONLINE,
            id = NotificationHelper.ID_PRESENCE_ONLINE,
            alertOnce = false,
            silent = false,
        )
    } else {
        PresenceNotificationSpec(
            channel = NotificationHelper.CHANNEL_PRESENCE_OFFLINE,
            id = NotificationHelper.ID_PRESENCE_OFFLINE,
            alertOnce = true,
            silent = true,
        )
    }