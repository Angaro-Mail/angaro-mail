package io.angaro.angaro

// Angaro Mail – Widget „Monat“ (Android). Monatsraster mit Punkten je Termin (Farben der Kalender),
// heute golden, Sonn- und Feiertage rot; wenn das Widget hoch genug ist, darunter die nächsten Termine.
// Daten: „angaro.calendar“ (lib/services/home_widgets.dart, Feld „month“).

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

class MonthWidgetProvider : HomeWidgetProvider() {

  override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray, widgetData: SharedPreferences) {
    for (id in appWidgetIds) render(context, appWidgetManager, id, widgetData)
  }

  override fun onAppWidgetOptionsChanged(context: Context, appWidgetManager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
    super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
    render(context, appWidgetManager, appWidgetId, HomeWidgetPlugin.getData(context))
  }

  private fun id(context: Context, name: String) = context.resources.getIdentifier(name, "id", context.packageName)

  private fun key(c: Calendar) = String.format(Locale.ROOT, "%04d-%02d-%02d", c.get(Calendar.YEAR), c.get(Calendar.MONTH) + 1, c.get(Calendar.DAY_OF_MONTH))

  private fun render(context: Context, manager: AppWidgetManager, widgetId: Int, prefs: SharedPreferences) {
    val data = try { JSONObject(prefs.getString("angaro.calendar", null) ?: "{}") } catch (e: Exception) { JSONObject() }
    val dark = WidgetTheme.isDark(context, data.optString("theme", "standard"), standardDark = false)
    val style = data.optJSONObject("style")
    val pal = WidgetTheme.Palette(dark, style)
    val v = RemoteViews(context.packageName, if (dark) R.layout.widget_month_dark else R.layout.widget_month)
    WidgetTheme.tint(v, R.id.root, pal.bg)
    v.setInt(R.id.sep, "setBackgroundColor", pal.line)
    val t = data.optJSONObject("t") ?: JSONObject()
    val links = data.optJSONObject("links") ?: JSONObject()
    val locale = data.optString("locale", "").let { if (it.isEmpty()) Locale.getDefault() else Locale.forLanguageTag(it.replace('_', '-')) }
    val month = data.optJSONObject("month")
    val now = System.currentTimeMillis()

    fun fmt(pattern: String, ms: Long) = SimpleDateFormat(DateFormat.getBestDateTimePattern(locale, pattern), locale).format(Date(ms))

    // Raster: Montag vor dem Monatsersten (aus den Daten, sonst selbst berechnet)
    val today = Calendar.getInstance()
    val start = Calendar.getInstance().apply {
      if (month != null && month.optLong("start") > 0) {
        timeInMillis = month.optLong("start")
      } else {
        set(Calendar.DAY_OF_MONTH, 1)
        val back = (get(Calendar.DAY_OF_WEEK) + 5) % 7
        add(Calendar.DAY_OF_MONTH, -back)
      }
      set(Calendar.HOUR_OF_DAY, 12); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
    }
    val monthNo = month?.optInt("month", today.get(Calendar.MONTH) + 1) ?: (today.get(Calendar.MONTH) + 1)
    val yearNo = month?.optInt("year", today.get(Calendar.YEAR)) ?: today.get(Calendar.YEAR)
    val days = month?.optJSONObject("days") ?: JSONObject()
    val holidays = mutableSetOf<String>()
    month?.optJSONArray("holidays")?.let { for (i in 0 until it.length()) holidays.add(it.optString(i)) }

    val opts = manager.getAppWidgetOptions(widgetId)
    val w = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
    val h = opts.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 300)
    val compact = w < 200 || h < 220

    val titleCal = Calendar.getInstance().apply { set(yearNo, monthNo - 1, 1, 12, 0) }
    WidgetTheme.heading(context, v, R.id.title, R.id.title_img, fmt(if (compact) "MMMM" else "MMMMyyyy", titleCal.timeInMillis), 17f, pal.text, style)
    v.setViewVisibility(R.id.logo, if (compact) View.GONE else View.VISIBLE)
    v.setOnClickPendingIntent(R.id.root, HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java,
      Uri.parse(links.optString("calendar", "angaro://widget/calendar?homeWidget=1"))))

    // Wochentage, Montag zuerst
    val wd = Calendar.getInstance().apply { timeInMillis = start.timeInMillis }
    for (i in 1..7) {
      v.setTextViewText(id(context, "w$i"), fmt("EEEEE", wd.timeInMillis).uppercase(locale))
      wd.add(Calendar.DAY_OF_MONTH, 1)
    }

    // 6. Woche ausblenden, wenn sie ganz im Folgemonat liegt
    val sixth = Calendar.getInstance().apply { timeInMillis = start.timeInMillis; add(Calendar.DAY_OF_MONTH, 35) }
    v.setViewVisibility(R.id.r6, if (sixth.get(Calendar.MONTH) + 1 != monthNo) View.GONE else View.VISIBLE)

    val c = Calendar.getInstance().apply { timeInMillis = start.timeInMillis }
    for (n in 1..42) {
      val dId = id(context, "d$n")
      val pId = id(context, "p$n")
      val inMonth = c.get(Calendar.MONTH) + 1 == monthNo
      val isToday = c.get(Calendar.YEAR) == today.get(Calendar.YEAR) && c.get(Calendar.DAY_OF_YEAR) == today.get(Calendar.DAY_OF_YEAR)
      val k = key(c)
      val red = c.get(Calendar.DAY_OF_WEEK) == Calendar.SUNDAY || holidays.contains(k)
      v.setTextViewText(dId, c.get(Calendar.DAY_OF_MONTH).toString())
      v.setTextColor(dId, when {
        isToday -> Color.WHITE
        !inMonth -> pal.faint
        red -> pal.red
        else -> pal.text
      })
      v.setInt(dId, "setBackgroundResource", if (isToday) R.drawable.widget_today else 0)
      if (isToday) WidgetTheme.tint(v, dId, pal.strong)
      v.setTextViewTextSize(dId, android.util.TypedValue.COMPLEX_UNIT_SP, if (compact) 10f else 12f)
      // Punkte: bis zu 3 (kompakt: 1) in den Kalenderfarben
      val colors = days.optJSONArray(k)
      if (inMonth && colors != null && colors.length() > 0) {
        val count = if (compact) 1 else minOf(3, colors.length())
        val sb = android.text.SpannableStringBuilder()
        for (i in 0 until count) {
          val col = try { Color.parseColor(colors.optString(i)) } catch (e: Exception) { pal.muted }
          val s = sb.length
          sb.append("●")
          sb.setSpan(android.text.style.ForegroundColorSpan(col), s, sb.length, 0)
        }
        v.setTextViewText(pId, sb)
        v.setViewVisibility(pId, View.VISIBLE)
      } else {
        v.setTextViewText(pId, "")
        v.setViewVisibility(pId, View.INVISIBLE)
      }
      c.add(Calendar.DAY_OF_MONTH, 1)
    }

    // Nächste Termine (nur wenn genug Platz)
    val showEvents = !compact && h >= 300
    v.setViewVisibility(R.id.events, if (showEvents) View.VISIBLE else View.GONE)
    if (showEvents) {
      val time = DateFormat.getTimeFormat(context)
      val arr = data.optJSONArray("events")
      val list = mutableListOf<JSONObject>()
      if (arr != null) for (i in 0 until arr.length()) {
        val o = arr.optJSONObject(i) ?: continue
        if (o.optLong("end") > now) list.add(o)
        if (list.size == 2) break
      }
      val tomorrow0 = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, 0); set(Calendar.MINUTE, 0); set(Calendar.SECOND, 0); set(Calendar.MILLISECOND, 0)
        add(Calendar.DAY_OF_MONTH, 1)
      }.timeInMillis
      for ((i, base) in listOf("ev1", "ev2").withIndex()) {
        val o = list.getOrNull(i)
        v.setViewVisibility(id(context, base), if (o == null) View.GONE else View.VISIBLE)
        if (o == null) continue
        val st = o.optLong("start")
        val allDay = o.optBoolean("allDay")
        val day = when {
          st < tomorrow0 -> t.optString("today")
          st < tomorrow0 + 86_400_000L -> t.optString("tomorrow")
          else -> fmt("EEEdMMM", st)
        }
        val whenText = if (allDay) t.optString("allDay") else "${time.format(Date(st))} – ${time.format(Date(o.optLong("end")))}"
        v.setInt(id(context, "${base}_bar"), "setBackgroundColor", try { Color.parseColor(o.optString("color")) } catch (e: Exception) { pal.muted })
        v.setTextViewText(id(context, "${base}_title"), o.optString("title"))
        v.setTextViewText(id(context, "${base}_when"), "$day · $whenText")
        val mins = ((st - now) / 60_000L).toInt()
        v.setTextViewText(id(context, "${base}_soon"), when {
          i > 0 || allDay -> ""
          mins <= 0 -> t.optString("now")
          mins < 120 -> t.optString("inMin").replace("{n}", mins.toString())
          else -> ""
        })
      }
      v.setViewVisibility(R.id.none, if (list.isEmpty()) View.VISIBLE else View.GONE)
      v.setTextViewText(R.id.none, t.optString("none", "–"))
    }
    manager.updateAppWidget(widgetId, v)
  }
}
