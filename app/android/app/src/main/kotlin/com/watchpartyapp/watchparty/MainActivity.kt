package com.watchpartyapp.watchparty

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Passes text shared from other apps, such as a YouTube link, to the app. */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pending = sharedText(intent)
        flutterEngine.platformViewsController.registry
            .registerViewFactory("watchparty/gecko", GeckoSiteFactory(flutterEngine.dartExecutor.binaryMessenger))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "watchparty/gecko").setMethodCallHandler { call, result ->
            if (call.method == "clear") Gecko.clear(this) { result.success(null) } else result.notImplemented()
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "watchparty/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pending)
                    pending = null
                } else if (call.method == "open") {
                    result.success(browse(call.arguments as? String))
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    /** Saves streaming sign-ins at once, so closing the app straight after signing in keeps them. */
    override fun onPause() {
        super.onPause()
        try {
            CookieManager.getInstance().flush()
        } catch (_: RuntimeException) {
            // The phone has no browser component to save.
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        sharedText(intent)?.let { channel?.invokeMethod("shared", it) }
    }

    /** Opens a web page in the person's own browser. */
    private fun browse(address: String?): Boolean {
        val page = address?.let(Uri::parse)
        if (page?.scheme != "https") return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, page))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun sharedText(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_SEND || intent.type != "text/plain") return null
        // Reopening from the recent apps list repeats the old intent.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return intent.getStringExtra(Intent.EXTRA_TEXT)?.take(4096)
    }
}
