package app.clipvault.clipvault

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.OpenableColumns
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import java.io.FileNotFoundException
import java.io.IOException
import java.util.UUID
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

// Same process as the Flutter engine. Android checks the clipboard's URI grant
// before allowing another UID to query or open this non-exported provider.
class PictureProvider : ContentProvider() {
    companion object {
        private const val LIFETIME_MS = 5 * 60 * 1000L
        private class Picture(val uri: Uri, val bytes: ByteArray, val expires: Long)
        @Volatile private var current: Picture? = null
        private val main = Handler(Looper.getMainLooper())
        private val expire = Runnable { clear() }
        private val writers = ThreadPoolExecutor(
            0, 4, 10L, TimeUnit.SECONDS, SynchronousQueue<Runnable>()
        )

        // State changes run on the main thread. Neither the timer nor the pipe
        // jobs capture a Picture, so clearing releases the provider's reference.
        internal fun publish(packageName: String, bytes: ByteArray): Uri {
            val uri = Uri.Builder().scheme("content").authority("$packageName.pictures")
                .appendPath("png").appendPath("${UUID.randomUUID()}.png").build()
            clear()
            current = Picture(uri, bytes, SystemClock.elapsedRealtime() + LIFETIME_MS)
            main.postDelayed(expire, LIFETIME_MS)
            return uri
        }

        internal fun clear() {
            main.removeCallbacks(expire)
            current = null
        }

        private fun lookup(uri: Uri): ByteArray? = current?.takeIf {
            it.uri == uri && SystemClock.elapsedRealtime() < it.expires
        }?.bytes
    }

    override fun onCreate() = true

    override fun getType(uri: Uri): String? = if (lookup(uri) != null) PNG else null

    override fun query(
        uri: Uri, projection: Array<out String>?, selection: String?,
        selectionArgs: Array<out String>?, sortOrder: String?
    ): Cursor? {
        val size = lookup(uri)?.size ?: return null
        val supported = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val columns = projection?.filter { it in supported }?.toTypedArray() ?: supported
        return MatrixCursor(columns, 1).apply {
            val row = newRow()
            for (column in columns) row.add(if (column == OpenableColumns.SIZE) size else "image.png")
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw FileNotFoundException()
        val size = lookup(uri)?.size ?: throw FileNotFoundException()
        val (read, write) = ParcelFileDescriptor.createReliablePipe()
        try {
            writers.execute { stream(uri, size, write) }
        } catch (_: RuntimeException) {
            read.close()
            write.close()
            throw FileNotFoundException()
        }
        return read
    }

    private fun stream(uri: Uri, size: Int, pipe: ParcelFileDescriptor) {
        try {
            val poll = arrayOf(StructPollfd().apply {
                fd = pipe.fileDescriptor
                events = OsConstants.POLLOUT.toShort()
            })
            var offset = 0
            while (offset < size) {
                // Bound stalls, and check the URI again after each wait. Only
                // one writer per pipe; write at most one PIPE_BUF at a time.
                if (Os.poll(poll, 10_000) <= 0 ||
                    (poll[0].revents.toInt() and OsConstants.POLLOUT) == 0
                ) throw IOException()
                val bytes = lookup(uri) ?: throw IOException()
                val n = Os.write(pipe.fileDescriptor, bytes, offset, minOf(4096, size - offset))
                if (n <= 0) throw IOException()
                offset += n
            }
            pipe.close()
        } catch (_: Exception) {
            // Reliable pipe readers can distinguish interruption from clean EOF.
            try { pipe.closeWithError("Image unavailable") } catch (_: IOException) { }
        }
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri = throw UnsupportedOperationException()
    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int =
        throw UnsupportedOperationException()
}
