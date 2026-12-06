package com.openbiliclaw.openbiliclaw_app

import android.net.Uri
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "io.infoflow.personal/reader")
            .setMethodCallHandler { call, result ->
                if (call.method != "setSession" && call.method != "clearSession") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.argument<String>("url")
                val uri = url?.let(Uri::parse)
                val path = uri?.encodedPath
                if (uri == null || uri.scheme !in setOf("http", "https") ||
                    uri.host.isNullOrEmpty() || uri.userInfo != null ||
                    path == null || !readerPagePath.matches(path)
                ) {
                    result.error("bad_reader_url", "Invalid reader URL", null)
                    return@setMethodCallHandler
                }

                val token = call.argument<String>("token").orEmpty()
                val clear = call.method == "clearSession"
                if (!clear && !cookieValue.matches(token)) {
                    result.error("bad_reader_session", "Invalid reader session", null)
                    return@setMethodCallHandler
                }

                val value = if (clear) "" else token
                val maxAge = if (clear) 0 else 1800
                val secure = if (uri.scheme == "https") "; Secure" else ""
                val cookie = "obc_session=$value; Path=${path.removeSuffix("page")}" +
                    "; Max-Age=$maxAge; HttpOnly; SameSite=Lax$secure"
                CookieManager.getInstance().setCookie(url, cookie) { accepted ->
                    if (accepted) {
                        result.success(null)
                    } else {
                        result.error("reader_cookie_rejected", "Reader session rejected", null)
                    }
                }
            }
    }

    companion object {
        private val readerPagePath = Regex("""/[A-Za-z0-9_./~%+-]*api/reading/[A-Za-z0-9_-]+/page""")
        private val cookieValue = Regex("""[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]+""")
    }
}
