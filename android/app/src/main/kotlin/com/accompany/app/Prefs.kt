package com.accompany.app

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKeys

/**
 * 设备凭据与服务端配置。由原生层持有，因为开机自启时 Flutter 引擎还没起来。
 */
class Prefs(context: Context) {

    private val appContext = context.applicationContext

    private val prefs: SharedPreferences = try {
        val masterKeyAlias = MasterKeys.getOrCreate(MasterKeys.AES256_GCM_SPEC)
        EncryptedSharedPreferences.create(
            "accompany_secure",
            masterKeyAlias,
            appContext,
            EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
            EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
        )
    } catch (_: Exception) {
        // Keystore 异常（极少数机型）时退化为私有 SharedPreferences，保证服务仍可工作。
        appContext.getSharedPreferences("accompany_secure_fallback", Context.MODE_PRIVATE)
    }

    var token: String?
        get() = prefs.getString(KEY_TOKEN, null)
        set(value) = prefs.edit().putString(KEY_TOKEN, value).apply()

    var deviceId: String?
        get() = prefs.getString(KEY_DEVICE_ID, null)
        set(value) = prefs.edit().putString(KEY_DEVICE_ID, value).apply()

    var pairId: String?
        get() = prefs.getString(KEY_PAIR_ID, null)
        set(value) = prefs.edit().putString(KEY_PAIR_ID, value).apply()

    var serverUrl: String
        get() = prefs.getString(KEY_SERVER_URL, null) ?: DEFAULT_SERVER_URL
        set(value) = prefs.edit().putString(KEY_SERVER_URL, value.trimEnd('/')).apply()

    var sharingEnabled: Boolean
        get() = prefs.getBoolean(KEY_SHARING, true)
        set(value) = prefs.edit().putBoolean(KEY_SHARING, value).apply()

    var focusAllowed: Boolean
        get() = prefs.getBoolean(KEY_FOCUS, false)
        set(value) = prefs.edit().putBoolean(KEY_FOCUS, value).apply()

    var strictFocusAllowed: Boolean
        get() = prefs.getBoolean(KEY_STRICT_FOCUS, false)
        set(value) = prefs.edit().putBoolean(KEY_STRICT_FOCUS, value).apply()

    /** 进行中的专注会话；进程被杀后用于恢复。 */
    var focusEndAt: Long
        get() = prefs.getLong(KEY_FOCUS_END, 0L)
        set(value) = prefs.edit().putLong(KEY_FOCUS_END, value).apply()

    var focusStrictActive: Boolean
        get() = prefs.getBoolean(KEY_FOCUS_STRICT, false)
        set(value) = prefs.edit().putBoolean(KEY_FOCUS_STRICT, value).apply()

    /** 首次启动权限引导是否走完。 */
    var onboardingDone: Boolean
        get() = prefs.getBoolean(KEY_ONBOARDING_DONE, false)
        set(value) = prefs.edit().putBoolean(KEY_ONBOARDING_DONE, value).apply()

    /** 上次检查更新的时间，用于 24 小时节流。 */
    var lastUpdateCheckAt: Long
        get() = prefs.getLong(KEY_UPDATE_CHECK_AT, 0L)
        set(value) = prefs.edit().putLong(KEY_UPDATE_CHECK_AT, value).apply()

    var deviceName: String
        get() = prefs.getString(KEY_DEVICE_NAME, null) ?: defaultDeviceName()
        set(value) = prefs.edit().putString(KEY_DEVICE_NAME, value).apply()

    var lastPartnerOnline: Boolean?
        get() = if (prefs.contains(KEY_PARTNER_ONLINE)) prefs.getBoolean(KEY_PARTNER_ONLINE, false) else null
        set(value) {
            if (value == null) prefs.edit().remove(KEY_PARTNER_ONLINE).apply()
            else prefs.edit().putBoolean(KEY_PARTNER_ONLINE, value).apply()
        }

