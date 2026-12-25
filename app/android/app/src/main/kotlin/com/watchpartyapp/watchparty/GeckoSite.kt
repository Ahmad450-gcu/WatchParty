package com.watchpartyapp.watchparty

import android.content.Context
import android.content.pm.ApplicationInfo
import android.view.View
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.json.JSONArray
import org.json.JSONObject
import org.mozilla.geckoview.AllowOrDeny
import org.mozilla.geckoview.ContentBlocking
import org.mozilla.geckoview.ExperimentalGeckoViewApi
import org.mozilla.geckoview.GeckoPreferenceController
import org.mozilla.geckoview.GeckoResult
import org.mozilla.geckoview.GeckoRuntime
import org.mozilla.geckoview.GeckoRuntimeSettings
import org.mozilla.geckoview.GeckoSession
import org.mozilla.geckoview.GeckoSession.PermissionDelegate
import org.mozilla.geckoview.GeckoSession.PermissionDelegate.ContentPermission
import org.mozilla.geckoview.GeckoSessionSettings
import org.mozilla.geckoview.GeckoView
import org.mozilla.geckoview.StorageController
import org.mozilla.geckoview.WebExtension

/**
 * Firefox's engine, for the streaming services. Android's own web view cannot
 * show a site's desktop version consistently, and services refuse to play there.
 */
@OptIn(ExperimentalGeckoViewApi::class)
object Gecko {
    private var runtime: GeckoRuntime? = null

    fun runtime(context: Context): GeckoRuntime = runtime ?: run {
        val app = context.applicationContext
        val testing = app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        GeckoRuntime.create(
            app,
            GeckoRuntimeSettings.Builder()
                .consoleOutput(testing)
                // Services check the device, so they are told its true details.
                // Only the services' own sites are ever opened here.
                .contentBlocking(
                    ContentBlocking.Settings.Builder()
                        .antiTracking(ContentBlocking.AntiTracking.NONE)
                        .build(),
                )
                .build(),
        ).also {
            runtime = it
            // The engine's call code is left out of the app (see build.gradle.kts).
            for (off in listOf(
                "media.peerconnection.enabled",
                "privacy.fingerprintingProtection",
                "privacy.baselineFingerprintingProtection",
            )) {
                GeckoPreferenceController.setGeckoPref(
                    off,
                    false,
                    GeckoPreferenceController.PREF_BRANCH_USER,
                )
            }
        }
    }

    fun connector(context: Context): GeckoResult<WebExtension> =
        runtime(context).webExtensionController
            .ensureBuiltIn("resource://android/assets/party/", "party@watchpartyapp.com")

    /** Signs out of every service. */
    fun clear(context: Context, done: () -> Unit) {
        runtime(context).storageController.clearData(StorageController.ClearFlags.ALL)
            .accept({ done() }, { done() })
    }
}

class GeckoSiteFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        GeckoSite(context, messenger, viewId, args as Map<*, *>)
}

