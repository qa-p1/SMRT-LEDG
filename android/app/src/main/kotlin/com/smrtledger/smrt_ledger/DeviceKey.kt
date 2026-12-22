package com.smrtledger.smrt_ledger

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Keeps the key of a file on this device, encrypted with a key in the Android Keystore that works only
 * after a fingerprint, a face or the screen lock, each time anew. The result is stored where Android's
 * own backups do not reach.
 */
object DeviceKey {
    private const val STORE = "AndroidKeyStore"

    fun kind(activity: Activity): String? {
        // Before Android 9 there is no system window for this.
        if (Build.VERSION.SDK_INT < 28) return null
        val guard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!guard.isDeviceSecure) return null
        val finger = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        return if (Build.VERSION.SDK_INT >= 30) {
            if (finger) "your fingerprint or screen lock" else "your screen lock"
        } else {
            if (finger) "your fingerprint" else null
        }
    }

    private fun alias(id: String) = "open_$id"
    private fun file(activity: Activity, id: String) = File(activity.noBackupFilesDir, "open_$id")

    private fun newKey(id: String): SecretKey {
        val spec = KeyGenParameterSpec.Builder(alias(id), KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
        if (Build.VERSION.SDK_INT >= 30) {
            spec.setUserAuthenticationParameters(
                0,
                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
            )
        }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).run {
            init(spec.build())
            generateKey()
        }
    }

    fun save(activity: Activity, id: String, key: ByteArray, result: MethodChannel.Result) {
        try {
            delete(activity, id)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, newKey(id))
            ask(activity, "Confirm to turn this on", cipher, result) {
                val locked = it.doFinal(key)
                file(activity, id).writeBytes(byteArrayOf(it.iv.size.toByte()) + it.iv + locked)
                true
            }
        } catch (e: Exception) {
            delete(activity, id)
            result.error("KEY", "This device cannot keep the key.", e.message)
        }
    }

    fun read(activity: Activity, id: String, reason: String, result: MethodChannel.Result) {
        try {
            val stored = file(activity, id).readBytes()
            val size = stored[0].toInt()
            val key = KeyStore.getInstance(STORE).run {
                load(null)
                getKey(alias(id), null) as SecretKey
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, stored, 1, size))
            ask(activity, reason, cipher, result) { it.doFinal(stored, 1 + size, stored.size - 1 - size) }
        } catch (e: KeyPermanentlyInvalidatedException) {
            delete(activity, id)
            result.error("GONE", "The fingerprints or the screen lock of this device changed.", null)
        } catch (e: Exception) {
            result.error("GONE", "The key is not on this device any more.", e.message)
        }
    }

    fun delete(activity: Activity, id: String) {
        file(activity, id).delete()
        try {
            KeyStore.getInstance(STORE).run {
                load(null)
                deleteEntry(alias(id))
            }
        } catch (_: Exception) {
        }
    }

    private fun ask(
        activity: Activity,
        title: String,
        cipher: Cipher,
        result: MethodChannel.Result,
        then: (Cipher) -> Any,
    ) {
        if (Build.VERSION.SDK_INT < 28) return result.error("KEY", "This device cannot keep the key.", null)
        var answered = false
        fun stopped() {
            if (!answered) result.success(null)
            answered = true
        }
        val prompt = BiometricPrompt.Builder(activity).setTitle(title)
        if (Build.VERSION.SDK_INT >= 30) {
            prompt.setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
        } else {
            prompt.setNegativeButton("Use the password", activity.mainExecutor) { _, _ -> stopped() }
        }
        prompt.build().authenticate(
            BiometricPrompt.CryptoObject(cipher),
            CancellationSignal(),
            activity.mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(done: BiometricPrompt.AuthenticationResult) {
                    answered = true
                    try {
                        result.success(then(done.cryptoObject!!.cipher!!))
                    } catch (e: Exception) {
                        result.error("KEY", "The key could not be used.", e.message)
                    }
                }

                // Also when the person closed the window. A wrong finger is not the end: they can try again.
                override fun onAuthenticationError(code: Int, message: CharSequence) = stopped()
            },
        )
    }
}
