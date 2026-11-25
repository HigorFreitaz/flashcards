package com.mikrolabs.lume

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

class LumeCardWidgetProvider : HomeWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.lume_card_widget).apply {
                val pendingIntent = HomeWidgetLaunchIntent.getActivity(
                    context,
                    MainActivity::class.java,
                    Uri.parse("lume://study")
                )
                setOnClickPendingIntent(R.id.widget_container, pendingIntent)
                setOnClickPendingIntent(R.id.btn_study, pendingIntent)

                val streak = widgetData.getInt("streak", 0)
                val dueCount = widgetData.getInt("due_count", 0)
                val cardQuestion = widgetData.getString("card_question", null)
                val deckName = widgetData.getString("deck_name", null)

                setTextViewText(R.id.txt_streak, "🔥 $streak")

                if (dueCount > 0 && !cardQuestion.isNullOrEmpty()) {
                    setTextViewText(R.id.txt_deck_name, (deckName ?: "Lume").uppercase())
                    setTextViewText(R.id.txt_card_question, cardQuestion)
                    setTextViewText(R.id.txt_due_info, "📚 $dueCount para hoje")
                    setTextViewText(R.id.btn_study, "PRATICAR")
                } else {
                    setTextViewText(R.id.txt_deck_name, "META DIÁRIA")
                    setTextViewText(R.id.txt_card_question, "Tudo revisado por hoje! 🎉")
                    setTextViewText(R.id.txt_due_info, "Ofensiva mantida!")
                    setTextViewText(R.id.btn_study, "REVER")
                }
            }

            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
