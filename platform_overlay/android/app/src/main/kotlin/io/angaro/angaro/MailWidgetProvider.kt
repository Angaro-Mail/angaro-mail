package io.angaro.angaro

// Angaro Mail – Widget „Posteingang“ (Android). Daten schreibt die App (lib/services/home_widgets.dart)
// als JSON unter „angaro.mail“; das Widget liest nur. Klein: Zahl der ungelesenen Mails, größer: Liste.

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject

class MailWidgetProvider : HomeWidgetProvider() {

  override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
    for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
  }

  override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
    super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
    render(context, appWidgetManager, appWidgetId, HomeWidgetPlugin.getData(context))
  }

  private fun open(context: Context, url: String?) =
    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse(url ?: "angaro://widget/inbox?homeWidget=1"))

  private fun render(context: Context, manager: AppWidgetManager, id: Int, prefs: SharedPreferences) {
    val data = try { JSONObject(prefs.getString("angaro.mail", null) ?: "{}") } catch (e: Exception) { JSONObject() }
    val dark = WidgetTheme.isDark(context, data.optString("theme", "standard"), standardDark = true)
    val v = RemoteViews(context.packageName, if (dark) R.layout.widget_mail else R.layout.widget_mail_light)
    val style = data.optJSONObject("style")
    val pal = WidgetTheme.Palette(dark, style)
    WidgetTheme.tint(v, R.id.root, pal.bg)
    v.setTextColor(R.id.header, pal.accent)
    val t = data.optJSONObject("t") ?: JSONObject()
    val links = data.optJSONObject("links") ?: JSONObject()
    val unread = data.optInt("unread", 0)
    val warn = data.optInt("warn", 0)
    val hide = data.optBoolean("hide", false)
    val items = data.optJSONArray("items")

    val opts = manager.getAppWidgetOptions(id)
    val w = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
    val h = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 120)
    val small = w < 200 || hide
    val rows = if (h >= 300) 5 else if (h >= 200) 3 else 2

    v.setOnClickPendingIntent(R.id.root, open(context, links.optString("inbox", null)))
    v.setOnClickPendingIntent(R.id.compose, open(context, links.optString("compose", null)))
    v.setViewVisibility(R.id.compose, if (w < 200) View.GONE else View.VISIBLE)

    if (small) {
      v.setTextViewText(R.id.header, (t.optString("inbox", "Angaro Mail")).uppercase())
      v.setViewVisibility(R.id.small_block, View.VISIBLE)
      v.setViewVisibility(R.id.list_block, View.GONE)
      WidgetTheme.heading(context, v, R.id.count, R.id.count_img, unread.toString(), 44f, pal.text, style)
      v.setTextViewText(R.id.count_label, if (hide && w >= 200) "${t.optString("unread")} · ${t.optString("hidden")}" else t.optString("unread"))
    } else {
      v.setTextViewText(R.id.header, "${t.optString("all")} · ${t.optString("new")}".uppercase())
      v.setViewVisibility(R.id.small_block, View.GONE)
      v.setViewVisibility(R.id.list_block, View.VISIBLE)
      val ids = listOf(
        intArrayOf(R.id.row1, R.id.row1_dot, R.id.row1_from, R.id.row1_chip, R.id.row1_time, R.id.row1_subject),
        intArrayOf(R.id.row2, R.id.row2_dot, R.id.row2_from, R.id.row2_chip, R.id.row2_time, R.id.row2_subject),
        intArrayOf(R.id.row3, R.id.row3_dot, R.id.row3_from, R.id.row3_chip, R.id.row3_time, R.id.row3_subject),
        intArrayOf(R.id.row4, R.id.row4_dot, R.id.row4_from, R.id.row4_chip, R.id.row4_time, R.id.row4_subject),
        intArrayOf(R.id.row5, R.id.row5_dot, R.id.row5_from, R.id.row5_chip, R.id.row5_time, R.id.row5_subject),
      )
      for ((i, r) in ids.withIndex()) {
        val m = if (i < rows && items != null && i < items.length()) items.optJSONObject(i) else null
        if (m == null) {
          v.setViewVisibility(r[0], View.GONE)
          continue
        }
        v.setViewVisibility(r[0], View.VISIBLE)
        v.setViewVisibility(r[1], if (m.optBoolean("unread")) View.VISIBLE else View.GONE)
        v.setInt(r[1], "setColorFilter", pal.accent)
        v.setTextViewText(r[2], m.optString("from"))
        v.setViewVisibility(r[3], if (m.optBoolean("danger")) View.VISIBLE else View.GONE)
        v.setTextViewText(r[3], "⛨ " + t.optString("caution"))
        v.setTextViewText(r[4], m.optString("time"))
        v.setTextViewText(r[5], m.optString("subject"))
        v.setOnClickPendingIntent(r[0], open(context, m.optString("url", null)))
      }
      v.setViewVisibility(R.id.empty, if (items == null || items.length() == 0) View.VISIBLE else View.GONE)
      v.setTextViewText(R.id.empty, t.optString("empty"))
    }
    v.setViewVisibility(R.id.warn, if (warn > 0) View.VISIBLE else View.GONE)
    v.setTextViewText(R.id.warn, "⚠ " + t.optString("warn"))
    manager.updateAppWidget(id, v)
  }
}
