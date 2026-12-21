package com.accompany.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.time.LocalDate

class AccompanyBridge(private val activity: Activity) {

    fun attach(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger

        MethodChannel(messenger, CONTROL_CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getStatus" -> result.success(status())
                    "getDeviceName" -> result.success(Prefs(activity).deviceName)
                    "savePairing" -> {
                        val token = call.argument<String>("token")
                        val deviceId = call.argument<String>("deviceId")
                        val pairId = call.argument<String>("pairId")
                        if (token.isNullOrBlank() || deviceId.isNullOrBlank() || pairId.isNullOrBlank()) {
                            result.error("bad_args", "token/deviceId/pairId required", null)
                        } else {
                            val prefs = Prefs(activity)
                            call.argument<String>("serverUrl")?.let { prefs.serverUrl = it }
                            prefs.savePairing(token, deviceId, pairId)
                            result.success(true)
                        }
                    }
                    "clearPairing" -> {
                        SharingService.clearChat(activity)
                        ChatVisibility.visible = false
                        SharingService.stop(activity)
                        result.success(true)
                    }
                    "setServerUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) result.error("bad_args", "url required", null)
                        else {
                            Prefs(activity).serverUrl = url
                            result.success(true)
                        }
                    }
                    "startSharing" -> {
                        SharingService.start(activity)
                        result.success(true)
                    }
                    "stopSharing" -> {
                        SharingService.stop(activity)
                        result.success(true)
                    }
                    "pauseSharing" -> {
                        sendAction(SharingService.ACTION_PAUSE)
                        result.success(true)
                    }
                    "resumeSharing" -> {
                        sendAction(SharingService.ACTION_RESUME)
                        result.success(true)
                    }
                    "openUsageAccessSettings" -> {
                        UsageAccess.openSettings(activity)
                        result.success(true)
                    }
                    "openBatterySettings" -> {
                        openBatterySettings()
                        result.success(true)
                    }
                    "openNotificationSettings" -> {
                        openNotificationSettings()
                        result.success(true)
                    }
                    "openChannelSettings" -> {
                        openChannelSettings(call.argument<String>("channelId"))
                        result.success(true)
                    }
                    "getNotificationStatus" -> result.success(NotificationHelper.channelStatus(activity))
                    "testNotification" -> {
                        NotificationHelper.createChannels(activity)
                        NotificationHelper.notifyTest(activity, NotificationHelper.chatIntent(activity))
                        result.success(true)
                    }
                    "requestNotificationPermission" -> requestNotificationPermission(result)
                    "areNotificationsEnabled" -> result.success(areNotificationsEnabled())
                    "setChatVisible" -> {
                        ChatVisibility.visible = call.argument<Boolean>("visible") ?: false
                        result.success(true)
                    }
                    "markChatRead" -> {
                        SharingService.markChatRead(
                            activity,
                            call.argument<Number>("until")?.toLong() ?: 0L,
                        )
                        result.success(true)
                    }
                    "getUnread" -> result.success(Prefs(activity).unreadCount)
                    "consumePendingTab" -> result.success(PendingNavigation.consume())
                    "isBatteryUnrestricted" -> result.success(isBatteryUnrestricted())
                    "completeOnboarding" -> {
                        Prefs(activity).onboardingDone = true
                        result.success(true)
                    }
                    "getAppVersion" -> result.success(appVersion())
                    "getDeviceAbi" -> result.success(
                        Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a",
                    )
                    "canInstallPackages" -> result.success(UpdateDownloader.canInstall(activity))
                    "openInstallSettings" -> {
                        UpdateDownloader.openInstallSettings(activity)
                        result.success(true)
                    }
                    "downloadUpdate" -> {
                        val url = call.argument<String>("url")
                        val sha256 = call.argument<String>("sha256") ?: ""
                        val fileName = call.argument<String>("fileName") ?: "update.apk"
                        if (url.isNullOrBlank()) {
                            result.error("bad_args", "url required", null)
                        } else {
                            UpdateDownloader.start(activity, url, sha256, fileName)
                            result.success(true)
                        }
                    }
                    "getLastUpdateCheckAt" -> result.success(Prefs(activity).lastUpdateCheckAt)
                    "setLastUpdateCheckAt" -> {
                        Prefs(activity).lastUpdateCheckAt =
                            call.argument<Number>("ms")?.toLong() ?: 0L
                        result.success(true)
                    }
                    "hasUsageAccess" -> result.success(UsageAccess.has(activity))
                    "isAdminActive" -> result.success(Focus.isAdminActive(activity))
                    "activateAdmin" -> {
                        if (Focus.activate(activity)) {
                            result.success(true)
                        } else {
                            result.error("activate_failed", "无法打开设备管理器设置", null)
                        }
                    }
                    "lockScreen" -> result.success(Focus.lockNow(activity))
                    "startLocalFocus" -> {
                        val strict = call.argument<Boolean>("strict") ?: false
                        val rawEnd = call.argument<Any>("endsAt")
                        val endsAt = when (rawEnd) {
                            is Long -> rawEnd
                            is Int -> rawEnd.toLong()
                            is Double -> rawEnd.toLong()
                            is String -> rawEnd.toLongOrNull() ?: 0L
                            else -> 0L
                        }
                        android.util.Log.d("AccompanyFocus", "startLocalFocus endsAt=$endsAt raw=$rawEnd strict=$strict")
                        ContextCompat.startForegroundService(
                            activity,
                            Intent(activity, SharingService::class.java)
                                .setAction(SharingService.ACTION_FOCUS_LOCAL)
                                .putExtra("strict", strict)
                                .putExtra("ends_at", endsAt),
                        )
                        result.success(true)
                    }
                    "endLocalFocus" -> {
                        SharingService.endLocalFocus(activity)
                        result.success(true)
                    }
                    "setFocusAllowed" -> {
                        val allowed = call.argument<Boolean>("allowed") ?: false
                        Prefs(activity).focusAllowed = allowed
                        result.success(true)
                    }
                    "setStrictFocusAllowed" -> {
                        val allowed = call.argument<Boolean>("allowed") ?: false
                        Prefs(activity).strictFocusAllowed = allowed
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("bridge_error", e.message, null)
            }
        }

