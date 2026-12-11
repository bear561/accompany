package com.accompany.app

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent

/**
 * 仅用于「一起专注」的 force-lock 策略。
 * 需要用户在系统设置里手动激活；只锁屏，不获取任何其它设备管理权限。
 */
class FocusAdminReceiver : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) = Unit
    override fun onDisabled(context: Context, intent: Intent) = Unit
}