package chat.liuxin.mission_book

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.util.Base64
import android.view.View
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.PermissionRequest
import android.webkit.URLUtil
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import java.lang.ref.WeakReference
import java.net.HttpURLConnection
import java.net.URL
import java.util.Collections
import java.util.UUID
import java.util.WeakHashMap
import java.util.concurrent.Executors

/**
 * 协调 Android 原生内嵌 WebView 与当前宿主 MainActivity 的生命周期。
 *
 * MissionBook 在进程内通过 [AssistantWorkspaceHost] 复用同一个 [FlutterEngine]，
 * 因此视图工厂按引擎实例只注册一次，而文件选择与导出保存始终路由到当前活着的 Activity。
 */
internal object DevelopmentWebViewHost {
    const val VIEW_TYPE = "mission_book/development_web_view"
    private val registeredEngines = Collections.newSetFromMap(WeakHashMap<FlutterEngine, Boolean>())
    private var currentActivity = WeakReference<MainActivity>(null)

    fun register(flutterEngine: FlutterEngine, activity: MainActivity) {
        currentActivity = WeakReference(activity)
        if (registeredEngines.add(flutterEngine)) {
            flutterEngine.platformViewsController.registry.registerViewFactory(
                VIEW_TYPE,
                DevelopmentWebViewFactory(flutterEngine),
            )
        }
    }

    fun detach(activity: MainActivity) {
        if (currentActivity.get() === activity) {
            currentActivity = WeakReference(null)
        }
    }

    fun openFileChooser(
        callback: ValueCallback<Array<Uri>>,
        params: WebChromeClient.FileChooserParams?,
    ) {
        val activity = currentActivity.get()
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            callback.onReceiveValue(null)
            return
        }
        activity.openWebFileChooser(callback, params)
    }

    fun saveDownloadedFile(
        sourceFile: File,
        displayName: String,
        mimeType: String,
    ) {
        val activity = currentActivity.get()
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            sourceFile.delete()
            return
        }
        activity.saveWebDownload(sourceFile, displayName, mimeType)
    }
}

private class DevelopmentWebViewFactory(
    private val flutterEngine: FlutterEngine,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val params = args as? Map<*, *>
        val initialUrl = params?.get("initialUrl") as? String ?: ""
        val sandboxed = params?.get("sandboxed") == true
        return DevelopmentWebViewPlatformView(context, flutterEngine, viewId, initialUrl, sandboxed)
    }
}

