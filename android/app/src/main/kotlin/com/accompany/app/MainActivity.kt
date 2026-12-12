package com.accompany.app

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** 主界面是否在前台；严格模式据此判断"用户正在用陪伴"。 */
object AppVisibility {
    @Volatile
    var foreground: Boolean = false
}

/** 聊天页是否正在前台显示；原生据此决定是否弹系统通知。 */
object ChatVisibility {
    @Volatile
    var visible: Boolean = false
}

class MainActivity : FlutterActivity() {
    private var bridge: AccompanyBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        NotificationHelper.createChannels(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val b = AccompanyBridge(this)
        b.attach(flutterEngine)
        bridge = b
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bridge?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onResume() {
        super.onResume()
        AppVisibility.foreground = true
    }

    override fun onPause() {
        AppVisibility.foreground = false
        ChatVisibility.visible = false
        super.onPause()
    }

    companion object {
        const val EXTRA_TAB = "tab"
    }
}