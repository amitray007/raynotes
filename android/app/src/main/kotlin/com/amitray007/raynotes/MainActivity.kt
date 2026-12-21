package com.amitray007.raynotes

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.view.WindowManager
import com.it_nomads.fluttersecurestorage.FlutterSecureStorageConfig
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val entries = ArrayDeque<Intent>()
    private val attachmentOpens by lazy { AttachmentOpens(this) }
    private val reader = Executors.newSingleThreadExecutor()
    private val backupFolder = BackupFolder(this, reader)
    private var backupChannel: MethodChannel? = null
    private var channel: MethodChannel? = null
    private var returnAfterWidgetUpdate = false

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            enqueue(intent)
        } else {
            @Suppress("DEPRECATION")
            savedInstanceState?.getParcelableArrayList<Intent>("entries")?.let(entries::addAll)
        }
        // Protect the first frame until Flutter reads the device's App Lock setting.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        preferFastestRefreshRate()
    }

    // Several OEMs keep apps that do not ask at 60 Hz on 90 and 120 Hz screens.
    private fun preferFastestRefreshRate() {
        @Suppress("DEPRECATION")
        val display = windowManager.defaultDisplay
        val current = display.mode
        val fastest = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        window.attributes = window.attributes.apply { preferredDisplayModeId = fastest.modeId }
    }

    override fun onResume() {
        super.onResume()
        attachmentOpens.closeAll()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        if (entries.isNotEmpty()) outState.putParcelableArrayList("entries", ArrayList(entries))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        returnAfterWidgetUpdate = false
        enqueue(intent)
    }

    private fun enqueue(intent: Intent) {
        if (intent.action !in listOf(Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE) &&
            intent.component?.className != "$packageName.SystemEntry") return
        entries.add(intent)
        channel?.invokeMethod("entryAvailable", intent.action)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        backupChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raynotes/backup-folder").apply {
            setMethodCallHandler(backupFolder::handle)
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "raynotes/android").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "protectRecents" -> {
                        if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    "commitDraftKey" -> reader.execute {
                        // The plugin writes the wrapped key and ciphertext with apply().
                        // A changing marker forces a synchronous disk write in each.
                        try {
                            val config = FlutterSecureStorageConfig(emptyMap())
                            val stores = listOf(config.effectiveKeyStoragePrefsName, config.effectiveDataPrefsName)
                            val saved = stores.all { name ->
                                getSharedPreferences(name, MODE_PRIVATE).edit()
                                    .putLong("raynotesDraftKeyCommit", SystemClock.elapsedRealtimeNanos()).commit()
                            }
                            runOnUiThread {
                                if (saved) result.success(null)
                                else result.error("draftKey", "Could not persist the recovery draft key", null)
                            }
                        } catch (_: Exception) {
                            runOnUiThread {
                                result.error("draftKey", "Could not persist the recovery draft key", null)
                            }
                        }
                    }
                    "nextEntry" -> {
                        val next = entries.poll()
                        if (next == null) result.success(null)
                        else reader.execute {
                            try {
                                val entry = readEntry(this@MainActivity, next)
                                runOnUiThread { result.success(entry) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("share", "Couldn’t read this share", null) }
                            }
                        }
                    }
                    "clearStaleAttachments" -> reader.execute {
                        try {
                            attachmentOpens.clearStale()
                            runOnUiThread { result.success(null) }
                        } catch (_: Exception) {
                            runOnUiThread {
                                result.error("attachment", "Couldn’t clean up old attachments", null)
                            }
                        }
                    }
                    "openAttachment" -> attachmentOpens.open(call.arguments as String, result)
                    "closeAttachments" -> {
                        attachmentOpens.closeAll()
                        result.success(null)
                    }
                    "selections" -> result.success(NotesWidget.selections(this@MainActivity))
                    "select" -> {
                        val id = call.argument<Int>("widget")!!
                        returnAfterWidgetUpdate = NotesWidget.select(this@MainActivity, id, call.argument<String>("id")!!)
                        result.success(null)
                    }
                    "snapshot" -> {
                        NotesWidget.publish(this@MainActivity, call.arguments as String)
                        if (returnAfterWidgetUpdate && entries.isEmpty()) moveTaskToBack(true)
                        returnAfterWidgetUpdate = false
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        NotesWidget.onSelectionChange = { channel?.invokeMethod("selectionsChanged", null) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        NotesWidget.onSelectionChange = null
        attachmentOpens.closeAll()
        channel?.setMethodCallHandler(null)
        channel = null
        backupChannel?.setMethodCallHandler(null)
        reader.shutdown()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
