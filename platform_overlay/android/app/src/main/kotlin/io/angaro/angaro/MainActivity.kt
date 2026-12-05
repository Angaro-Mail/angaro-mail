package io.angaro.angaro

// Hauptfenster der App. Zusätzlich: mailto:-Links und „E-Mail senden“ aus anderen Apps (ACTION_SENDTO/VIEW)
// → Kanal „angaro/mailto“ (lib/services/mailto_links.dart): „initial“ = Link vom Start, danach „open“.

import android.Manifest
import android.app.Dialog
import android.content.Intent
import android.content.pm.PackageManager
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.text.TextUtils
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import com.google.android.play.core.appupdate.AppUpdateManagerFactory
import com.google.android.play.core.appupdate.AppUpdateOptions
import com.google.android.play.core.install.model.AppUpdateType
import com.google.android.play.core.install.model.UpdateAvailability
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  private var channel: MethodChannel? = null
  private var pending: Map<String, Any?>? = null
  private var ready = false
  private var scanResult: MethodChannel.Result? = null
  private var scanArgs: Map<String, String> = emptyMap()
  private var scanTaking = false
  private var scanDialog: Dialog? = null
  private var cameraProvider: ProcessCameraProvider? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    pending = mailto(intent)
    channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "angaro/mailto").apply {
      setMethodCallHandler { call, result ->
        if (call.method == "initial") {
          ready = true
          result.success(pending)
          pending = null
        } else {
          result.notImplemented()
        }
      }
    }
    // Neue Version: Googles In-App-Update (lädt direkt in der App)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "angaro/update").setMethodCallHandler { call, result ->
      val manager = AppUpdateManagerFactory.create(this)
      when (call.method) {
        "check" -> manager.appUpdateInfo
          .addOnSuccessListener { info -> result.success(if (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE) info.availableVersionCode() else null) }
          .addOnFailureListener { result.success(null) }
        "start" -> manager.appUpdateInfo
          .addOnSuccessListener { info ->
            try {
              if (info.updateAvailability() == UpdateAvailability.UPDATE_AVAILABLE || info.updateAvailability() == UpdateAvailability.DEVELOPER_TRIGGERED_UPDATE_IN_PROGRESS) {
                manager.startUpdateFlowForResult(info, this, AppUpdateOptions.defaultOptions(AppUpdateType.IMMEDIATE), UPDATE_REQUEST)
              }
            } catch (e: Exception) { /* nichts */ }
            result.success(null)
          }
          .addOnFailureListener { result.success(null) }
        else -> result.notImplemented()
      }
    }
    // Standard-Mail-App: Welche App öffnet mailto:-Links? „status“ → {isDefault, label, package};
    // ohne festgelegte App (Android fragt jedes Mal) → isDefault = null. „open“ → App-Infos dieser App
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "angaro/default_mail").setMethodCallHandler { call, result ->
      when (call.method) {
        "status" -> try {
          val probe = Intent(Intent.ACTION_SENDTO, android.net.Uri.parse("mailto:"))
          val info = packageManager.resolveActivity(probe, PackageManager.MATCH_DEFAULT_ONLY)
          val pkg = info?.activityInfo?.packageName
          if (pkg == null || pkg == "android" || info.activityInfo.name.contains("ResolverActivity")) {
            result.success(mapOf("isDefault" to null))
          } else {
            result.success(mapOf(
              "isDefault" to (pkg == packageName),
              "package" to pkg,
              "label" to info.loadLabel(packageManager).toString()))
          }
        } catch (e: Exception) { result.success(mapOf("isDefault" to null)) }
        "open" -> {
          try {
            val pkg = call.argument<String>("package") ?: packageName
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$pkg")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(true)
          } catch (e: Exception) { result.success(false) }
        }
        else -> result.notImplemented()
      }
    }
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "angaro/scan_text").setMethodCallHandler { call, result ->
      if (call.method == "scan") startScan(result, listOf("title", "hint", "auto").associateWith { call.argument<String>(it) ?: "" }) else result.notImplemented()
    }
    // Gerätedaten für Fehlermeldungen (Push): Testgeräte von Google (Pre-Launch-Bericht/Test Lab) erkennen,
    // Gerät und Google-Play-Dienste angeben
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "angaro/device").setMethodCallHandler { call, result ->
      if (call.method != "info") return@setMethodCallHandler result.notImplemented()
      val testLab = try { Settings.System.getString(contentResolver, "firebase.test.lab") == "true" } catch (e: Exception) { false }
      val play = try {
        val c = Class.forName("com.google.android.gms.common.GoogleApiAvailability")
        val inst = c.getMethod("getInstance").invoke(null)
        c.getMethod("isGooglePlayServicesAvailable", android.content.Context::class.java).invoke(inst, this) as Int
      } catch (e: Throwable) { -1 }
      result.success(mapOf(
        "testLab" to testLab,
        "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
        "sdk" to Build.VERSION.SDK_INT,
        "playServices" to play,
      ))
    }
  }

  // Schreiben: E-Mail-Adresse mit der Kamera erfassen – Kamera-Streifen am unteren Rand (CameraX),
  // Texterkennung auf dem Gerät (ML Kit). Sobald eine Adresse im Streifen erkannt ist, wird sie übernommen.
  private fun startScan(result: MethodChannel.Result, args: Map<String, String>) {
    if (scanResult != null) {
      // Streifen offen → ignorieren; sonst hängengeblieben (z. B. Berechtigungsabfrage ohne Antwort) → zurücksetzen
      if (scanDialog?.isShowing == true) return result.success(null)
      finishScan(null)
    }
    scanResult = result
    scanArgs = args
    scanTaking = false
    if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
      openScanStrip()
    } else {
      requestPermissions(arrayOf(Manifest.permission.CAMERA), CAMERA_REQUEST)
    }
  }

  override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    if (requestCode != CAMERA_REQUEST) return
    if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) openScanStrip() else finishScan(null)
  }

  private fun openScanStrip() {
    val dp = resources.displayMetrics.density
    fun px(v: Float) = (v * dp).toInt()
    val accent = Color.rgb(0x62, 0x47, 0xFF)
    val green = Color.rgb(0x34, 0xD3, 0x99)

    // Kopfzeile: Symbol, Titel + Hinweis, ✕
    val iconBox = FrameLayout(this).apply {
      background = GradientDrawable().apply { cornerRadius = 10 * dp; setColor(accent) }
      addView(View(context).apply {
        background = GradientDrawable().apply { cornerRadius = 3 * dp; setStroke(px(2f), Color.WHITE) }
      }, FrameLayout.LayoutParams(px(16f), px(12f), Gravity.CENTER))
    }
    val texts = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      addView(TextView(context).apply {
        text = scanArgs["title"]; setTextColor(Color.WHITE); textSize = 16f; typeface = Typeface.DEFAULT_BOLD
        maxLines = 1; ellipsize = TextUtils.TruncateAt.END
      })
      addView(TextView(context).apply {
        text = scanArgs["hint"]; setTextColor(Color.argb(160, 255, 255, 255)); textSize = 12.5f
        maxLines = 1; ellipsize = TextUtils.TruncateAt.END
      })
    }
    val close = TextView(this).apply {
      text = "✕"; gravity = Gravity.CENTER; textSize = 14f; setTextColor(Color.argb(220, 255, 255, 255))
      background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.argb(31, 255, 255, 255)) }
      contentDescription = "✕"
      setOnClickListener { stopScan(null) }
    }
    val header = LinearLayout(this).apply {
      orientation = LinearLayout.HORIZONTAL
      gravity = Gravity.CENTER_VERTICAL
      addView(iconBox, LinearLayout.LayoutParams(px(34f), px(34f)))
      addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = px(10f); marginEnd = px(10f) })
      addView(close, LinearLayout.LayoutParams(px(30f), px(30f)))
    }

    // Kamerabild mit Rahmen
    val preview = PreviewView(this).apply {
      scaleType = PreviewView.ScaleType.FILL_CENTER
      implementationMode = PreviewView.ImplementationMode.COMPATIBLE
    }
    val frame = ScanFrameView(this)
    val cam = FrameLayout(this).apply {
      background = GradientDrawable().apply { cornerRadius = 20 * dp; setColor(Color.BLACK) }
      clipToOutline = true
      addView(preview, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
      addView(frame, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
    }

    // Fußzeile: „Wird automatisch übernommen“ bzw. grüne Pille mit der Adresse
    val footer = TextView(this).apply {
      text = scanArgs["auto"]; setTextColor(Color.argb(180, 255, 255, 255)); textSize = 13f; gravity = Gravity.CENTER
    }
    val pill = TextView(this).apply {
      setTextColor(Color.rgb(0, 70, 40)); textSize = 14f; typeface = Typeface.DEFAULT_BOLD
      maxLines = 1; ellipsize = TextUtils.TruncateAt.MIDDLE
      setPadding(px(14f), px(8f), px(14f), px(8f))
      background = GradientDrawable().apply { cornerRadius = 18 * dp; setColor(green) }
      visibility = View.GONE
    }
    val foot = FrameLayout(this).apply {
      addView(footer, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
      addView(pill, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
    }

    val sheet = LinearLayout(this).apply {
      orientation = LinearLayout.VERTICAL
      background = GradientDrawable().apply {
        cornerRadii = floatArrayOf(28 * dp, 28 * dp, 28 * dp, 28 * dp, 0f, 0f, 0f, 0f)
        setColor(Color.rgb(20, 18, 34))
      }
      setPadding(px(16f), px(10f), px(16f), px(20f))
      addView(View(context).apply {
        background = GradientDrawable().apply { cornerRadius = 3 * dp; setColor(Color.argb(64, 255, 255, 255)) }
      }, LinearLayout.LayoutParams(px(38f), px(5f)).apply { gravity = Gravity.CENTER_HORIZONTAL; bottomMargin = px(12f) })
      addView(header)
      addView(cam, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, px(150f)).apply { topMargin = px(14f) })
      addView(foot, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, px(40f)).apply { topMargin = px(10f) })
    }

    val dialog = Dialog(this)
    dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
    dialog.setContentView(sheet)
    dialog.window?.apply {
      setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
      setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
      setGravity(Gravity.BOTTOM)
      decorView.setPadding(0, 0, 0, 0)
      setDimAmount(0.25f)
    }
    dialog.setOnCancelListener { stopScan(null) }
    dialog.show()
    scanDialog = dialog

    fun found(email: String) {
      if (scanTaking) return
      scanTaking = true
      cameraProvider?.unbindAll()
      sheet.performHapticFeedback(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.VIRTUAL_KEY)
      frame.success()
      iconBox.background = GradientDrawable().apply { cornerRadius = 10 * dp; setColor(green) }
      footer.visibility = View.INVISIBLE
      pill.text = "✓ $email"
      pill.visibility = View.VISIBLE
      sheet.postDelayed({ if (scanDialog === dialog) stopScan(email) }, 700)
    }

    val future = ProcessCameraProvider.getInstance(this)
    future.addListener({
      if (scanDialog !== dialog) return@addListener
      val provider = try { future.get() } catch (e: Exception) { return@addListener stopScan(null) }
      cameraProvider = provider
      val previewCase = Preview.Builder().build().also { it.setSurfaceProvider(preview.surfaceProvider) }
      val analysis = ImageAnalysis.Builder().setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
      val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
      analysis.setAnalyzer(ContextCompat.getMainExecutor(this)) { proxy ->
        val media = proxy.image
        if (media == null || scanResult == null || scanTaking) { proxy.close(); return@setAnalyzer }
        val rot = proxy.imageInfo.rotationDegrees
        val w = (if (rot % 180 == 0) proxy.width else proxy.height).toFloat()
        val h = (if (rot % 180 == 0) proxy.height else proxy.width).toFloat()
        recognizer.process(InputImage.fromMediaImage(media, rot))
          .addOnSuccessListener { text ->
            // Rahmen (Ansicht) → Bildkoordinaten; FILL_CENTER schneidet das Bild gleichmäßig zu
            val pw = preview.width.coerceAtLeast(1).toFloat()
            val ph = preview.height.coerceAtLeast(1).toFloat()
            val scale = maxOf(pw / w, ph / h)
            val ox = (w - pw / scale) / 2
            val oy = (h - ph / scale) / 2
            val r = frame.scanRect(pw, ph)
            val slack = 8 * dp
            val left = ox + (r.left - slack) / scale
            val right = ox + (r.right + slack) / scale
            val top = oy + (r.top - slack) / scale
            val bottom = oy + (r.bottom + slack) / scale
            for (block in text.textBlocks) for (line in block.lines) {
              val box = line.boundingBox ?: continue
              if (box.exactCenterY() < top || box.exactCenterY() > bottom) continue
              if (box.exactCenterX() < left || box.exactCenterX() > right) continue
              val m = EMAIL.find(line.text.replace(Regex("\\s*@\\s*"), "@"))
              if (m != null) return@addOnSuccessListener found(m.value)
            }
          }
          .addOnCompleteListener { proxy.close() }
      }
      try {
        provider.unbindAll()
        provider.bindToLifecycle(this, CameraSelector.DEFAULT_BACK_CAMERA, previewCase, analysis)
      } catch (e: Exception) {
        stopScan(null)
      }
    }, ContextCompat.getMainExecutor(this))
  }

  private fun stopScan(text: String?) {
    cameraProvider?.unbindAll()
    cameraProvider = null
    scanDialog?.setOnCancelListener(null)
    scanDialog?.dismiss()
    scanDialog = null
    finishScan(text)
  }

  private fun finishScan(text: String?) {
    scanResult?.success(text)
    scanResult = null
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    val m = mailto(intent) ?: return
    setIntent(intent)
    if (ready) channel?.invokeMethod("open", m) else pending = m
  }

  private fun mailto(i: Intent?): Map<String, Any?>? {
    val data = i?.data ?: return null
    if (data.scheme?.lowercase() != "mailto") return null
    if (i.action != Intent.ACTION_SENDTO && i.action != Intent.ACTION_VIEW) return null
    return mapOf(
      "url" to data.toString(),
      "subject" to i.getStringExtra(Intent.EXTRA_SUBJECT),
      "body" to i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
      "to" to (i.getStringArrayExtra(Intent.EXTRA_EMAIL)?.toList() ?: emptyList<String>()),
    )
  }

  companion object {
    private const val CAMERA_REQUEST = 4711
    private const val UPDATE_REQUEST = 4712
    private val EMAIL = Regex("[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(?:\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}")
  }
}

