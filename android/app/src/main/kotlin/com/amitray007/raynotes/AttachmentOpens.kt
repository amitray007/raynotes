package com.amitray007.raynotes

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

class AttachmentFileProvider : FileProvider()

/** Owns each read grant until Raynotes resumes or the viewer's time runs out. */
internal class AttachmentOpens(private val activity: Activity) {
    private data class Export(val file: File, val expiry: Runnable, val result: MethodChannel.Result)

    private val root by lazy { File(activity.cacheDir, "attachment-opens") }
    private val authority = "${activity.packageName}.attachments"
    private val handler = Handler(Looper.getMainLooper())
    private val exports = mutableMapOf<Uri, Export>()

    fun clearStale() {
        root.listFiles().orEmpty().forEach { clearDirectory(it, authority) }
        // Versions before scoped grants used OpenFilex and these cache directories.
        val legacyAuthority = "${activity.packageName}.fileProvider.com.crazecoder.openfile"
        activity.cacheDir.listFiles().orEmpty().filter {
            it != root && it.isDirectory && it.name.startsWith("attachment-")
        }.forEach { clearDirectory(it, legacyAuthority) }
    }

    private fun clearDirectory(directory: File, provider: String) {
        directory.listFiles().orEmpty().forEach { file ->
            runCatching { revoke(FileProvider.getUriForFile(activity, provider, file)) }
        }
        directory.deleteRecursively()
    }

    fun open(path: String, result: MethodChannel.Result) {
        val file = File(path).canonicalFile
        if (!file.isFile || file.parentFile?.parentFile != root.canonicalFile) {
            result.error("attachment", "Attachment copy is missing", null)
            return
        }
        val uri = uriFor(file)
        val expiry = Runnable { close(uri) }
        exports[uri] = Export(file, expiry, result)
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase(Locale.ROOT))
        try {
            activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime ?: "application/octet-stream")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            handler.postDelayed(expiry, 60_000L)
        } catch (_: Exception) {
            close(uri, opened = false)
        }
    }

    fun closeAll() = exports.keys.toList().forEach { close(it) }

    private fun close(uri: Uri, opened: Boolean = true) {
        val export = exports.remove(uri) ?: return
        handler.removeCallbacks(export.expiry)
        runCatching { revoke(uri) }
        export.file.parentFile?.deleteRecursively()
        export.result.success(opened)
    }

    private fun uriFor(file: File) = FileProvider.getUriForFile(activity, authority, file)

    private fun revoke(uri: Uri) = activity.revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
}
