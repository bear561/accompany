package com.accompany.app

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent

/**
 * 「一起专注」的锁屏能力。只使用 force-lock：
 * 锁屏后本人仍可用自己的密码/指纹正常解锁，App 不做任何远程解锁。
 */
object Focus {
    fun component(context: Context): ComponentName =
        ComponentName(context, FocusAdminReceiver::class.java)

    fun isAdminActive(context: Context): Boolean {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager
            ?: return false
        return dpm.isAdminActive(component(context))
    }

    fun activate(context: Context) {
        val intent = Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN).apply {
            putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, component(context))
            putExtra(
                DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "仅用于「一起专注」时锁屏。你随时可以在系统设置里停用，锁屏后也可用自己的密码正常解锁。",
            )
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(intent)
    }

    /** 返回是否成功锁屏。未激活设备管理器时不锁。 */
    fun lockNow(context: Context): Boolean {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager
            ?: return false
        if (!dpm.isAdminActive(component(context))) return false
        return try {
            dpm.lockNow()
            true
        } catch (_: SecurityException) {
            false
        }
    }
}