    /** 最后已读消息的 created_at；-1 表示尚未初始化。 */
    var lastReadAt: Long
        get() = prefs.getLong(KEY_LAST_READ_AT, -1L)
        set(value) = prefs.edit().putLong(KEY_LAST_READ_AT, value).apply()

    var lastSeenAt: Long
        get() = prefs.getLong(KEY_LAST_SEEN_AT, 0L)
        set(value) = prefs.edit().putLong(KEY_LAST_SEEN_AT, value).apply()

    var unreadCount: Int
        get() = prefs.getInt(KEY_UNREAD_COUNT, 0)
        set(value) = prefs.edit().putInt(KEY_UNREAD_COUNT, value).apply()

    /** 最近 3 条对方消息的 JSON 数组，用于重建通知。 */
    var recentMessagesJson: String?
        get() = prefs.getString(KEY_RECENT_MESSAGES, null)
        set(value) = prefs.edit().putString(KEY_RECENT_MESSAGES, value).apply()

    var partnerName: String?
        get() = prefs.getString(KEY_PARTNER_NAME, null)
        set(value) = prefs.edit().putString(KEY_PARTNER_NAME, value).apply()

    val isPaired: Boolean
        get() = !token.isNullOrBlank() && !pairId.isNullOrBlank()

    fun savePairing(token: String, deviceId: String, pairId: String) {
        clearChatState()
        prefs.edit()
            .putString(KEY_TOKEN, token)
            .putString(KEY_DEVICE_ID, deviceId)
            .putString(KEY_PAIR_ID, pairId)
            .putBoolean(KEY_SHARING, true)
            .remove(KEY_PARTNER_ONLINE)
            .apply()
    }

    fun clearPairing() {
        clearChatState()
        prefs.edit()
            .remove(KEY_TOKEN)
            .remove(KEY_DEVICE_ID)
            .remove(KEY_PAIR_ID)
            .remove(KEY_PARTNER_ONLINE)
            .apply()
    }

    fun clearChatState() {
        prefs.edit()
            .putLong(KEY_LAST_READ_AT, -1L)
            .putLong(KEY_LAST_SEEN_AT, 0L)
            .putInt(KEY_UNREAD_COUNT, 0)
            .remove(KEY_RECENT_MESSAGES)
            .remove(KEY_PARTNER_NAME)
            .apply()
    }

    private fun defaultDeviceName(): String =
        listOfNotNull(Build.MANUFACTURER, Build.MODEL)
            .joinToString(" ")
            .ifBlank { "Android" }

    companion object {
        private const val KEY_TOKEN = "token"
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_PAIR_ID = "pair_id"
        private const val KEY_SERVER_URL = "server_url"
        private const val KEY_SHARING = "sharing_enabled"
        private const val KEY_FOCUS = "focus_allowed"
        private const val KEY_STRICT_FOCUS = "strict_focus_allowed"
        private const val KEY_FOCUS_END = "focus_end_at"
        private const val KEY_FOCUS_STRICT = "focus_strict_active"
        private const val KEY_ONBOARDING_DONE = "onboarding_done"
        private const val KEY_UPDATE_CHECK_AT = "last_update_check_at"
        private const val KEY_DEVICE_NAME = "device_name"
        private const val KEY_PARTNER_ONLINE = "partner_online"
        private const val KEY_LAST_READ_AT = "last_read_at"
        private const val KEY_LAST_SEEN_AT = "last_seen_at"
        private const val KEY_UNREAD_COUNT = "unread_count"
        private const val KEY_RECENT_MESSAGES = "recent_messages"
        private const val KEY_PARTNER_NAME = "partner_name"

        /** 配合 `adb reverse tcp:8787 tcp:8787` 做真机调试；生产环境填 https 域名。 */
        const val DEFAULT_SERVER_URL = "http://127.0.0.1:8787"
    }
}