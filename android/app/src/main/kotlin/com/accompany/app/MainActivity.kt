package com.accompany.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** 主界面是否在前台；严格模式据此判断"用户正在用陪伴"。 */
object AppVisibility {
    @Volatile
    var foreground: Boolean = false
}

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AccompanyBridge(this).attach(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        AppVisibility.foreground = true
    }

    override fun onPause() {
        AppVisibility.foreground = false
        super.onPause()
    }
}