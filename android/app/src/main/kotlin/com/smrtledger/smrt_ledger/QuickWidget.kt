package com.smrtledger.smrt_ledger

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Three buttons on the home screen. It shows no amounts: outside the encrypted file nothing may hold them. */
class QuickWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(context.packageName, R.layout.quick_widget)
        for ((button, task) in listOf(R.id.widget_gave to "gave", R.id.widget_got to "got", R.id.widget_expense to "expense")) {
            val open = Intent(context, MainActivity::class.java)
                .setAction(MainActivity.TASK + task)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            views.setOnClickPendingIntent(button, PendingIntent.getActivity(context, 0, open, PendingIntent.FLAG_IMMUTABLE))
        }
        ids.forEach { manager.updateAppWidget(it, views) }
    }
}
