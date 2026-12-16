package app.echo.platform

import android.app.Activity
import android.app.AlertDialog
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Response

internal object NavidromeZConnect {
    private val host = Regex("remote-access-[0-9]{1,32}\\.zconnect\\.cn")

    fun isGatewayHost(name: String) = host.matches(name)

    fun isGateway(url: HttpUrl): Boolean = url.isHttps && url.port == 443 && isGatewayHost(url.host) &&
        url.encodedUsername.isEmpty() && url.encodedPassword.isEmpty()

    fun loginAddress(raw: String): HttpUrl {
        val address = raw.trim().toHttpUrlOrNull() ?: throw CloudFailure("invalidAddress")
        if (!isGateway(address) || address.query != null || address.fragment != null) throw CloudFailure("invalidAddress")
        return address.newBuilder().encodedPath("/").build()
    }

    fun requestHeaders(url: HttpUrl): Map<String, String> {
        if (!isGateway(url)) return emptyMap()
        val cookies = CookieManager.getInstance().getCookie(url.newBuilder().query(null).build().toString())
        if (cookies.isNullOrBlank()) throw CloudFailure("zconnectLoginRequired")
        return mapOf("Cookie" to cookies)
    }

    fun check(response: Response) {
        val url = response.request.url
        if (!isGateway(url)) return
        val browserPage = response.body?.contentType()?.let { it.type == "text" && it.subtype == "html" } == true
        if (response.isRedirect || browserPage) throw CloudFailure("zconnectLoginRequired")
        val cookies = CookieManager.getInstance()
        val address = url.newBuilder().query(null).build().toString()
        for (cookie in response.headers("Set-Cookie")) cookies.setCookie(address, cookie)
    }

    suspend fun login(activity: Activity, raw: String, title: String, done: String, cancel: String,
                      completion: CompletableDeferred<Unit>) = withContext(Dispatchers.Main) {
        val address = loginAddress(raw)
        val web = WebView(activity)
        val cookies = CookieManager.getInstance()
        cookies.setAcceptCookie(true)
        web.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            javaScriptCanOpenWindowsAutomatically = false
        }
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val next = request.url.toString().toHttpUrlOrNull()
                if (next == null || !next.isHttps || next.port != 443 ||
                    next.encodedUsername.isNotEmpty() || next.encodedPassword.isNotEmpty()) return true
                if (isGatewayHost(next.host)) return next.host != address.host
                return loginDomains.none { next.host == it || next.host.endsWith(".$it") }
            }
        }
        val dialog = AlertDialog.Builder(activity).setTitle(title).setMessage(address.host)
            .setView(web).setPositiveButton(done) { _, _ -> completion.complete(Unit) }
            .setNegativeButton(cancel) { _, _ -> completion.completeExceptionally(CloudFailure("cancelled")) }
            .setOnCancelListener { completion.completeExceptionally(CloudFailure("cancelled")) }.create()
        try {
            dialog.show()
            dialog.window?.setLayout(android.view.ViewGroup.LayoutParams.MATCH_PARENT, android.view.ViewGroup.LayoutParams.MATCH_PARENT)
            web.loadUrl(address.toString())
            completion.await()
            withContext(Dispatchers.IO) { cookies.flush() }
        } finally {
            dialog.dismiss()
            (web.parent as? android.view.ViewGroup)?.removeView(web)
            web.destroy()
        }
    }

    private val loginDomains = setOf("zconnect.cn", "ugnas.com", "ugreen.com", "ugreen.com.cn", "ug.link")
}
