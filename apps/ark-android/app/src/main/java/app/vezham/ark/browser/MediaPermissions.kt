package app.vezham.ark.browser

import android.Manifest
import android.content.pm.PackageManager
import android.webkit.PermissionRequest
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.activity.result.contract.ActivityResultContracts
import app.vezham.ark.data.Choice
import app.vezham.ark.data.SitePrefs
import app.vezham.ark.data.Sites
import app.vezham.ark.design.tr
import java.net.URI

internal data class MediaAccess(
    val resource: String,
    val permission: String,
    val label: String,
    val choice: Choice,
)

internal fun mediaAccess(
    origin: String,
    page: String?,
    requested: Array<String>,
    prefs: SitePrefs,
): List<MediaAccess>? {
    if (page == null || requested.isEmpty()) return null
    val site = runCatching { URI(origin) }.getOrNull() ?: return null
    val top = runCatching { URI(page) }.getOrNull() ?: return null
    if (site.scheme != "https" || top.scheme != "https" || site.host == null ||
        site.host != top.host || site.port != top.port || site.userInfo != null || top.userInfo != null
    ) return null
    return requested.distinct().map { item ->
        val access = when (item) {
            PermissionRequest.RESOURCE_VIDEO_CAPTURE ->
                MediaAccess(item, Manifest.permission.CAMERA, "Camera", prefs.camera ?: Choice.ASK)
            PermissionRequest.RESOURCE_AUDIO_CAPTURE ->
                MediaAccess(item, Manifest.permission.RECORD_AUDIO, "Microphone", prefs.microphone ?: Choice.ASK)
            else -> return null
        }
        if (access.choice == Choice.DENY) return null
        access
    }
}

internal class MediaPermissions(private val activity: AppCompatActivity) {
    private var pending: PermissionRequest? = null
    private var dialog: AlertDialog? = null
    private var afterSystemPrompt: (() -> Unit)? = null
    private val launcher = activity.registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        val complete = afterSystemPrompt
        afterSystemPrompt = null
        complete?.invoke()
    }

    fun request(request: PermissionRequest, currentPage: () -> String?) {
        if (pending != null || afterSystemPrompt != null || !activity.hasWindowFocus()) return request.deny()
        val origin = request.origin.toString()
        val access = mediaAccess(origin, currentPage(), request.resources, Sites.prefs(origin))
            ?: return request.deny()
        pending = request

        fun missing() = access.map { it.permission }.filter {
            activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }

        fun finish(approved: Boolean) {
            if (pending !== request) return
            pending = null
            dialog = null
            // vx-bot/NOTE: The tab may navigate or disappear while Android shows its own prompt.
            val allowed = approved && missing().isEmpty() &&
                mediaAccess(origin, currentPage(), request.resources, Sites.prefs(origin)) == access
            if (allowed) request.grant(access.map { it.resource }.toTypedArray()) else request.deny()
        }

        fun allow() {
            if (pending !== request) return
            val needed = missing()
            if (needed.isEmpty()) return finish(true)
            afterSystemPrompt = { finish(true) }
            try {
                launcher.launch(needed.toTypedArray())
            } catch (_: IllegalStateException) {
                afterSystemPrompt = null
                finish(false)
            }
        }

        if (access.all { it.choice == Choice.ALLOW }) return allow()
        dialog = AlertDialog.Builder(activity)
            .setTitle(origin)
            .setMessage(access.joinToString(", ") { tr(it.label) })
            .setPositiveButton(tr("Allow")) { _, _ -> allow() }
            .setNegativeButton(tr("Deny")) { _, _ -> finish(false) }
            .setOnCancelListener { finish(false) }
            .show()
    }

    fun cancel(request: PermissionRequest) {
        if (pending !== request) return
        pending = null
        dialog?.dismiss()
        dialog = null
    }

    fun close() {
        pending?.let {
            cancel(it)
            it.deny()
        }
        afterSystemPrompt = null
    }
}
