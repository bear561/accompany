package com.accompany.app

import android.os.Handler
import android.os.Looper
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import kotlin.random.Random

/**
 * 常驻 WebSocket + REST 批量上传。
 * 断线退避 1s → 60s；解绑（4001）后不再重连。
 */
class SyncClient(private val prefs: Prefs, private val listener: Listener) {

    interface Listener {
        fun onConnected()
        fun onDisconnected()
        fun onMessage(type: String, payload: JSONObject?)
    }

    private val http = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .pingInterval(25, TimeUnit.SECONDS)
        .build()

    private val main = Handler(Looper.getMainLooper())
    @Volatile private var socket: WebSocket? = null
    private var backoffMs = 1_000L
    private var stopped = false
    @Volatile private var connected = false
    private var reconnectScheduled = false
    private var lastPresenceJson: String? = null
    private var lastPresenceAt = 0L

    fun isConnected(): Boolean = connected

    fun connect() {
        val token = prefs.token ?: return
        stopped = false
        // 已经有一条连接（或正在连接）时不再创建第二条，避免 cancel 风暴。
        if (socket != null) return

        val base = prefs.serverUrl.trimEnd('/')
        val wsBase = when {
            base.startsWith("https://") -> "wss://" + base.removePrefix("https://")
            base.startsWith("http://") -> "ws://" + base.removePrefix("http://")
            else -> base
        }
        val url = "$wsBase/ws?token=${URLEncoder.encode(token, "UTF-8")}"

        val ws = http.newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (socket !== webSocket) return
                backoffMs = 1_000L
                connected = true
                listener.onConnected()
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (socket !== webSocket) return
                parseMessage(text)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (socket !== webSocket) return
                socket = null
                connected = false
                listener.onDisconnected()
                scheduleReconnect(code)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (socket !== webSocket) return
                socket = null
                connected = false
                listener.onDisconnected()
                scheduleReconnect(0)
            }
        })
        socket = ws
    }

    fun disconnect() {
        stopped = true
        connected = false
        val current = socket
        socket = null
        current?.close(1000, "bye")
    }

    private fun scheduleReconnect(code: Int) {
        if (stopped || code == 4001 || reconnectScheduled) return
        reconnectScheduled = true
        val delay = backoffMs + Random.nextLong(0, 500)
        backoffMs = (backoffMs * 2).coerceAtMost(60_000)
        main.postDelayed({
            reconnectScheduled = false
            if (!stopped) connect()
        }, delay)
    }

    /** 状态没变化时最多 30 秒发一次，避免息屏后仍然高频发包。 */
    fun sendPresence(presence: JSONObject) {
        val ws = socket ?: return
        val text = presence.toString()
        val now = System.currentTimeMillis()
        if (text == lastPresenceJson && now - lastPresenceAt < 30_000) return

        val msg = JSONObject().apply {
            put("v", 1)
            put("type", "presence")
            put("ts", now)
            put("payload", presence)
        }
        if (ws.send(msg.toString())) {
            lastPresenceJson = text
            lastPresenceAt = now
        }
    }

    fun sync(payload: JSONObject, callback: (Boolean) -> Unit = {}) {
        val token = prefs.token
        if (token.isNullOrBlank()) {
            callback(false)
            return
        }
        val request = Request.Builder()
            .url(prefs.serverUrl + "/v1/sync")
            .header("Authorization", "Bearer $token")
            .post(payload.toString().toRequestBody(JSON))
            .build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                main.post { callback(false) }
            }

            override fun onResponse(call: Call, response: Response) {
                val ok = response.isSuccessful
                response.close()
                main.post { callback(ok) }
            }
        })
    }

    fun fetchMessages(after: Long, limit: Int = 100, callback: (List<JSONObject>) -> Unit) {
        val token = prefs.token
        if (token.isNullOrBlank()) {
            callback(emptyList())
            return
        }
        val request = Request.Builder()
            .url("${prefs.serverUrl.trimEnd('/')}/v1/messages?after=$after&limit=$limit")
            .header("Authorization", "Bearer $token")
            .get()
            .build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                main.post { callback(emptyList()) }
            }

            override fun onResponse(call: Call, response: Response) {
                val messages = try {
                    response.body?.string()?.let { body ->
                        val array = JSONObject(body).optJSONArray("messages")
                        buildList {
                            if (array != null) {
                                for (i in 0 until array.length()) {
                                    array.optJSONObject(i)?.let { add(it) }
                                }
                            }
                        }
                    } ?: emptyList()
                } catch (_: Exception) {
                    emptyList()
                } finally {
                    response.close()
                }
                main.post { callback(messages) }
            }
        })
    }

    fun setSharing(enabled: Boolean, callback: (Boolean) -> Unit = {}) {
        val token = prefs.token
        if (token.isNullOrBlank()) {
            callback(false)
            return
        }
        val body = JSONObject().put("enabled", enabled).toString().toRequestBody(JSON)
        val request = Request.Builder()
            .url(prefs.serverUrl + "/v1/sharing")
            .header("Authorization", "Bearer $token")
            .post(body)
            .build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                main.post { callback(false) }
            }

            override fun onResponse(call: Call, response: Response) {
                val ok = response.isSuccessful
                response.close()
                main.post { callback(ok) }
            }
        })
    }

    fun unpair(callback: (Boolean) -> Unit = {}) {
        val token = prefs.token
        if (token.isNullOrBlank()) {
            callback(false)
            return
        }
        val request = Request.Builder()
            .url(prefs.serverUrl + "/v1/pair")
            .header("Authorization", "Bearer $token")
            .delete()
            .build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                main.post { callback(false) }
            }

            override fun onResponse(call: Call, response: Response) {
                val ok = response.isSuccessful
                response.close()
                main.post { callback(ok) }
            }
        })
    }

    fun focusEnd(callback: (Boolean) -> Unit = {}) {
        val token = prefs.token
        if (token.isNullOrBlank()) {
            callback(false)
            return
        }
        val request = Request.Builder()
            .url(prefs.serverUrl + "/v1/focus/end")
            .header("Authorization", "Bearer $token")
            .post("{}".toRequestBody(JSON))
            .build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                main.post { callback(false) }
            }

            override fun onResponse(call: Call, response: Response) {
                val ok = response.isSuccessful
                response.close()
                main.post { callback(ok) }
            }
        })
    }

    private fun parseMessage(text: String) {
        try {
            val obj = JSONObject(text)
            val type = obj.optString("type")
            if (type.isBlank()) return
            listener.onMessage(type, obj.optJSONObject("payload"))
        } catch (_: Exception) {
            // 忽略无法解析的消息
        }
    }

    companion object {
        private val JSON = "application/json; charset=utf-8".toMediaType()
    }
}