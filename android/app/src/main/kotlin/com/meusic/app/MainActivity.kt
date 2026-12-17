package com.meusic.app

import android.content.Intent
import android.media.audiofx.AudioEffect
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceFragmentActivity() {
    private var windowFlagsChannel: MethodChannel? = null
    private var audioEffectsChannel: MethodChannel? = null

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
        audioEffectsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.meusic.app/audio_effects",
        ).apply {
            setMethodCallHandler { call, result ->
                if (call.method != "openSystemEqualizer") {
                    result.notImplemented()
                } else {
                    val args = call.arguments as? Map<*, *>
                    val sessionId = (args?.get("audioSessionId") as? Number)?.toInt()
                    val intent = Intent(AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL).apply {
                        putExtra(AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                        putExtra(AudioEffect.EXTRA_CONTENT_TYPE, AudioEffect.CONTENT_TYPE_MUSIC)
                        if (sessionId != null && sessionId > 0) {
                            putExtra(AudioEffect.EXTRA_AUDIO_SESSION, sessionId)
                        }
                    }
                    runOnUiThread {
                        val resolved = intent.resolveActivity(packageManager) != null
                        if (!resolved) {
                            result.success(false)
                        } else {
                            try {
                                @Suppress("DEPRECATION")
                                startActivityForResult(intent, SYSTEM_EQUALIZER_REQUEST_CODE)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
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
        audioEffectsChannel?.setMethodCallHandler(null)
        audioEffectsChannel = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private companion object {
        const val SYSTEM_EQUALIZER_REQUEST_CODE = 0x4551
    }
}
