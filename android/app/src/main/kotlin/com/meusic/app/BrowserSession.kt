package com.meusic.app

import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.WebStorage
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

object BrowserSession {
    const val MUSIC_ORIGIN = "https://music.youtube.com"
    const val LOGIN_URL =
        "https://accounts.google.com/ServiceLogin" +
            "?ltmpl=music&service=youtube&prompt=select_account" +
            "&continue=https%3A%2F%2Fmusic.youtube.com%2F"

    private val SAPISID_NAMES = setOf(
        "SAPISID",
        "__Secure-3PAPISID",
        "__Secure-1PAPISID",
    )

    private val YOUTUBE_ORIGINS = listOf(
        "https://music.youtube.com",
        "https://www.youtube.com",
        "https://youtube.com",
    )

    fun hasApiSid(cookieHeader: String): Boolean {
        for (rawEntry in cookieHeader.split(';')) {
            val eqIndex = rawEntry.indexOf('=')
            if (eqIndex <= 0) continue
            val name = rawEntry.substring(0, eqIndex).trim()
            val value = rawEntry.substring(eqIndex + 1).trim()
            if (name in SAPISID_NAMES && value.isNotEmpty()) {
                return true
            }
        }
        return false
    }

    fun normalizeDataSyncId(raw: String?): String? {
        val value = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        if (!value.contains("||")) return value
        return value.substringAfter("||").trim().takeIf { it.isNotEmpty() }
            ?: value.substringBefore("||").trim().takeIf { it.isNotEmpty() }
    }

    fun clearGoogleCookies(onComplete: (() -> Unit)? = null) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            Handler(Looper.getMainLooper()).post { clearGoogleCookies(onComplete) }
            return
        }
        val manager = runCatching { CookieManager.getInstance() }.getOrNull()
        if (manager == null) {
            onComplete?.invoke()
            return
        }
        runCatching {
            manager.removeAllCookies {
                manager.removeSessionCookies {
                    runCatching {
                        WebStorage.getInstance().deleteAllData()
                        manager.flush()
                    }
                    onComplete?.invoke()
                }
            }
        }.onFailure {
            onComplete?.invoke()
        }
    }

    fun clearGoogleCookiesBlocking(timeoutMs: Long = 2000L) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            clearGoogleCookies()
            return
        }
        val latch = CountDownLatch(1)
        clearGoogleCookies { latch.countDown() }
        runCatching { latch.await(timeoutMs, TimeUnit.MILLISECONDS) }
    }

    fun installGoogleCookies(cookieHeader: String, onComplete: () -> Unit) {
        clearGoogleCookies {
            val manager = runCatching { CookieManager.getInstance() }.getOrNull()
            if (manager != null) {
                val entries = cookieHeader.split(';').mapNotNull { rawEntry ->
                    val eqIndex = rawEntry.indexOf('=')
                    if (eqIndex <= 0) return@mapNotNull null
                    val name = rawEntry.substring(0, eqIndex).trim()
                    val value = rawEntry.substring(eqIndex + 1).trim()
                    if (name.isEmpty() || value.isEmpty() ||
                        containsCookieControlChar(name) ||
                        value.contains('\r') || value.contains('\n') || value.contains('\u0000')
                    ) {
                        null
                    } else {
                        "$name=$value; Path=/; Secure"
                    }
                }
                YOUTUBE_ORIGINS.forEach { origin ->
                    entries.forEach { cookie -> manager.setCookie(origin, cookie) }
                }
                runCatching { manager.flush() }
            }
            onComplete()
        }
    }

    private fun containsCookieControlChar(value: String): Boolean =
        value.any { it == '\r' || it == '\n' || it == '\u0000' || it == ';' }
}
