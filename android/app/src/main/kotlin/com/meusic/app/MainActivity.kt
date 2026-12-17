package com.meusic.app

import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceFragmentActivity() {
    private var windowFlagsChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        windowFlagsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.meusic.app/window_flags",
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method != "setKeepScreenOn") {
                    result.notImplemented()
                } else {
                    val enabled = call.arguments as? Boolean
                    if (enabled == null) {
                        result.error("invalid_argument", "Expected a Boolean", null)
                    } else {
                        runOnUiThread {
                            val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                            if (enabled) window.addFlags(flag) else window.clearFlags(flag)
                            result.success(null)
                        }
                    }
                }
            }
        }
        if (!flutterEngine.plugins.has(LocalAudioPlugin::class.java)) {
            flutterEngine.plugins.add(LocalAudioPlugin())
        }
        if (!flutterEngine.plugins.has(YtMusicAuthPlugin::class.java)) {
            flutterEngine.plugins.add(YtMusicAuthPlugin())
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        windowFlagsChannel?.setMethodCallHandler(null)
        windowFlagsChannel = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
