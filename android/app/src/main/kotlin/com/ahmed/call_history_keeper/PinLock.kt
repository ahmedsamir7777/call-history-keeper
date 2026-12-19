package com.ahmed.call_history_keeper

import android.content.Context
import android.util.Base64
import java.security.MessageDigest
import java.security.SecureRandom

/** Optional PIN lock. Only a salted SHA-256 hash is stored, in private
 *  preferences. Nothing leaves the phone. */
object PinLock {
    private fun prefs(context: Context) =
        context.getSharedPreferences("app_lock", Context.MODE_PRIVATE)

    fun enabled(context: Context): Boolean = prefs(context).getBoolean("enabled", false)

    private fun hash(salt: ByteArray, pin: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
        digest.update(salt)
        return Base64.encodeToString(
            digest.digest(pin.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP
        )
    }

    fun set(context: Context, pin: String): Boolean {
        if (pin.length !in 4..6 || !pin.all { it.isDigit() }) return false
        val salt = ByteArray(16)
        SecureRandom().nextBytes(salt)
        prefs(context).edit()
            .putBoolean("enabled", true)
            .putString("salt", Base64.encodeToString(salt, Base64.NO_WRAP))
            .putString("hash", hash(salt, pin))
            .apply()
        return true
    }

    fun verify(context: Context, pin: String): Boolean {
        if (!enabled(context)) return true
        val saltB64 = prefs(context).getString("salt", null) ?: return false
        val expected = prefs(context).getString("hash", null) ?: return false
        val salt = try {
            Base64.decode(saltB64, Base64.NO_WRAP)
        } catch (e: Exception) {
            return false
        }
        return MessageDigest.isEqual(
            hash(salt, pin).toByteArray(Charsets.UTF_8),
            expected.toByteArray(Charsets.UTF_8)
        )
    }

    fun disable(context: Context, pin: String): Boolean {
        if (!verify(context, pin)) return false
        prefs(context).edit().clear().apply()
        return true
    }
}