class GeckoSite(context: Context, messenger: BinaryMessenger, id: Int, args: Map<*, *>) :
    PlatformView,
    MethodChannel.MethodCallHandler,
    GeckoSession.NavigationDelegate,
    GeckoSession.ContentDelegate,
    PermissionDelegate,
    WebExtension.MessageDelegate,
    WebExtension.PortDelegate {
    private val watching = args["watching"] == true
    private val channel = MethodChannel(messenger, "watchparty/gecko_$id")
    private val view = GeckoView(context)
    private val session = GeckoSession(
        GeckoSessionSettings.Builder()
            .userAgentMode(GeckoSessionSettings.USER_AGENT_MODE_DESKTOP)
            .viewportMode(GeckoSessionSettings.VIEWPORT_MODE_DESKTOP)
            .build(),
    )
    private var port: WebExtension.Port? = null
    private var address: String? = null
    private var gone = false

    init {
        channel.setMethodCallHandler(this)
        session.navigationDelegate = this
        session.contentDelegate = this
        session.permissionDelegate = this
        val runtime = Gecko.runtime(context)
        session.open(runtime)
        view.setSession(session)
        address = args["url"] as String
        // The connector has to be there before the page, or it misses the page.
        Gecko.connector(context).accept({ connector ->
            if (gone) return@accept
            session.webExtensionController.setMessageDelegate(connector!!, this, "party")
            session.loadUri(address!!)
        }, { if (!gone) session.loadUri(address!!) })
    }

    override fun getView(): View = view

    override fun dispose() {
        gone = true
        channel.setMethodCallHandler(null)
        port = null
        view.releaseSession()
        session.close()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "load" -> session.loadUri(call.arguments as String)
            "name" -> port?.postMessage(JSONObject().put("name", true))
            "call" -> {
                val (function, values) = call.arguments as List<*>
                port?.postMessage(
                    JSONObject().put("call", function).put("with", JSONArray(values as List<*>)),
                )
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    // ---- What the page's connector says ----

    override fun onConnect(port: WebExtension.Port) {
        this.port = port
        port.setDelegate(this)
        if (watching) port.postMessage(JSONObject().put("start", true))
    }

    override fun onPortMessage(message: Any, port: WebExtension.Port) {
        if (!gone && port === this.port && message is String) channel.invokeMethod("event", message)
    }

    override fun onDisconnect(port: WebExtension.Port) {
        if (port === this.port) this.port = null
    }

    // ---- Where the page may go ----

    override fun onLocationChange(
        session: GeckoSession,
        url: String?,
        perms: MutableList<ContentPermission>,
        hasUserGesture: Boolean,
    ) {
        if (!gone && url != null) channel.invokeMethod("address", url)
    }

    /** Only secure pages, never links into other apps. */
    override fun onLoadRequest(
        session: GeckoSession,
        request: GeckoSession.NavigationDelegate.LoadRequest,
    ): GeckoResult<AllowOrDeny> {
        val safe = request.uri.startsWith("https://") || request.uri == "about:blank"
        if (safe && request.target == GeckoSession.NavigationDelegate.TARGET_WINDOW_NEW) {
            session.loadUri(request.uri)
            return GeckoResult.deny()
        }
        return if (safe) GeckoResult.allow() else GeckoResult.deny()
    }

    override fun onTitleChange(session: GeckoSession, title: String?) {
        if (!gone) channel.invokeMethod("title", title)
    }

    // The phone may stop the page to free memory.
    override fun onCrash(session: GeckoSession) = reopen()
    override fun onKill(session: GeckoSession) = reopen()

    private fun reopen() {
        if (gone) return
        port = null
        session.open(Gecko.runtime(view.context))
        address?.let(session::loadUri)
    }

    // ---- What the page may use ----

    /** Protected playback and sound. Never location, notifications or the like. */
    override fun onContentPermissionRequest(
        session: GeckoSession,
        perm: ContentPermission,
    ): GeckoResult<Int> = GeckoResult.fromValue(
        when (perm.permission) {
            PermissionDelegate.PERMISSION_MEDIA_KEY_SYSTEM_ACCESS,
            PermissionDelegate.PERMISSION_AUTOPLAY_AUDIBLE,
            PermissionDelegate.PERMISSION_AUTOPLAY_INAUDIBLE,
            -> ContentPermission.VALUE_ALLOW
            else -> ContentPermission.VALUE_DENY
        },
    )

    override fun onMediaPermissionRequest(
        session: GeckoSession,
        uri: String,
        video: Array<out PermissionDelegate.MediaSource>?,
        audio: Array<out PermissionDelegate.MediaSource>?,
        callback: PermissionDelegate.MediaCallback,
    ) = callback.reject()

    override fun onAndroidPermissionsRequest(
        session: GeckoSession,
        permissions: Array<out String>?,
        callback: PermissionDelegate.Callback,
    ) = callback.reject()
}
