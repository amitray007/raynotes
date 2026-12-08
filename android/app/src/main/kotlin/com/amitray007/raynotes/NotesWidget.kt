package com.amitray007.raynotes

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

class NewNoteWidget : NotesWidget()
class SingleNoteWidget : NotesWidget()
class FolderWidget : NotesWidget()

open class NotesWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val data = snapshot(context)
        ids.forEach { render(context, manager, it, data) }
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        val prefs = prefs(context)
        val edit = prefs.edit()
        ids.forEach { edit.remove("target:$it") }
        edit.apply()
        if (selections(context).values.all { it.isEmpty() }) prefs.edit().remove("snapshot").apply()
        onSelectionChange?.invoke()
    }

    companion object {
        var onSelectionChange: (() -> Unit)? = null

        private fun prefs(context: Context) = context.getSharedPreferences("widgets", Context.MODE_PRIVATE)
        private fun snapshot(context: Context) = JSONObject(prefs(context).getString("snapshot", "{}") ?: "{}")

        fun selections(context: Context): Map<String, List<String>> {
            val manager = AppWidgetManager.getInstance(context)
            fun targets(type: Class<*>) = manager.getAppWidgetIds(ComponentName(context, type)).asIterable()
                .mapNotNull { prefs(context).getString("target:$it", null) }.distinct()
            return mapOf("notes" to targets(SingleNoteWidget::class.java), "folders" to targets(FolderWidget::class.java))
        }

        fun select(context: Context, widget: Int, target: String): Boolean {
            val manager = AppWidgetManager.getInstance(context)
            val provider = manager.getAppWidgetInfo(widget)?.provider ?: return false
            if (provider.packageName != context.packageName) return false
            prefs(context).edit().putString("target:$widget", target).apply()
            render(context, manager, widget, snapshot(context))
            onSelectionChange?.invoke()
            return true
        }

        fun publish(context: Context, json: String) {
            val prefs = prefs(context)
            val old = prefs.getString("snapshot", null)
            if (old == json) return
            val data = JSONObject(json)
            prefs.edit().putString("snapshot", json).apply()
            val manager = AppWidgetManager.getInstance(context)
            for (type in listOf(SingleNoteWidget::class.java, FolderWidget::class.java)) {
                manager.getAppWidgetIds(ComponentName(context, type)).forEach { render(context, manager, it, data) }
            }
        }

        private fun render(context: Context, manager: AppWidgetManager, widget: Int, data: JSONObject) {
            val type = manager.getAppWidgetInfo(widget)?.provider?.className ?: return
            val isNew = type == NewNoteWidget::class.java.name
            val isFolder = type == FolderWidget::class.java.name
            val target = prefs(context).getString("target:$widget", null)
            val layout = if (isNew) R.layout.widget_new else R.layout.widget_notes
            val views = RemoteViews(context.packageName, layout)
            fun link(view: Int, slot: Int, action: String, id: String? = null) {
                val intent = entryIntent(context, action).putExtra("widget", widget).putExtra("id", id)
                views.setOnClickPendingIntent(view, pendingEntry(context, widget * 8 + slot, intent))
            }
            if (isNew) {
                link(R.id.widget_root, 0, "newNote")
            } else {
                val pick = if (isFolder) "pickFolder" else "pickNote"
                link(R.id.widget_change, 1, pick)
                val group = data.optJSONObject(if (isFolder) "folders" else "notes")
                val item = target?.let { group?.optJSONObject(it) }
                val empty = context.getString(if (isFolder) R.string.choose_folder else R.string.choose_note)
                val protected = target != null && data.optBoolean("appLocked")
                val title = if (protected) "Unlock Raynotes" else item?.optString("title") ?: empty
                views.setTextViewText(R.id.widget_title, if (item?.optBoolean("locked") == true) "🔒 $title" else title)
                val body = if (isFolder && item != null && item.optJSONArray("notes")?.length() == 0) "No notes"
                    else item?.optString("preview").orEmpty()
                views.setTextViewText(R.id.widget_body, body)
                views.setViewVisibility(R.id.widget_body, if (body.isEmpty()) View.GONE else View.VISIBLE)
                val open = when {
                    item == null && !protected -> pick
                    isFolder -> "folder"
                    else -> "note"
                }
                link(R.id.widget_root, 0, open, target)
                val notes = item?.optJSONArray("notes")
                for ((index, view) in listOf(R.id.widget_row1, R.id.widget_row2, R.id.widget_row3).withIndex()) {
                    val note = notes?.optJSONObject(index)
                    views.setViewVisibility(view, if (note == null) View.GONE else View.VISIBLE)
                    if (note != null) {
                        val heading = note.getString("title")
                        views.setTextViewText(view, if (note.optBoolean("locked")) "🔒 $heading" else heading)
                        link(view, index + 2, "note", note.getString("id"))
                    }
                }
            }
            manager.updateAppWidget(widget, views)
        }
    }
}
