package app.echo.platform

import android.accounts.Account
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.google.android.gms.auth.api.identity.AuthorizationRequest
import com.google.android.gms.auth.api.identity.AuthorizationResult
import com.google.android.gms.auth.api.identity.ClearTokenRequest
import com.google.android.gms.auth.api.identity.Identity
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.common.api.Scope
import com.google.android.gms.tasks.Task
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONObject

internal class CloudGoogleDrive(context: Context) {
    private val client = Identity.getAuthorizationClient(context)
    val available = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) == 0

    suspend fun connect(approve: suspend (PendingIntent) -> Intent): String {
        if (!available) throw CloudFailure("googleUnavailable")
        val initial = request()
        val authorized = if (initial.hasResolution()) {
            client.getAuthorizationResultFromIntent(approve(requireNotNull(initial.pendingIntent)))
        } else initial
        val user = json(endpoint.newBuilder().addPathSegment("about")
            .addQueryParameter("fields", "user(emailAddress)").build(), accessToken(authorized)).getJSONObject("user")
        return user.getString("emailAddress").takeIf(String::isNotBlank) ?: throw CloudFailure("accessDenied")
    }

    suspend fun browse(account: String, parent: String?, page: String?): CloudDirectory {
        val folder = parent ?: "root"
        require(validId.matches(folder))
        val address = files.newBuilder()
            .addQueryParameter("q", "'$folder' in parents and trashed = false")
            .addQueryParameter("orderBy", "folder,name_natural")
            .addQueryParameter("pageSize", "100")
            .addQueryParameter("fields", "nextPageToken,files(id,name,mimeType,capabilities(canDownload))")
            .apply { page?.let { addQueryParameter("pageToken", it) } }
            .build()
        val token = tokenFor(account)
        val result = try {
            json(address, token)
        } catch (error: CloudFailure) {
            if (error.code != "accessDenied") throw error
            clear(token)
            json(address, tokenFor(account))
        }
        val files = result.getJSONArray("files")
        val entries = (0 until files.length()).mapNotNull { index ->
            val item = files.getJSONObject(index)
            val id = item.getString("id")
            if (!validId.matches(id)) return@mapNotNull null
            val name = item.getString("name")
            val mime = item.getString("mimeType")
            when {
                mime == "application/vnd.google-apps.folder" -> CloudEntry.folder(id, name)
                item.optJSONObject("capabilities")?.optBoolean("canDownload") == true -> CloudEntry.sibling(id, name, mime)
                else -> null
            }
        }
        return CloudDirectory(entries.filterNot { it.companionFile },
            result.optString("nextPageToken").takeIf(String::isNotEmpty), entries)
    }

    suspend fun stream(account: String, id: String): CloudStream {
        require(validId.matches(id))
        val url = files.newBuilder().addPathSegment(id).addQueryParameter("alt", "media").build()
        return CloudStream(url, "Bearer ${tokenFor(account)}")
    }

    suspend fun clear(token: String) {
        client.clearToken(ClearTokenRequest.builder().setToken(token).build()).await()
    }

    private suspend fun tokenFor(account: String): String {
        if (!available) throw CloudFailure("googleUnavailable")
        return accessToken(request(Account(account, "com.google")))
    }

    private suspend fun request(account: Account? = null): AuthorizationResult = client.authorize(
        AuthorizationRequest.builder().setRequestedScopes(listOf(Scope(readOnly)))
            .apply { account?.let { setAccount(it) } }.build(),
    ).await()

    private fun accessToken(result: AuthorizationResult): String =
        result.accessToken?.takeIf { readOnly in result.grantedScopes } ?: throw CloudFailure("accessDenied")

    private suspend fun json(url: HttpUrl, token: String): JSONObject = cloudDirectoryHttp.readCloud(
        Request.Builder().url(url).header("Authorization", "Bearer $token").build(),
    ) { JSONObject(it.cloudText()) }

    private companion object {
        const val readOnly = "https://www.googleapis.com/auth/drive.readonly"
        val endpoint = "https://www.googleapis.com/drive/v3/".toHttpUrl()
        val files = endpoint.newBuilder().addPathSegment("files").build()
        val validId = Regex("[A-Za-z0-9_-]{1,512}")
    }
}

private suspend fun <T> Task<T>.await(): T = suspendCancellableCoroutine { continuation ->
    addOnCompleteListener { task ->
        if (!continuation.isActive) return@addOnCompleteListener
        if (task.isSuccessful) continuation.resume(task.result)
        else continuation.resumeWithException(task.exception ?: CloudFailure("cancelled"))
    }
}
