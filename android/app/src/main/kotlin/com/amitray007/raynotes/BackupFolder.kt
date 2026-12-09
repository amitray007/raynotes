package com.amitray007.raynotes

import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executor

/** Access only the directory granted by Android's document picker. */
class BackupFolder(private val activity: MainActivity, private val io: Executor) {
    private val resolver get() = activity.contentResolver
    private var pending: MethodChannel.Result? = null
    private val picker = activity.registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        val result = pending ?: return@registerForActivityResult
        pending = null
        if (tree == null) {
            result.success(null)
        } else {
            run(result) {
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                resolver.takePersistableUriPermission(tree, flags)
                val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
                val name = resolver.query(root, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                }
                mapOf("uri" to tree.toString(), "name" to (name ?: DocumentsContract.getTreeDocumentId(tree)))
            }
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> {
                if (pending != null) return result.error("busy", "Folder picker is open", null)
                pending = result
                try {
                    picker.launch(null)
                } catch (e: Exception) {
                    pending = null
                    result.error("picker", e.localizedMessage, null)
                }
            }
            "list" -> run(result) { list(Uri.parse(call.arguments as String)) }
            "write" -> run(result) { write(call) }
            "copy" -> run(result) { copy(Uri.parse(call.arguments as String)) }
            "delete" -> run(result) { DocumentsContract.deleteDocument(resolver, Uri.parse(call.arguments as String)); null }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, operation: () -> Any?) {
        io.execute {
            try {
                val value = operation()
                activity.runOnUiThread { result.success(value) }
            } catch (e: Exception) {
                activity.runOnUiThread { result.error("backup_folder", e.localizedMessage, null) }
            }
        }
    }

    private fun list(tree: Uri): Map<String, String> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val projection = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE)
        val files = mutableMapOf<String, String>()
        requireNotNull(resolver.query(children, projection, null, null, null)).use { rows ->
            while (rows.moveToNext()) {
                val name = rows.getString(0) ?: continue
                if (name.startsWith("Raynotes-") && rows.getString(2) != Document.MIME_TYPE_DIR) {
                    files[name.removePrefix("Raynotes-")] = DocumentsContract.buildDocumentUriUsingTree(tree, rows.getString(1)).toString()
                }
            }
        }
        return files
    }

    private fun copy(uri: Uri): String {
        val file = File.createTempFile("raynotes-backup-", null, activity.cacheDir)
        try {
            requireNotNull(resolver.openInputStream(uri)).use { input ->
                file.outputStream().use { input.copyTo(it) }
            }
            return file.path
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }

    private fun write(call: MethodCall): String {
        val tree = Uri.parse(call.argument<String>("tree"))
        val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val staging = DocumentsContract.createDocument(resolver, root, "application/octet-stream", ".raynotes-" + UUID.randomUUID())
            ?: throw IOException("Could not create backup")
        try {
            requireNotNull(resolver.openOutputStream(staging)).use { output ->
                File(requireNotNull(call.argument<String>("file"))).inputStream().use { it.copyTo(output) }
            }
            val saved = DocumentsContract.renameDocument(resolver, staging, "Raynotes-" + call.argument<String>("name"))
            return requireNotNull(saved).toString()
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, staging) }
            throw e
        }
    }
}
