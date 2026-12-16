package app.echo.platform

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal class EchoLinkCredentials(context: Context, messenger: BinaryMessenger, scope: CoroutineScope) {
    private val preferences = context.getSharedPreferences("echo-link-sealed", Context.MODE_PRIVATE)
    private val channel = MethodChannel(messenger, "app.echo.platform/link")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("load", "save", "remove")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            scope.launch {
                try {
                    val value = withContext(Dispatchers.IO) {
                        val origin = if (call.method == "save") call.argument<String>("origin") else call.arguments as? String
                        require(origin != null && origin.length in 1..512)
                        synchronized(lock) {
                            val slot = Base64.encodeToString(
                                MessageDigest.getInstance("SHA-256").digest(origin.toByteArray()),
                                Base64.NO_WRAP,
                            )
                            when (call.method) {
                                "load" -> load(slot)
                                "save" -> {
                                    val payload = requireNotNull(call.argument<String>("payload"))
                                    require(payload.length in 1..4096)
                                    save(slot, payload)
                                    null
                                }
                                else -> {
                                    check(preferences.edit().remove(slot).commit())
                                    null
                                }
                            }
                        }
                    }
                    result.success(value)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (_: Exception) {
                    result.error("linkCredentials", "Echo Link credentials are unavailable", null)
                }
            }
        }
    }

    private fun load(slot: String): String? {
        val encoded = preferences.getString(slot, null) ?: return null
        val bytes = Base64.decode(encoded, Base64.NO_WRAP)
        require(bytes.size > IV_SIZE)
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key(create = false), GCMParameterSpec(128, bytes, 0, IV_SIZE))
        cipher.updateAAD(slot.toByteArray())
        return cipher.doFinal(bytes, IV_SIZE, bytes.size - IV_SIZE).toString(Charsets.UTF_8)
    }

    private fun save(slot: String, value: String) {
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, key(create = true))
        check(cipher.iv.size == IV_SIZE)
        cipher.updateAAD(slot.toByteArray())
        val sealed = cipher.iv + cipher.doFinal(value.toByteArray())
        check(preferences.edit().putString(slot, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit())
    }

    private fun key(create: Boolean): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = store.getKey(ALIAS, null) as? SecretKey
        if (existing != null) return existing
        check(create)
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    fun close() = channel.setMethodCallHandler(null)

    private companion object {
        const val ALIAS = "app.echo.platform.link.v1"
        const val CIPHER = "AES/GCM/NoPadding"
        const val IV_SIZE = 12
        val lock = Any()
    }
}