/// Rahmen im Kamerabild des Scan-Streifens: außen abgedunkelt, Ecken, eine langsam wandernde Linie
/// (steht still, wenn Animationen in den Systemeinstellungen aus sind).
class ScanFrameView(context: Context) : View(context) {
  private val dp = resources.displayMetrics.density
  private val shade = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(102, 0, 0, 0) }
  private val corner = Paint(Paint.ANTI_ALIAS_FLAG).apply {
    style = Paint.Style.STROKE; strokeWidth = 3 * dp; strokeCap = Paint.Cap.ROUND; color = Color.WHITE
  }
  private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
  private val line = Paint(Paint.ANTI_ALIAS_FLAG)
  private var done = false
  private var t = 0.5f
  private val anim = ValueAnimator.ofFloat(0f, 1f).apply {
    duration = 1200
    repeatMode = ValueAnimator.REVERSE
    repeatCount = ValueAnimator.INFINITE
    addUpdateListener { t = it.animatedValue as Float; invalidate() }
  }

  fun scanRect(w: Float, h: Float) = RectF(18 * dp, h / 2 - 23 * dp, w - 18 * dp, h / 2 + 23 * dp)

  override fun onAttachedToWindow() {
    super.onAttachedToWindow()
    if (!done && ValueAnimator.areAnimatorsEnabled()) anim.start()
  }

  override fun onDetachedFromWindow() {
    anim.cancel()
    super.onDetachedFromWindow()
  }

  fun success() {
    done = true
    anim.cancel()
    corner.color = Color.rgb(0x34, 0xD3, 0x99)
    fill.color = Color.argb(46, 0x34, 0xD3, 0x99)
    invalidate()
  }

  override fun onDraw(canvas: Canvas) {
    super.onDraw(canvas)
    val w = width.toFloat()
    val h = height.toFloat()
    val r = scanRect(w, h)
    val rad = 12 * dp
    val outside = Path().apply {
      fillType = Path.FillType.EVEN_ODD
      addRect(0f, 0f, w, h, Path.Direction.CW)
      addRoundRect(r, rad, rad, Path.Direction.CW)
    }
    canvas.drawPath(outside, shade)
    if (done) canvas.drawRoundRect(r, rad, rad, fill)
    val l = 16 * dp
    val c = 10 * dp
    val p = Path()
    p.moveTo(r.left, r.top + l); p.lineTo(r.left, r.top + c); p.quadTo(r.left, r.top, r.left + c, r.top); p.lineTo(r.left + l, r.top)
    p.moveTo(r.right - l, r.top); p.lineTo(r.right - c, r.top); p.quadTo(r.right, r.top, r.right, r.top + c); p.lineTo(r.right, r.top + l)
    p.moveTo(r.right, r.bottom - l); p.lineTo(r.right, r.bottom - c); p.quadTo(r.right, r.bottom, r.right - c, r.bottom); p.lineTo(r.right - l, r.bottom)
    p.moveTo(r.left + l, r.bottom); p.lineTo(r.left + c, r.bottom); p.quadTo(r.left, r.bottom, r.left, r.bottom - c); p.lineTo(r.left, r.bottom - l)
    canvas.drawPath(p, corner)
    if (!done) {
      val y = r.top + 8 * dp + (r.height() - 16 * dp) * t
      val c1 = Color.rgb(0x8F, 0x7B, 0xFF)
      line.shader = LinearGradient(r.left + 10 * dp, 0f, r.right - 10 * dp, 0f,
        intArrayOf(Color.argb(0, 0x8F, 0x7B, 0xFF), c1, Color.argb(0, 0x8F, 0x7B, 0xFF)), null, Shader.TileMode.CLAMP)
      canvas.drawRect(r.left + 10 * dp, y - 1 * dp, r.right - 10 * dp, y + 1 * dp, line)
    }
  }
}
