package com.accompany.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

/**
 * 下载 Release APK 并调起系统安装器。
 * 进度和结果通过 AppEvents 发给 Flutter：update_progress / update_ready / update_failed。
 */
object UpdateDownloader {

    private val client = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .build()

    @Volatile
    private var downloading = false

    fun canInstall(context: Context): Boolean =
        context.packageManager.canRequestPackageInstalls()

    fun openInstallSettings(context: Context) {
        try {
            context.startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${context.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: Exception) {
            context.startActivity(
                Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    fun start(context: Context, url: String, sha256: String, fileName: String) {
        if (downloading) return
        downloading = true
        val app = context.applicationContext
        Thread {
            try {
                download(app, url, sha256, fileName)
            } catch (_: Exception) {
                AppEvents.emit("update_failed", mapOf("reason" to "network"))
            } finally {
                downloading = false
            }
        }.start()
    }

    private fun download(context: Context, url: String, sha256: String, fileName: String) {
        val request = Request.Builder().url(url).build()
        client.newCall(request).execute().use { response ->
            if (!response.isSuccessful) {
                AppEvents.emit(
                    "update_failed",
                    mapOf("reason" to "http", "code" to response.code),
                )
                return
            }
            val body = response.body
            if (body == null) {
                AppEvents.emit("update_failed", mapOf("reason" to "io"))
                return
            }

            val total = body.contentLength()
            val dir = File(context.cacheDir, "updates").apply { mkdirs() }
            val target = File(dir, fileName)
            val digest = MessageDigest.getInstance("SHA-256")
            var received = 0L
            var lastEmit = 0L

            body.byteStream().use { input ->
                target.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        digest.update(buffer, 0, read)
                        received += read
                        val now = System.currentTimeMillis()
                        if (now - lastEmit >= 200) {
                            lastEmit = now
                            emitProgress(received, total)
                        }
                    }
                }
            }
            emitProgress(received, total)

            val actual = digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xFF) }
            if (sha256.isNotBlank() && !actual.equals(sha256, ignoreCase = true)) {
                target.delete()
                AppEvents.emit("update_failed", mapOf("reason" to "checksum"))
                return
            }

            if (!canInstall(context)) {
                // 文件留着，用户授权后可以重新点更新。
                AppEvents.emit("update_failed", mapOf("reason" to "install_permission"))
                return
            }

            install(context, target, received)
        }
    }

    private fun emitProgress(received: Long, total: Long) {
        AppEvents.emit(
            "update_progress",
            mapOf("received" to received, "total" to total),
        )
    }

    private fun install(context: Context, file: File, size: Long) {
        try {
            val uri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.updates",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            AppEvents.emit("update_ready", mapOf("file" to file.name, "size" to size))
        } catch (e: Exception) {
            Log.e("AccompanyUpdate", "install failed", e)
            AppEvents.emit("update_failed", mapOf("reason" to "install_error"))
        }
    }
}