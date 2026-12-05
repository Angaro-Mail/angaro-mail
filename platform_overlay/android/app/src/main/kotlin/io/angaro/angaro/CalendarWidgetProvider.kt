package io.angaro.angaro

// Angaro Mail – Widget „Kalender“ (Android). Daten schreibt die App (lib/services/home_widgets.dart)
// als JSON unter „angaro.calendar“ (Termine der nächsten 7 Tage). Klein: Tag + nächster Termin,
// größer: Termine nach Tagen und „Neuer Termin“.

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

class CalendarWidgetProvider : HomeWidgetProvider() {

  override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
    for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
  }

  override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
    super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
    render(context, appWidgetManager, appWidgetId, HomeWidgetPlugin.getData(context))
  }

  private data class Ev(val title: String, val start: Long, val end: Long, val allDay: Boolean, val color: Int)

  private fun open(context: Context, url: String?) =
    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse(url ?: "angaro://widget/calendar?homeWidget=1"))

  private fun dayStart(ms: Long): Long = Calendar.getInstance().apply {
    timeInMillis = ms
    set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
  }.timeInMillis

  private fun render(context: Context, manager: AppWidgetManager, id: Int, prefs: SharedPreferences) {
    val data = try { JSONObject(prefs.getString("angaro.calendar", null) ?: "{}") } catch (e: Exception) { JSONObject() }
    val dark = WidgetTheme.isDark(context, data.optString("theme", "standard"), standardDark = false)
    val style = data.optJSONObject("style")
    val pal = WidgetTheme.Palette(dark, style)
    val v = RemoteViews(context.packageName, if (dark) R.layout.widget_calendar_dark else R.layout.widget_calendar)
    WidgetTheme.tint(v, R.id.root, pal.bg)
    WidgetTheme.tint(v, R.id.new_event, pal.strong)
    v.setTextColor(R.id.header, pal.accent)
    val t = data.optJSONObject("t") ?: JSONObject()
    val links = data.optJSONObject("links") ?: JSONObject()
    val locale = data.optString("locale", "").let { if (it.isEmpty()) Locale.getDefault() else Locale.forLanguageTag(it.replace('_', '-')) }
    val now = System.currentTimeMillis()
    val arr = data.optJSONArray("events")
    val events = mutableListOf<Ev>()
    if (arr != null) for (i in 0 until arr.length()) {
      val o = arr.optJSONObject(i) ?: continue
      val e = Ev(o.optString("title"), o.optLong("start"), o.optLong("end"), o.optBoolean("allDay"),
        try { Color.parseColor(o.optString("color", "#3a7bd5")) } catch (x: Exception) { Color.parseColor("#3a7bd5") })
      if (e.end > now) events.add(e)
    }
    val today0 = dayStart(now)
    val tomorrow0 = today0 + 86_400_000L
    val today = events.filter { it.start < tomorrow0 }

    val time = DateFormat.getTimeFormat(context)
    fun fmt(pattern: String, ms: Long) = SimpleDateFormat(DateFormat.getBestDateTimePattern(locale, pattern), locale).format(Date(ms))
    fun whenText(e: Ev) = if (e.allDay) t.optString("allDay") else "${time.format(Date(e.start))} – ${time.format(Date(e.end))}"
    fun relative(e: Ev): String {
      if (e.allDay) return t.optString("allDay")
      val mins = ((e.start - now) / 60_000L).toInt()
      return when {
        mins <= 0 -> t.optString("now")
        mins < 120 -> "${time.format(Date(e.start))} · " + t.optString("inMin").replace("{n}", mins.toString())
        e.start >= tomorrow0 -> "${fmt("EEE", e.start)} ${time.format(Date(e.start))}"
        else -> time.format(Date(e.start))
      }
    }
    fun dayLabel(ms: Long): String = when {
      ms < tomorrow0 -> "${t.optString("today")} · ${fmt("EEEdMMM", ms)}"
      ms < tomorrow0 + 86_400_000L -> "${t.optString("tomorrow")} · ${fmt("EEEdMMM", ms)}"
      else -> fmt("EEEEdMMM", ms)
    }.uppercase(locale)

    val opts = manager.getAppWidgetOptions(id)
    val w = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
    val h = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 120)
    val small = w < 200
    val large = !small && h >= 280
    val maxRows = if (small) 1 else if (large) 6 else 2

    v.setTextViewText(R.id.weekday, fmt("EEEE", now).uppercase(locale))
    WidgetTheme.heading(context, v, R.id.daynum, R.id.daynum_img, fmt("d", now), 40f, pal.text, style)
    v.setOnClickPendingIntent(R.id.root, open(context, links.optString("calendar", null)))
    v.setOnClickPendingIntent(R.id.plus, open(context, links.optString("newEvent", null)))
    v.setOnClickPendingIntent(R.id.new_event, open(context, links.optString("newEvent", null)))
    v.setViewVisibility(R.id.plus, if (small) View.GONE else View.VISIBLE)
    v.setViewVisibility(R.id.new_event, if (large) View.VISIBLE else View.GONE)
    v.setTextViewText(R.id.new_event, t.optString("newEvent"))

    val header = when {
      small -> ""
      large -> t.optString("week")
      today.isEmpty() -> t.optString("next")
      today.size == 1 -> "${t.optString("today")} · ${t.optString("oneEvent")}"
      else -> "${t.optString("today")} · " + t.optString("events").replace("{n}", today.size.toString())
    }
    v.setTextViewText(R.id.header, header.uppercase(locale))
    v.setViewVisibility(R.id.header, if (header.isEmpty()) View.GONE else View.VISIBLE)

    val list = if (large || today.isEmpty()) events.take(maxRows) else today.take(maxRows)
    val rows = listOf(
      intArrayOf(R.id.day1, R.id.ev1, R.id.ev1_bar, R.id.ev1_title, R.id.ev1_when),
      intArrayOf(R.id.day2, R.id.ev2, R.id.ev2_bar, R.id.ev2_title, R.id.ev2_when),
      intArrayOf(R.id.day3, R.id.ev3, R.id.ev3_bar, R.id.ev3_title, R.id.ev3_when),
      intArrayOf(R.id.day4, R.id.ev4, R.id.ev4_bar, R.id.ev4_title, R.id.ev4_when),
      intArrayOf(R.id.day5, R.id.ev5, R.id.ev5_bar, R.id.ev5_title, R.id.ev5_when),
      intArrayOf(R.id.day6, R.id.ev6, R.id.ev6_bar, R.id.ev6_title, R.id.ev6_when),
    )
    var lastDay = -1L
    for ((i, r) in rows.withIndex()) {
      val e = list.getOrNull(i)
      if (e == null) {
        v.setViewVisibility(r[0], View.GONE)
        v.setViewVisibility(r[1], View.GONE)
        continue
      }
      val d = dayStart(maxOf(e.start, now))
      val showDay = large && d != lastDay
      lastDay = d
      v.setViewVisibility(r[0], if (showDay) View.VISIBLE else View.GONE)
      v.setTextViewText(r[0], dayLabel(d))
      v.setTextColor(r[0], if (d == today0) pal.red else pal.muted)
      v.setViewVisibility(r[1], View.VISIBLE)
      v.setInt(r[2], "setBackgroundColor", e.color)
      v.setTextViewText(r[3], e.title)
      v.setTextViewText(r[4], when {
        small -> relative(e)
        !large && today.isEmpty() -> "${fmt("EEEdMMM", e.start)} · ${whenText(e)}"
        else -> whenText(e)
      })
    }
    v.setViewVisibility(R.id.none, if (list.isEmpty()) View.VISIBLE else View.GONE)
    v.setTextViewText(R.id.none, t.optString("none", "–"))
    val rest = if (large) 0 else (if (today.isEmpty()) 0 else today.size - list.size)
    v.setViewVisibility(R.id.more, if (rest > 0) View.VISIBLE else View.GONE)
    v.setTextViewText(R.id.more, t.optString("more").replace("{n}", rest.toString()))
    manager.updateAppWidget(id, v)
  }
}