@SuppressLint("SetJavaScriptEnabled")
private class DevelopmentWebViewPlatformView(
    private val context: Context,
    flutterEngine: FlutterEngine,
    viewId: Int,
    initialUrl: String,
    private val sandboxed: Boolean,
) : PlatformView, MethodChannel.MethodCallHandler {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val downloadExecutor = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(
        flutterEngine.dartExecutor.binaryMessenger,
        "${DevelopmentWebViewHost.VIEW_TYPE}_$viewId",
    )
    private val webView = WebView(context)
    private var baseUri: Uri? = Uri.parse(initialUrl)
    private var disposed = false

    init {
        if ((context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0) {
            WebView.setWebContentsDebuggingEnabled(true)
        }
        channel.setMethodCallHandler(this)

        if (!sandboxed) {
            CookieManager.getInstance().apply {
                setAcceptCookie(true)
                setAcceptThirdPartyCookies(webView, true)
            }
        } else {
            CookieManager.getInstance().setAcceptThirdPartyCookies(webView, false)
        }

        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = !sandboxed
            databaseEnabled = !sandboxed
            allowFileAccess = false
            allowContentAccess = !sandboxed
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            javaScriptCanOpenWindowsAutomatically = !sandboxed
            setSupportMultipleWindows(true)
            mixedContentMode = if (sandboxed) {
                WebSettings.MIXED_CONTENT_NEVER_ALLOW
            } else {
                WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            }
        }

        if (!sandboxed) {
            webView.addJavascriptInterface(DownloadBridge(), "MissionBookDownload")
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean {
                val target = request?.url ?: return false
                if (isSameDshOrigin(target, baseUri)) {
                    return false
                }
                if (sandboxed) {
                    if (!disposed) {
                        channel.invokeMethod("onBlockedNavigation", target.toString())
                    }
                    return true
                }
                openExternalUri(target)
                return true
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                if (!disposed) {
                    channel.invokeMethod("onLoadStop", url)
                }
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                if (disposed || request?.isForMainFrame != true) return
                val message = error?.description?.toString()?.trim().orEmpty()
                channel.invokeMethod("onReceivedError", message)
            }
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                if (!disposed) {
                    channel.invokeMethod("onProgressChanged", newProgress)
                }
            }

            override fun onPermissionRequest(request: PermissionRequest?) {
                if (sandboxed) {
                    request?.deny()
                    return
                }
                super.onPermissionRequest(request)
            }

            override fun onShowFileChooser(
                webView: WebView?,
                filePathCallback: ValueCallback<Array<Uri>>,
                fileChooserParams: FileChooserParams?,
            ): Boolean {
                if (sandboxed) {
                    filePathCallback.onReceiveValue(null)
                    return true
                }
                DevelopmentWebViewHost.openFileChooser(filePathCallback, fileChooserParams)
                return true
            }

            override fun onCreateWindow(
                view: WebView?,
                isDialog: Boolean,
                isUserGesture: Boolean,
                resultMsg: Message?,
            ): Boolean {
                val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
                val helper = WebView(context)
                helper.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        popupView: WebView?,
                        request: WebResourceRequest?,
                    ): Boolean {
                        val target = request?.url
                        if (target != null) {
                            if (isSameDshOrigin(target, baseUri)) {
                                webView.loadUrl(target.toString())
                            } else if (sandboxed) {
                                if (!disposed) {
                                    channel.invokeMethod("onBlockedNavigation", target.toString())
                                }
                            } else {
                                openExternalUri(target)
                            }
                        }
                        helper.destroy()
                        return true
                    }
                }
                transport.webView = helper
                resultMsg.sendToTarget()
                return true
            }
        }

        if (!sandboxed) {
            webView.setDownloadListener { url, userAgent, contentDisposition, mimeType, _ ->
                handleDownload(url, userAgent, contentDisposition, mimeType)
            }
        }

        if (initialUrl.isNotBlank()) {
            webView.loadUrl(initialUrl)
        }
    }

    override fun getView(): View = webView

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(null)
            return
        }
        when (call.method) {
            "loadUrl" -> {
                val url = call.argument<String>("url")?.trim().orEmpty()
                if (url.isNotEmpty()) {
                    baseUri = Uri.parse(url)
                    webView.loadUrl(url)
                }
                result.success(null)
            }
            "reload" -> {
                webView.reload()
                result.success(null)
            }
            "canGoBack" -> result.success(webView.canGoBack())
            "goBack" -> {
                if (webView.canGoBack()) {
                    webView.goBack()
                    result.success(true)
                } else {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        downloadExecutor.shutdownNow()
        webView.stopLoading()
        if (!sandboxed) {
            webView.removeJavascriptInterface("MissionBookDownload")
        }
        webView.loadUrl("about:blank")
        webView.destroy()
    }

    private fun handleDownload(
        rawUrl: String?,
        userAgent: String?,
        contentDisposition: String?,
        mimeType: String?,
    ) {
        val url = rawUrl?.trim().orEmpty()
        if (url.isEmpty()) return
        val effectiveMime = mimeType?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
        val fileName = sanitizeFileName(
            URLUtil.guessFileName(url, contentDisposition, effectiveMime),
        )
        if (url.startsWith("blob:", ignoreCase = true)) {
            val escapedUrl = escapeJsString(url)
            val escapedName = escapeJsString(fileName)
            val escapedMime = escapeJsString(effectiveMime)
            val script = """
                (function() {
                  fetch('$escapedUrl')
                    .then(function(r) { return r.blob(); })
                    .then(function(blob) {
                      var reader = new FileReader();
                      reader.onloadend = function() {
                        if (typeof reader.result === 'string' && window.MissionBookDownload) {
                          window.MissionBookDownload.saveDataUrl('$escapedName', '$escapedMime', reader.result);
                        }
                      };
                      reader.readAsDataURL(blob);
                    })
                    .catch(function() {});
                })();
            """.trimIndent()
            webView.evaluateJavascript(script, null)
            return
        }
        if (url.startsWith("data:", ignoreCase = true)) {
            saveDataUrlToCache(url, fileName, effectiveMime)
            return
        }
        val parsed = Uri.parse(url)
        if (!isSameDshOrigin(parsed, baseUri)) {
            openExternalUri(parsed)
            return
        }
        val cookie = CookieManager.getInstance().getCookie(url)
        downloadExecutor.execute {
            val target = runCatching {
                val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 15_000
                    readTimeout = 30_000
                    if (!cookie.isNullOrBlank()) setRequestProperty("Cookie", cookie)
                    if (!userAgent.isNullOrBlank()) setRequestProperty("User-Agent", userAgent)
                }
                try {
                    val outDir = File(context.cacheDir, "development_web_downloads").apply { mkdirs() }
                    val file = File(outDir, "${UUID.randomUUID()}_$fileName")
                    conn.inputStream.use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                            var total = 0L
                            while (true) {
                                val read = input.read(buffer)
                                if (read < 0) break
                                total += read
                                check(total <= MAX_DOWNLOAD_BYTES) { "下载文件超过 256 MiB 限制" }
                                output.write(buffer, 0, read)
                            }
                        }
                    }
                    file
                } finally {
                    conn.disconnect()
                }
            }.getOrNull() ?: return@execute
            mainHandler.post {
                if (!disposed) {
                    DevelopmentWebViewHost.saveDownloadedFile(target, fileName, effectiveMime)
                } else {
                    target.delete()
                }
            }
        }
    }

    private fun saveDataUrlToCache(dataUrl: String, fileName: String, mimeType: String) {
        val commaIndex = dataUrl.indexOf(',')
        if (commaIndex <= 0) return
        if (dataUrl.length > MAX_DATA_URL_CHARS) return
        val header = dataUrl.substring(5, commaIndex)
        val payload = dataUrl.substring(commaIndex + 1)
        downloadExecutor.execute {
            val file = runCatching {
                val bytes = if (header.contains(";base64", ignoreCase = true)) {
                    Base64.decode(payload, Base64.DEFAULT)
                } else {
                    Uri.decode(payload).toByteArray(Charsets.UTF_8)
                }
                check(bytes.size.toLong() <= MAX_DATA_URL_BYTES) { "下载文件超过 64 MiB 限制" }
                val outDir = File(context.cacheDir, "development_web_downloads").apply { mkdirs() }
                File(outDir, "${UUID.randomUUID()}_$fileName").apply { writeBytes(bytes) }
            }.getOrNull() ?: return@execute
            mainHandler.post {
                if (!disposed) {
                    DevelopmentWebViewHost.saveDownloadedFile(file, fileName, mimeType)
                } else {
                    file.delete()
                }
            }
        }
    }

    private inner class DownloadBridge {
        @JavascriptInterface
        fun saveDataUrl(fileName: String?, mimeType: String?, dataUrl: String?) {
            val raw = dataUrl ?: return
            mainHandler.post {
                if (disposed) return@post
                val current = webView.url?.let { Uri.parse(it) }
                if (!isSameDshOrigin(current, baseUri)) return@post
                val safeName = sanitizeFileName(fileName ?: "dsh-export.zip")
                val safeMime = mimeType?.takeIf { it.isNotBlank() } ?: "application/octet-stream"
                saveDataUrlToCache(raw, safeName, safeMime)
            }
        }
    }

    private fun openExternalUri(uri: Uri) {
        val scheme = uri.scheme?.lowercase() ?: return
        if (scheme != "http" && scheme != "https") return
        runCatching {
            context.startActivity(
                Intent(Intent.ACTION_VIEW, uri).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    companion object {
        private const val MAX_DOWNLOAD_BYTES = 256L * 1024L * 1024L
        private const val MAX_DATA_URL_BYTES = 64L * 1024L * 1024L
        private const val MAX_DATA_URL_CHARS = 90 * 1024 * 1024

        fun isSameDshOrigin(target: Uri?, base: Uri?): Boolean {
            if (target == null) return false
            val scheme = target.scheme?.lowercase() ?: return true
            if (scheme == "about" || scheme == "blob" || scheme == "data") {
                return true
            }
            if (base == null) return false
            if (scheme != base.scheme?.lowercase()) return false
            if (target.port != base.port) return false
            val targetHost = target.host?.lowercase() ?: return false
            val baseHost = base.host?.lowercase() ?: return false
            val loopback = setOf("127.0.0.1", "localhost", "::1")
            if (targetHost in loopback && baseHost in loopback) return true
            return targetHost == baseHost
        }

        private fun sanitizeFileName(raw: String): String =
            raw.replace('\\', '/')
                .substringAfterLast('/')
                .replace(Regex("[\\u0000-\\u001F\\u007F]"), "_")
                .take(160)
                .ifBlank { "dsh-download" }

        private fun escapeJsString(raw: String): String =
            raw.replace("\\", "\\\\")
                .replace("'", "\\'")
                .replace("\n", "")
                .replace("\r", "")
    }
}
