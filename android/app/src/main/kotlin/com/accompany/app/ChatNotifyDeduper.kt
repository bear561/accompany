package com.accompany.app

/**
 * 聊天通知去重：同一个未读数 + 最新消息 ID 只响一次。
 * 调用方在 SharingService 的 chatStateLock 内使用。
 */
class ChatNotifyDeduper {
    private var signature: String? = null

    fun shouldNotify(count: Int, latestId: String?): Boolean {
        val next = signatureOf(count, latestId)
        if (next == signature) return false
        signature = next
        return true
    }

    fun remember(count: Int, latestId: String?) {
        signature = signatureOf(count, latestId)
    }

    fun reset() {
        signature = null
    }

    private fun signatureOf(count: Int, latestId: String?): String =
        "$count:${latestId ?: ""}"
}