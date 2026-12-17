package com.meusic.app

import android.annotation.SuppressLint
import android.app.Activity
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import org.json.JSONObject

class YtMusicLoginActivity : Activity() {
    private var requestId: Int = 0
    private var settled: Boolean = false
    private var capturing: Boolean = false
    private var captureGeneration: Int = 0
    private var webView: WebView? = null
    private lateinit var confirmButton: Button
    private lateinit var progressBar: ProgressBar

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestId = intent.getIntExtra(EXTRA_REQUEST_ID, 0)
        if (requestId <= 0) {
            finish()
            return
        }
        val mode = intent.getStringExtra(EXTRA_MODE) ?: MODE_SIGN_IN
        val initialCookie = YtMusicLoginBridge.consumeInitialCookie(requestId)
        val systemDark =
            (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
                Configuration.UI_MODE_NIGHT_YES
        val isDark = if (intent.hasExtra(EXTRA_DARK)) {
            intent.getBooleanExtra(EXTRA_DARK, systemDark)
        } else {
            systemDark
        }

        val bgColor = if (isDark) Color.parseColor("#111113") else Color.parseColor("#F9F9FB")
        val barColor = if (isDark) Color.parseColor("#1A1A1D") else Color.WHITE
        val textColor = if (isDark) Color.WHITE else Color.parseColor("#111113")
        val accentColor = Color.parseColor("#FA2D48")

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(barColor)
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
        }

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(barColor)
            setPadding(dp(8), dp(6), dp(12), dp(6))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(56),
            )
        }

        val closeButton = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            contentDescription = "Close"
            setColorFilter(textColor)
            background = selectableItemBackground()
            layoutParams = LinearLayout.LayoutParams(dp(44), dp(44))
            setOnClickListener { cancelAndFinish() }
        }

        val titleView = TextView(this).apply {
            text = if (mode == MODE_SWITCH_CHANNEL) {
                "Switch YouTube Channel"
            } else {
                "Sign in to YouTube Music"
            }
            setTextColor(textColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            setTypeface(Typeface.DEFAULT_BOLD)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(8), 0, dp(8), 0)
            layoutParams = LinearLayout.LayoutParams(
                0,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                1f,
            )
        }

        confirmButton = Button(this).apply {
            text = "Confirm"
            isAllCaps = false
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                setColor(accentColor)
                cornerRadius = dp(20).toFloat()
            }
            setPadding(dp(18), dp(6), dp(18), dp(6))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                dp(38),
            )
            setOnClickListener { captureFromPage() }
        }
        setConfirmEnabled(false)

        header.addView(closeButton)
        header.addView(titleView)
        header.addView(confirmButton)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            isIndeterminate = true
            visibility = View.VISIBLE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                dp(3),
            )
        }

        val pageView = WebView(this).apply {
            setBackgroundColor(bgColor)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f,
            )
            if (mode == MODE_SIGN_IN) {
                clearCache(true)
                clearHistory()
                clearFormData()
            }
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            }
            CookieManager.getInstance().let { manager ->
                manager.setAcceptCookie(true)
                manager.setAcceptThirdPartyCookies(this, true)
            }
            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView?, newProgress: Int) {
                    progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
                }
            }
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?,
                ): Boolean {
                    return !isAllowedAuthUri(request?.url)
                }

                override fun onPageStarted(
                    view: WebView?,
                    url: String?,
                    favicon: android.graphics.Bitmap?,
                ) {
                    captureGeneration++
                    capturing = false
                    progressBar.visibility = View.VISIBLE
                    updateMusicPageReady(url)
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    progressBar.visibility = View.GONE
                    updateMusicPageReady(url)
                }

                override fun doUpdateVisitedHistory(
                    view: WebView?,
                    url: String?,
                    isReload: Boolean,
                ) {
                    captureGeneration++
                    capturing = false
                    updateMusicPageReady(url)
                }
            }
        }
        webView = pageView

        root.addView(header)
        root.addView(progressBar)
        root.addView(pageView)
        applyInsets(root)
        setContentView(root)
        applySystemBarTheme(isDark, barColor, bgColor)

        if (mode == MODE_SWITCH_CHANNEL) {
            if (initialCookie != null) {
                BrowserSession.installGoogleCookies(initialCookie) {
                    if (webView === pageView && !isFinishing && !isDestroyed) {
                        pageView.loadUrl("${BrowserSession.MUSIC_ORIGIN}/")
                    }
                }
            } else {
                pageView.loadUrl("${BrowserSession.MUSIC_ORIGIN}/")
            }
        } else {
            BrowserSession.clearGoogleCookies {
                if (webView === pageView && !isFinishing && !isDestroyed) {
                    pageView.loadUrl(BrowserSession.LOGIN_URL)
                }
            }
        }
    }

    private fun applySystemBarTheme(isDark: Boolean, barColor: Int, navColor: Int) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            @Suppress("DEPRECATION")
            window.statusBarColor = barColor
            @Suppress("DEPRECATION")
            window.navigationBarColor = navColor
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            window.insetsController?.setSystemBarsAppearance(
                if (isDark) 0 else mask,
                mask,
            )
        } else {
            @Suppress("DEPRECATION")
            val flags = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or
                View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = if (isDark) {
                window.decorView.systemUiVisibility and flags.inv()
            } else {
                window.decorView.systemUiVisibility or flags
            }
        }
    }

    private fun applyInsets(root: View) {
        root.setOnApplyWindowInsetsListener { view, windowInsets ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val insets = windowInsets.getInsets(
                    WindowInsets.Type.systemBars() or
                        WindowInsets.Type.displayCutout() or
                        WindowInsets.Type.ime(),
                )
                view.setPadding(insets.left, insets.top, insets.right, insets.bottom)
                WindowInsets.CONSUMED
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                @Suppress("DEPRECATION")
                val cutout = windowInsets.displayCutout
                @Suppress("DEPRECATION")
                view.setPadding(
                    maxOf(windowInsets.systemWindowInsetLeft, cutout?.safeInsetLeft ?: 0),
                    maxOf(windowInsets.systemWindowInsetTop, cutout?.safeInsetTop ?: 0),
                    maxOf(windowInsets.systemWindowInsetRight, cutout?.safeInsetRight ?: 0),
                    maxOf(windowInsets.systemWindowInsetBottom, cutout?.safeInsetBottom ?: 0),
                )
                @Suppress("DEPRECATION")
                windowInsets.consumeSystemWindowInsets()
            } else {
                @Suppress("DEPRECATION")
                view.setPadding(
                    windowInsets.systemWindowInsetLeft,
                    windowInsets.systemWindowInsetTop,
                    windowInsets.systemWindowInsetRight,
                    windowInsets.systemWindowInsetBottom,
                )
                @Suppress("DEPRECATION")
                windowInsets.consumeSystemWindowInsets()
            }
        }
        root.requestApplyInsets()
    }

    private fun updateMusicPageReady(url: String?) {
        if (!capturing) {
            setConfirmEnabled(isMusicOrigin(url))
        }
    }

    private fun setConfirmEnabled(enabled: Boolean) {
        confirmButton.isEnabled = enabled
        confirmButton.alpha = if (enabled) 1.0f else 0.45f
    }

    private fun isAllowedAuthUri(uri: Uri?): Boolean {
        if (uri == null) return false
        if (!uri.scheme.equals("https", ignoreCase = true)) return false
        if (uri.port != -1 && uri.port != 443) return false
        val host = uri.host?.lowercase()?.trimEnd('.') ?: return false
        if (host.isEmpty()) return false
        return ALLOWED_HOST_SUFFIXES.any { suffix ->
            host == suffix || host.endsWith(".$suffix")
        }
    }

    private fun isMusicOrigin(url: String?): Boolean {
        val uri = url?.let { runCatching { Uri.parse(it) }.getOrNull() } ?: return false
        return uri.scheme.equals("https", ignoreCase = true) &&
            uri.host.equals("music.youtube.com", ignoreCase = true) &&
            (uri.port == -1 || uri.port == 443)
    }

    private fun captureFromPage() {
        if (capturing) return
        val view = webView ?: return
        if (!isMusicOrigin(view.url)) {
            setConfirmEnabled(false)
            return
        }
        val manager = runCatching { CookieManager.getInstance() }.getOrNull()
        val cookies = manager?.getCookie(BrowserSession.MUSIC_ORIGIN)
        if (cookies.isNullOrBlank() || !BrowserSession.hasApiSid(cookies)) {
            Toast.makeText(
                this,
                "Finish signing in to YouTube Music first.",
                Toast.LENGTH_SHORT,
            ).show()
            return
        }
        capturing = true
        val activeGeneration = ++captureGeneration
        setConfirmEnabled(false)
        runCatching { manager.flush() }

        view.evaluateJavascript(YTCFG_PROBE) { raw ->
            if (isFinishing || isDestroyed || activeGeneration != captureGeneration) {
                return@evaluateJavascript
            }
            if (!isMusicOrigin(view.url)) {
                capturing = false
                setConfirmEnabled(false)
                return@evaluateJavascript
            }
            val config = raw?.let { runCatching { JSONObject(it) }.getOrNull() }
            val loggedIn = config?.let { optNonBlank(it, "loggedIn") } == "true"
            val latestCookies = runCatching {
                CookieManager.getInstance().getCookie(BrowserSession.MUSIC_ORIGIN)
            }.getOrNull()?.takeIf { BrowserSession.hasApiSid(it) } ?: cookies

            if (config == null || !loggedIn || !BrowserSession.hasApiSid(latestCookies)) {
                capturing = false
                setConfirmEnabled(isMusicOrigin(view.url))
                Toast.makeText(
                    this,
                    "Finish signing in to YouTube Music first.",
                    Toast.LENGTH_SHORT,
                ).show()
                return@evaluateJavascript
            }

            val pageId = optNonBlank(config, "pageId")
            val dataSyncId = pageId ?: BrowserSession.normalizeDataSyncId(
                optNonBlank(config, "dataSyncId"),
            )
            val payload = hashMapOf<String, Any?>(
                "cookie" to latestCookies,
                "pageId" to pageId,
                "dataSyncId" to dataSyncId,
                "authUser" to (optNonBlank(config, "authUser") ?: "0"),
                "visitorData" to optNonBlank(config, "visitorData"),
                "clientVersion" to optNonBlank(config, "clientVersion"),
            )
            settled = true
            YtMusicLoginBridge.complete(requestId, payload)
            wipeTransientWebState()
            setResult(RESULT_OK)
            finish()
        }
    }

    private fun wipeTransientWebState() {
        webView?.apply {
            stopLoading()
            clearCache(true)
            clearHistory()
            clearFormData()
        }
        BrowserSession.clearGoogleCookies()
    }

    private fun optNonBlank(json: JSONObject, key: String): String? {
        if (json.isNull(key)) return null
        val value = json.optString(key, "").trim()
        return value.takeIf { it.isNotEmpty() && !it.equals("null", ignoreCase = true) }
    }

    private fun cancelAndFinish() {
        settled = true
        YtMusicLoginBridge.cancel(requestId)
        wipeTransientWebState()
        setResult(RESULT_CANCELED)
        finish()
    }

    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onBackPressed() {
        val view = webView
        if (view != null && view.canGoBack()) {
            view.goBack()
        } else {
            cancelAndFinish()
        }
    }

    override fun onDestroy() {
        if (!settled && !isChangingConfigurations) {
            YtMusicLoginBridge.cancel(requestId)
        }
        if (!isChangingConfigurations) {
            wipeTransientWebState()
        }
        webView?.let { view ->
            (view.parent as? ViewGroup)?.removeView(view)
            view.stopLoading()
            view.destroy()
        }
        webView = null
        super.onDestroy()
    }

    private fun selectableItemBackground(): android.graphics.drawable.Drawable? {
        val value = TypedValue()
        theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, value, true)
        return if (value.resourceId != 0) getDrawable(value.resourceId) else null
    }

    private fun dp(value: Int): Int =
        (value * resources.displayMetrics.density).toInt()

    companion object {
        const val EXTRA_REQUEST_ID = "meusic.extra.REQUEST_ID"
        const val EXTRA_MODE = "meusic.extra.MODE"
        const val EXTRA_DARK = "meusic.extra.DARK"
        const val MODE_SIGN_IN = "signIn"
        const val MODE_SWITCH_CHANNEL = "switchChannel"

        private val ALLOWED_HOST_SUFFIXES = listOf(
            "google.com",
            "youtube.com",
            "googleapis.com",
            "gstatic.com",
            "googleusercontent.com",
            "googlevideo.com",
            "g.co",
            "youtu.be",
        )

        private const val YTCFG_PROBE = """
(function () {
  try {
    if (!window.ytcfg || !window.ytcfg.get) return null;
    var get = function (key) {
      var value = window.ytcfg.get(key);
      return (value === undefined || value === null || value === '') ? null : String(value);
    };
    return {
      loggedIn: String(!!window.ytcfg.get('LOGGED_IN')),
      pageId: get('DELEGATED_SESSION_ID'),
      dataSyncId: get('DATASYNC_ID'),
      authUser: get('SESSION_INDEX'),
      visitorData: get('VISITOR_DATA'),
      clientVersion: get('INNERTUBE_CLIENT_VERSION')
    };
  } catch (e) {
    return null;
  }
})()
"""
    }
}
