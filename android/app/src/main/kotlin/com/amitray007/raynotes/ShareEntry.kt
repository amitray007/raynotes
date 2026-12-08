package com.amitray007.raynotes

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream
import kotlin.math.max

@Suppress("DEPRECATION")
internal fun readEntry(context: Context, intent: Intent): Map<String, Any?> {
    if (intent.component?.className == "${context.packageName}.SystemEntry") {
        return mapOf("action" to intent.action, "id" to intent.getStringExtra("id"),
            "widget" to intent.getIntExtra("widget", -1))
    }
    val texts = mutableListOf<String>()
    val uris = linkedSetOf<Uri>()
    val extra = intent.extras?.get(Intent.EXTRA_TEXT)
    if (extra is CharSequence) texts.add(extra.toString())
    if (extra is List<*>) texts.addAll(extra.filterIsInstance<CharSequence>().map { it.toString() })
    when (val streams = intent.extras?.get(Intent.EXTRA_STREAM)) {
        is Uri -> uris.add(streams)
        is List<*> -> uris.addAll(streams.filterIsInstance<Uri>())
    }
    intent.clipData?.let { clip ->
        for (i in 0 until clip.itemCount) {
            val item = clip.getItemAt(i)
            item.text?.toString()?.let { if (it !in texts) texts.add(it) }
            item.uri?.let {
                if (it.scheme in listOf("http", "https")) {
                    if (it.toString() !in texts) texts.add(it.toString())
                } else uris.add(it)
            }
        }
    }
    val images = mutableListOf<ByteArray>()
    var photoBytes = 0
    for (uri in uris) {
        if (uri.scheme in listOf("http", "https")) {
            if (uri.toString() !in texts) texts.add(uri.toString())
            continue
        }
        require(uri.scheme == "content" && uri.authority?.substringAfterLast('@')?.startsWith(context.packageName) == false)
        val mime = context.contentResolver.getType(uri) ?: intent.type
        if (mime?.startsWith("text/") == true) {
            val value = context.contentResolver.openInputStream(uri)?.bufferedReader()?.use { reader ->
                val buffer = CharArray(4096)
                buildString {
                    while (true) {
                        val count = reader.read(buffer)
                        if (count < 0) break
                        require(length + count <= 1024 * 1024)
                        append(buffer, 0, count)
                    }
                }
            }
            if (!value.isNullOrBlank() && value !in texts) texts.add(value)
        } else {
            val bytes = readPhoto(context, uri)
            photoBytes += bytes.size
            require(photoBytes <= 15 * 1024 * 1024)
            images.add(bytes)
        }
    }
    require(images.isNotEmpty() || texts.any { it.isNotBlank() })
    return mapOf("action" to "share", "text" to texts, "images" to images)
}

// Match the editor’s inline photo format and its 1600px / 1500 KiB storage limits.
private fun readPhoto(context: Context, uri: Uri): ByteArray {
    val resolver = context.contentResolver
    val bitmap = if (Build.VERSION.SDK_INT >= 28) {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            val scale = minOf(1.0, 1600.0 / max(info.size.width, info.size.height))
            decoder.setTargetSize(max(1, (info.size.width * scale).toInt()), max(1, (info.size.height * scale).toInt()))
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
    } else {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
        require(opts.outWidth > 0 && opts.outHeight > 0)
        opts.inJustDecodeBounds = false
        while (max(opts.outWidth, opts.outHeight) / opts.inSampleSize.coerceAtLeast(1) > 1600) {
            opts.inSampleSize = opts.inSampleSize.coerceAtLeast(1) * 2
        }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
            ?: error("Cannot decode photo")
    }
    return try {
        ByteArrayOutputStream().use {
            require(bitmap.compress(Bitmap.CompressFormat.JPEG, 80, it) && it.size() <= 1500 * 1024)
            it.toByteArray()
        }
    } finally {
        bitmap.recycle()
    }
}
