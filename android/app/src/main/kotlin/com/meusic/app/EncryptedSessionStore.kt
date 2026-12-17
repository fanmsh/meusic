package com.meusic.app

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class EncryptedSessionStore(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val lock = Any()

    fun load(): String? = synchronized(lock) {
        val encoded = prefs.getString(PREF_KEY, null)?.takeIf { it.isNotBlank() } ?: return null
        return try {
            val payload = Base64.decode(encoded, Base64.DEFAULT)
            if (payload.size <= HEADER_SIZE || payload[0] != VERSION_1) {
                prefs.edit().remove(PREF_KEY).apply()
                return null
            }
            val key = existingKey() ?: run {
                prefs.edit().remove(PREF_KEY).apply()
                return null
            }
            val iv = payload.copyOfRange(1, 1 + GCM_IV_LENGTH)
            val cipherText = payload.copyOfRange(1 + GCM_IV_LENGTH, payload.size)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
            String(cipher.doFinal(cipherText), Charsets.UTF_8)
        } catch (_: GeneralSecurityException) {
            prefs.edit().remove(PREF_KEY).apply()
            null
        } catch (_: IllegalArgumentException) {
            prefs.edit().remove(PREF_KEY).apply()
            null
        }
    }

    fun save(json: String) = synchronized(lock) {
        val key = existingKey() ?: createKey()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        if (iv == null || iv.size != GCM_IV_LENGTH) {
            throw GeneralSecurityException("Unexpected AES-GCM IV length.")
        }
        val cipherText = cipher.doFinal(json.toByteArray(Charsets.UTF_8))
        val packed = ByteArray(1 + iv.size + cipherText.size)
        packed[0] = VERSION_1
        System.arraycopy(iv, 0, packed, 1, iv.size)
        System.arraycopy(cipherText, 0, packed, 1 + iv.size, cipherText.size)
        val encoded = Base64.encodeToString(packed, Base64.NO_WRAP)
        if (!prefs.edit().putString(PREF_KEY, encoded).commit()) {
            throw IllegalStateException("Failed to persist encrypted YouTube Music session.")
        }
    }

    fun clear() = synchronized(lock) {
        if (!prefs.edit().remove(PREF_KEY).commit()) {
            throw IllegalStateException("Failed to clear encrypted YouTube Music session.")
        }
    }

    private fun existingKey(): SecretKey? {
        val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
        val entry = keyStore.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        return entry?.secretKey
    }

    private fun createKey(): SecretKey {
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val PREFS_NAME = "meusic_auth_encrypted"
        private const val PREF_KEY = "ytmusic_session_v1"
        private const val KEY_ALIAS = "meusic_ytmusic_session_key_v1"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val VERSION_1: Byte = 1
        private const val GCM_IV_LENGTH = 12
        private const val GCM_TAG_BITS = 128
        private const val HEADER_SIZE = 1 + GCM_IV_LENGTH + (GCM_TAG_BITS / 8)
    }
}
