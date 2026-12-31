package app.clipvault.clipvault

import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pictures: PictureChannel? = null
    private var pendingShare: String? = null
    private var dartReady = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // Do not replay a consumed launch intent on recreation or from Recents.
        if (savedInstanceState == null) receiveShare(intent)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pictures = PictureChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "clipvault/native")
        channel?.setMethodCallHandler { call, result ->
            if (call.method == "takeShared") {
                // Dart installs its handler before this first call. A share is
                // either returned here or pushed via shared, never both.
                dartReady = true
                val text = pendingShare
                pendingShare = null
                result.success(text)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveShare(intent)
    }

    private fun receiveShare(source: Intent) {
        if (source.action != Intent.ACTION_SEND || source.type != "text/plain" ||
            (source.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        ) return
        val text = source.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString() ?: return
        source.removeExtra(Intent.EXTRA_TEXT)
        source.clipData = null
        if (dartReady) {
            channel?.invokeMethod("shared", text)
        } else {
            pendingShare = text
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        pictures?.dispose()
        pictures = null
        channel?.setMethodCallHandler(null)
        channel = null
        dartReady = false
        pendingShare = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
