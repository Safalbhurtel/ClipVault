package app.clipvault.clipvault

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentResolver
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

internal const val PNG = "image/png"
private const val LIMIT = 4 * 1024 * 1024
private class TooLarge : IOException()

internal class PictureChannel(activity: Activity, messenger: BinaryMessenger) {
    private val context = activity.applicationContext
    private val clipboard get() = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private val channel = MethodChannel(messenger, "clipvault/picture")
    private val main = Handler(Looper.getMainLooper())
    private val reader = Executors.newSingleThreadExecutor()
    private var reading = false
    @Volatile private var pending: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "clear" -> {
                    clear()
                    result.success(null)
                }
                "read", "write" -> when {
                    !activity.hasWindowFocus() -> result.error("unavailable", null, null)
                    call.method == "read" -> read(result)
                    else -> write(call.arguments as? ByteArray, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun write(bytes: ByteArray?, result: MethodChannel.Result) {
        // PictureIO has already checked the PNG container and canvas bounds.
        if (bytes == null || bytes.isEmpty()) return result.error("invalid", null, null)
        if (bytes.size > LIMIT) return result.error("too_large", null, null)
        try {
            val uri = PictureProvider.publish(context.packageName, bytes)
            val clip = ClipData("PNG", arrayOf(PNG), ClipData.Item(uri))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                clip.description.extras = PersistableBundle().apply {
                    // ClipDescription.EXTRA_IS_SENSITIVE, including pre-33 devices.
                    putBoolean("android.content.extra.IS_SENSITIVE", true)
                }
            }
            clipboard.setPrimaryClip(clip)
        } catch (_: Exception) {
            PictureProvider.clear()
            return result.error("unavailable", null, null)
        }
        result.success(null)
    }

    private fun read(result: MethodChannel.Result) {
        // Do not queue gestures behind a slow or blocked external provider.
        if (reading) return result.error("busy", null, null)
        reading = true
        pending = result
        reader.execute {
            try {
                finish(readClipboard(), null)
            } catch (_: TooLarge) {
                finish(null, "too_large")
            } catch (_: Exception) {
                finish(null, "unavailable")
            }
        }
    }

    private fun readClipboard(): ByteArray? {
        if (pending == null) return null
        val clip = clipboard.primaryClip ?: return null
        if (!clip.description.hasMimeType(PNG)) return null
        val resolver = context.contentResolver
        for (i in 0 until clip.itemCount) {
            if (pending == null) return null
            val uri = clip.getItemAt(i).uri ?: continue
            if (uri.scheme != ContentResolver.SCHEME_CONTENT || resolver.getType(uri) != PNG) continue
            if (pending == null) return null
            val stream = resolver.openInputStream(uri) ?: throw IOException()
            stream.use {
                // Never trust provider lengths or read an unbounded stream.
                val bytes = ByteArray(LIMIT)
                var size = 0
                while (pending != null && size < LIMIT) {
                    val n = it.read(bytes, size, minOf(32768, LIMIT - size))
                    if (n < 0) return bytes.copyOf(size)
                    if (n == 0) throw IOException()
                    size += n
                }
                if (pending == null) return null
                if (it.read() != -1) throw TooLarge()
                return bytes
            }
        }
        return null
    }

    private fun finish(bytes: ByteArray?, error: String?) {
        main.post {
            reading = false
            val result = pending ?: return@post
            pending = null
            if (error == null) result.success(bytes) else result.error(error, null, null)
        }
    }

    private fun clear() {
        PictureProvider.clear()
        val result = pending
        pending = null
        result?.error("cancelled", null, null)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        clear()
        reader.shutdownNow()
    }
}
