package io.angaro.angaro

// Design der Angaro-Widgets (Einstellungen → Datenschutz → Widget-Design): standard, light, dark, system.
// „standard“ = Mail dunkel, Kalender/Monat hell; „system“ folgt dem Dunkelmodus des Geräts.
// Farben und Überschrift-Schrift kommen aus Einstellungen → Design der App („style“ im JSON-Paket).

import android.content.Context
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import android.util.TypedValue
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject

object WidgetTheme {
  fun isDark(context: Context, theme: String?, standardDark: Boolean): Boolean = when (theme) {
    "light" -> false
    "dark" -> true
    "system" -> (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES
    else -> standardDark
  }

  private fun color(s: JSONObject?, key: String, fallback: String): Int =
    try { Color.parseColor(s?.optString(key, "")?.ifEmpty { null } ?: fallback) } catch (e: Exception) { Color.parseColor(fallback) }

  /// Farben für Texte und Flächen, die im Code gesetzt werden
  class Palette(dark: Boolean, style: JSONObject? = null) {
    val text = Color.parseColor(if (dark) "#FFFFFF" else "#16133A")
    val muted = Color.parseColor(if (dark) "#CBC7EA" else "#5B6080")
    val faint = Color.parseColor(if (dark) "#59FFFFFF" else "#BDB8D8")
    val red = Color.parseColor(if (dark) "#FF8A75" else "#C2412D")
    val bg = if (dark) color(style, "bgDark", "#16133A") else color(style, "bgLight", "#F6F4FF")
    /// Akzent als Schriftfarbe auf dem Hintergrund
    val accent = if (dark) color(style, "accentDark", "#A497FF") else color(style, "accent", "#6247FF")
    /// Flächen mit weißer Schrift (Heute-Kreis, Schaltfläche)
    val strong = color(style, "accent", "#6247FF")
    val line = if (dark) Color.parseColor("#33FFFFFF") else color(style, "lineLight", "#E6E2F7")
  }

  /// Fläche einfärben (Form bleibt): ab Android 12, darunter bleibt die Standardfarbe
  fun tint(v: RemoteViews, id: Int, color: Int) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) v.setColorStateList(id, "setBackgroundTintList", ColorStateList.valueOf(color))
  }

  private val fonts = HashMap<String, Typeface?>()

  private fun font(context: Context, file: String): Typeface? = fonts.getOrPut(file) {
    try { Typeface.createFromAsset(context.assets, "flutter_assets/$file") } catch (e: Exception) { null }
  }

  /// Überschrift in der Schrift der App: als Bild (Widgets können keine eigenen Schriften setzen).
  /// Ohne Schrift im Paket (ältere App) bleibt der Text in [textId] mit der Systemschrift.
  fun heading(context: Context, v: RemoteViews, textId: Int, imgId: Int, text: String, sizeSp: Float, color: Int, style: JSONObject?) {
    v.setTextViewText(textId, text)
    v.setTextColor(textId, color)
    val file = style?.optString("fontFile", "")?.ifEmpty { null }
    val tf = file?.let { font(context, it) }
    if (tf == null || text.isEmpty()) {
      v.setViewVisibility(textId, View.VISIBLE)
      v.setViewVisibility(imgId, View.GONE)
      return
    }
    val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG).apply {
      typeface = tf
      this.color = color
      textSize = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, sizeSp, context.resources.displayMetrics)
    }
    val fm = paint.fontMetrics
    val w = maxOf(1, Math.ceil(paint.measureText(text).toDouble()).toInt() + 2)
    val h = maxOf(1, Math.ceil((fm.descent - fm.ascent).toDouble()).toInt())
    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    Canvas(bmp).drawText(text, 1f, -fm.ascent, paint)
    v.setImageViewBitmap(imgId, bmp)
    v.setContentDescription(imgId, text)
    v.setViewVisibility(imgId, View.VISIBLE)
    v.setViewVisibility(textId, View.GONE)
  }
}
