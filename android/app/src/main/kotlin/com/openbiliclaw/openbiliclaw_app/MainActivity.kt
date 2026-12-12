package com.openbiliclaw.openbiliclaw_app

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "io.infoflow.personal/bilibili")
            .setMethodCallHandler { call, result ->
                if (call.method != "openVideo") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val uri = call.argument<String>("url")?.let(Uri::parse)
                if (uri == null || uri.scheme != "https" || uri.host != "www.bilibili.com" ||
                    uri.userInfo != null || uri.port != -1 || uri.fragment != null ||
                    !videoPath.matches(uri.encodedPath.orEmpty()) ||
                    uri.queryParameterNames.any { it != "p" && it != "t" || uri.getQueryParameters(it).size != 1 } ||
                    uri.getQueryParameter("p")?.let { !videoPart.matches(it) } == true ||
                    uri.getQueryParameter("t")?.let { !videoTime.matches(it) } == true
                ) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                result.success(openBilibiliVideo(uri))
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "io.infoflow.personal/youtube")
            .setMethodCallHandler { call, result ->
                if (call.method != "openVideo") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val uri = call.argument<String>("url")?.let(Uri::parse)
                if (uri == null || uri.scheme != "https" || uri.encodedAuthority != "www.youtube.com" ||
                    uri.encodedPath != "/watch" || uri.fragment != null ||
                    !youtubeVideoQuery.matches(uri.encodedQuery.orEmpty())
                ) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                result.success(openVideoInPackage(uri, "jp.nonbili.noutube"))
            }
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

    private fun openBilibiliVideo(uri: Uri): Boolean {
        val videoId = uri.lastPathSegment ?: return false
        val appLink = Uri.Builder()
            .scheme("bilibili")
            .authority("video")
            .appendPath(videoId)
            .encodedQuery(uri.encodedQuery)
            .build()
        val links = if (uri.encodedQuery.isNullOrEmpty()) listOf(appLink, uri) else listOf(uri, appLink)
        return links.any { openVideoInPackage(it, "tv.danmaku.bili") }
    }

    private fun openVideoInPackage(uri: Uri, packageName: String): Boolean = try {
        startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage(packageName))
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    companion object {
        private val readerPagePath = Regex("""/[A-Za-z0-9_./~%+-]*api/reading/[A-Za-z0-9_-]+/page""")
        private val cookieValue = Regex("""[\x21\x23-\x2B\x2D-\x3A\x3C-\x5B\x5D-\x7E]+""")
        private val videoPath = Regex("""/video/(?:BV[0-9A-Za-z]{10}|av[0-9]+)""", RegexOption.IGNORE_CASE)
        private val videoPart = Regex("""[1-9][0-9]*""")
        private val videoTime = Regex("""[0-9]+(?:\.[0-9]+)?""")
        private val youtubeVideoQuery = Regex("""v=[0-9A-Za-z_-]{11}""")
    }
}
