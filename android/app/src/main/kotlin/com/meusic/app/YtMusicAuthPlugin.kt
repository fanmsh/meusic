package com.meusic.app

import android.app.Activity
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

object YtMusicLoginBridge {
    private val nextRequestId = AtomicInteger(1)
    private val lock = Any()
    private val activeRequests = HashSet<Int>()
    private val pendingInitialCookies = HashMap<Int, String?>()
    private val completedSessions = HashMap<Int, Map<String, Any?>?>()

    fun registerRequest(initialCookie: String?): Int = synchronized(lock) {
        val id = nextRequestId.getAndIncrement()
        activeRequests.add(id)
        pendingInitialCookies[id] = initialCookie
        id
    }

    fun consumeInitialCookie(requestId: Int): String? = synchronized(lock) {
        if (!activeRequests.contains(requestId)) return@synchronized null
        pendingInitialCookies.remove(requestId)
    }

    fun complete(requestId: Int, payload: Map<String, Any?>): Boolean = synchronized(lock) {
        if (!activeRequests.contains(requestId)) {
            return@synchronized false
        }
        pendingInitialCookies.remove(requestId)
        completedSessions[requestId] = payload
        true
    }

    fun cancel(requestId: Int) = synchronized(lock) {
        activeRequests.remove(requestId)
        pendingInitialCookies.remove(requestId)
        completedSessions.remove(requestId)
    }

    fun takeResult(requestId: Int): Map<String, Any?>? = synchronized(lock) {
        activeRequests.remove(requestId)
        pendingInitialCookies.remove(requestId)
        completedSessions.remove(requestId)
    }
}

class YtMusicAuthPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener {

    private var channel: MethodChannel? = null
    private var store: EncryptedSessionStore? = null
    private var executor: ExecutorService? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var activityBinding: ActivityPluginBinding? = null
    private var activity: Activity? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingRequestId: Int = 0

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        store = EncryptedSessionStore(binding.applicationContext)
        executor = Executors.newSingleThreadExecutor()
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        resolvePendingCanceled("engine_detached", "Flutter engine detached before login finished.")
        channel?.setMethodCallHandler(null)
        channel = null
        executor?.shutdown()
        executor = null
        store = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity(forConfigChanges = true)
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        attachActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachActivity(forConfigChanges = false)
    }

    private fun attachActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        activity = binding.activity
        binding.addActivityResultListener(this)
    }

    private fun detachActivity(forConfigChanges: Boolean) {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
        if (!forConfigChanges) {
            resolvePendingCanceled("activity_detached", "Activity closed before login finished.")
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val currentStore = store
        if (currentStore == null) {
            result.error("not_attached", "YouTube Music auth plugin is not attached.", null)
            return
        }
        when (call.method) {
            "loadSession" -> runStoreTask(result) {
                currentStore.load()
            }
            "saveSession" -> {
                val json = call.argument<String>("json")
                if (json.isNullOrBlank()) {
                    result.error("invalid_arguments", "Session JSON is required.", null)
                    return
                }
                runStoreTask(result) {
                    currentStore.save(json)
                    null
                }
            }
            "clearSession" -> runStoreTask(result) {
                var storeError: Exception? = null
                try {
                    currentStore.clear()
                } catch (e: Exception) {
                    storeError = e
                } finally {
                    BrowserSession.clearGoogleCookiesBlocking()
                }
                if (storeError != null) throw storeError
                null
            }
            "openLogin" -> handleOpenLogin(call, result)
            else -> result.notImplemented()
        }
    }

    private fun runStoreTask(result: MethodChannel.Result, work: () -> Any?) {
        val pool = executor
        if (pool == null || pool.isShutdown) {
            result.error("not_attached", "Background worker unavailable.", null)
            return
        }
        pool.execute {
            try {
                val value = work()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("session_store_error", e.message ?: "Session storage error.", null)
                }
            }
        }
    }

    private fun handleOpenLogin(call: MethodCall, result: MethodChannel.Result) {
        if (pendingResult != null) {
            result.error("already_in_progress", "A YouTube Music sign-in screen is already open.", null)
            return
        }
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("no_activity", "No foreground Android activity is available.", null)
            return
        }
        val rawMode = call.argument<String>("mode")
        val mode = if (rawMode == YtMusicLoginActivity.MODE_SWITCH_CHANNEL) {
            YtMusicLoginActivity.MODE_SWITCH_CHANNEL
        } else {
            YtMusicLoginActivity.MODE_SIGN_IN
        }
        val initialCookie = call.argument<String>("initialCookie")?.takeIf { it.isNotBlank() }
        val isDark = call.argument<Boolean>("isDark") ?: false
        val requestId = YtMusicLoginBridge.registerRequest(initialCookie)
        pendingResult = result
        pendingRequestId = requestId

        val intent = Intent(currentActivity, YtMusicLoginActivity::class.java).apply {
            putExtra(YtMusicLoginActivity.EXTRA_REQUEST_ID, requestId)
            putExtra(YtMusicLoginActivity.EXTRA_MODE, mode)
            putExtra(YtMusicLoginActivity.EXTRA_DARK, isDark)
        }
        try {
            currentActivity.startActivityForResult(intent, REQUEST_CODE_LOGIN)
        } catch (e: Exception) {
            pendingResult = null
            pendingRequestId = 0
            YtMusicLoginBridge.cancel(requestId)
            result.error("launch_failed", e.message ?: "Could not open YouTube Music sign-in.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE_LOGIN) return false
        val callback = pendingResult ?: return true
        val requestId = pendingRequestId
        pendingResult = null
        pendingRequestId = 0

        val session = YtMusicLoginBridge.takeResult(requestId)
        if (resultCode == Activity.RESULT_OK && session != null) {
            callback.success(session)
        } else {
            callback.success(null)
        }
        return true
    }

    private fun resolvePendingCanceled(code: String, message: String) {
        val callback = pendingResult ?: return
        val requestId = pendingRequestId
        pendingResult = null
        pendingRequestId = 0
        if (requestId != 0) {
            YtMusicLoginBridge.cancel(requestId)
        }
        callback.error(code, message, null)
    }

    companion object {
        private const val CHANNEL_NAME = "com.meusic.app/ytmusic_auth"
        private const val REQUEST_CODE_LOGIN = 48201
    }
}
