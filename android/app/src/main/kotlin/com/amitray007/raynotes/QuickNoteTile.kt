package com.amitray007.raynotes

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

internal fun entryIntent(context: Context, action: String) =
    Intent(action).setClassName(context, "${context.packageName}.SystemEntry")
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)

internal fun pendingEntry(context: Context, code: Int, intent: Intent): PendingIntent =
    PendingIntent.getActivity(context, code, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

class QuickNoteTile : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply { state = Tile.STATE_INACTIVE; updateTile() }
    }

    @Suppress("DEPRECATION")
    override fun onClick() {
        super.onClick()
        val open = {
            val intent = entryIntent(this, "newNote")
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(pendingEntry(this, 0, intent))
            else startActivityAndCollapse(intent)
        }
        if (isLocked) unlockAndRun(open) else open()
    }
}