        EventChannel(messenger, EVENTS_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                AppEvents.sink = events
            }

            override fun onCancel(arguments: Any?) {
                AppEvents.sink = null
            }
        })
    }

    private fun status(): Map<String, Any?> {
        val prefs = Prefs(activity)
        val db = LocalDb(activity)
        val day = LocalDate.now().toString()
        val stats = db.statsForDay(day)
        val apps = db.usageForDay(day).take(12).map {
            mapOf(
                "package" to it.pkg,
                "label" to it.label,
                "foreground_ms" to it.ms,
                "launches" to it.launches,
            )
        }
        return mapOf(
            "paired" to prefs.isPaired,
            "token" to prefs.token,
            "device_id" to prefs.deviceId,
            "pair_id" to prefs.pairId,
            "server_url" to prefs.serverUrl,
            "sharing_enabled" to prefs.sharingEnabled,
            "focus_allowed" to prefs.focusAllowed,
            "strict_focus_allowed" to prefs.strictFocusAllowed,
            "focus_admin_active" to Focus.isAdminActive(activity),
            "service_running" to SharingService.running,
            "has_usage_access" to UsageAccess.has(activity),
            "notifications_enabled" to areNotificationsEnabled(),
            "unread_count" to prefs.unreadCount,
            "battery_unrestricted" to isBatteryUnrestricted(),
            "onboarding_done" to prefs.onboardingDone,
            "device_name" to prefs.deviceName,
            "today" to mapOf(
                "day" to day,
                "unlock_count" to stats.unlockCount,
                "screen_on_ms" to stats.screenOnMs,
                "apps" to apps,
            ),
        )
    }

    private fun sendAction(action: String) {
        ContextCompat.startForegroundService(
            activity,
            Intent(activity, SharingService::class.java).setAction(action),
        )
    }

    private fun openBatterySettings() {
        try {
            activity.startActivity(
                Intent(
                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:${activity.packageName}"),
                ),
            )
        } catch (_: Exception) {
            try {
                activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Exception) {
                activity.startActivity(Intent(Settings.ACTION_SETTINGS))
            }
        }
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:${activity.packageName}"))
        }
        activity.startActivity(intent)
    }

    private fun openChannelSettings(channelId: String?) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !channelId.isNullOrBlank()) {
            try {
                activity.startActivity(
                    Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                        .putExtra(Settings.EXTRA_CHANNEL_ID, channelId),
                )
                return
            } catch (_: Exception) {
                // 部分 ROM 没有渠道设置页，退回应用通知设置。
            }
        }
        openNotificationSettings()
    }

    private var pendingNotificationResult: MethodChannel.Result? = null

    private fun areNotificationsEnabled(): Boolean =
        NotificationManagerCompat.from(activity).areNotificationsEnabled()

    private fun appVersion(): Map<String, Any?> {
        val info = activity.packageManager.getPackageInfo(activity.packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode.toInt()
        } else {
            @Suppress("DEPRECATION")
            info.versionCode
        }
        return mapOf("code" to code, "name" to (info.versionName ?: ""))
    }

    private fun isBatteryUnrestricted(): Boolean {
        val pm = activity.getSystemService(PowerManager::class.java)
        return pm.isIgnoringBatteryOptimizations(activity.packageName)
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        pendingNotificationResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQ_NOTIFICATION,
        )
    }

    /** 由 MainActivity 转交，返回 true 表示这次结果已消费。 */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQ_NOTIFICATION) return false
        val pending = pendingNotificationResult ?: return false
        pendingNotificationResult = null
        pending.success(
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED,
        )
        return true
    }

    companion object {
        const val CONTROL_CHANNEL = "accompany/control"
        const val EVENTS_CHANNEL = "accompany/events"
        private const val REQ_NOTIFICATION = 1001
    }
}