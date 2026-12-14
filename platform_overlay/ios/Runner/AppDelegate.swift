import ActivityKit
import EventKit
import Flutter
import UIKit
import Vision
import VisionKit
import WatchConnectivity
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Benachrichtigungen auch im Vordergrund an die App weiterreichen.
    UNUserNotificationCenter.current().delegate = self

    // Gesperrter Bildschirm: statt Absender und Betreff nur „Neue E-Mail“ (Vorschau „Wenn entsperrt“)
    Self.registerMailCategory()

    // Hintergrund-Abruf (BGTaskScheduler) – muss vor Ende des Starts registriert sein.
    WorkmanagerPlugin.registerLaunchHandlers()
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      // Plugins (Keychain, Notifications, Pfade) auch im Hintergrund-Isolate verfügbar machen.
      GeneratedPluginRegistrant.register(with: registry)
    }
    // iOS entscheidet selbst über den Zeitpunkt; frühestens alle 15 Minuten.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "io.angaro.angaro.sync",
      earliestBeginInSeconds: NSNumber(value: 15 * 60)
    )

    // Dynamic Island gibt es nicht mehr: noch laufende Aktivität aus früheren Versionen beenden
    LiveActivityCleanup.endAll()

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Plugins können die Kategorien beim Start ersetzen – beim Aktivieren wieder ergänzen
  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    Self.registerMailCategory()
  }

  static func registerMailCategory() {
    let center = UNUserNotificationCenter.current()
    center.getNotificationCategories { existing in
      var all = existing.filter { $0.identifier != "angaro.mail" }
      all.insert(UNNotificationCategory(
        identifier: "angaro.mail", actions: [], intentIdentifiers: [],
        hiddenPreviewsBodyPlaceholder: newMailText, options: []))
      center.setNotificationCategories(all)
    }
  }

  /// „Neue E-Mail“ in der Sprache des Geräts (gleiche Texte wie der Push-Dienst)
  static var newMailText: String {
    let texts = [
      "de": "Neue E-Mail", "en": "New email", "it": "Nuova email", "fr": "Nouvel e-mail", "es": "Nuevo correo",
      "pt": "Novo e-mail", "nl": "Nieuwe e-mail", "pl": "Nowa wiadomość", "tr": "Yeni e-posta", "uk": "Новий лист",
      "cs": "Nový e-mail", "sv": "Nytt mejl", "da": "Ny e-mail",
    ]
    let lang = String((Locale.preferredLanguages.first ?? "en").prefix(2))
    return texts[lang] ?? texts["en"]!
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroPushTap") {
      let channel = FlutterMethodChannel(name: "angaro/push_tap", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        // Beim Start: zuletzt angetippte Push-Meldung abholen (und vergessen)
        if call.method == "initial" {
          let d = UserDefaults.standard
          result(d.dictionary(forKey: Self.tapKey))
          d.removeObject(forKey: Self.tapKey)
        } else if call.method == "apnsRegister" {
          // Push direkt über Apple (ohne Firebase): Erlaubnis holen, dann APNs-Token abfragen
          Self.apnsRegister(result)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
      Self.tapChannel = channel
    }
    // mailto:-Links (Angaro als Standard-Mail-App) → neue Mail
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroMailto") {
      MailtoPlugin.register(with: registrar)
    }
    // Apple Watch: dieselben Pakete wie für die Widgets an die Uhr weiterreichen
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroWatch") {
      let channel = FlutterMethodChannel(name: "angaro/watch", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "update", let args = call.arguments as? [String: Any],
              let key = args["key"] as? String, let value = args["value"] as? String else { return result(FlutterMethodNotImplemented) }
        WatchBridge.shared.update(key: key, value: value)
        result(nil)
      }
    }
    // Schreiben: E-Mail-Adresse mit der Kamera erfassen (Live Text, sonst Foto + Texterkennung) – alles auf dem Gerät
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroScanText") {
      FlutterMethodChannel(name: "angaro/scan_text", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "scan" else { return result(FlutterMethodNotImplemented) }
          ScanTextBridge.shared.scan(call.arguments as? [String: Any], result)
        }
    }
    // Standard-Mail-App: iOS verrät nicht, ob Angaro Standard ist (Apple prüft nur Browser) –
    // „open“ springt in Einstellungen → Apps → Standard-Apps (ab iOS 18.3), sonst zu den Angaro-Einstellungen
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroDefaultMail") {
      FlutterMethodChannel(name: "angaro/default_mail", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in
          guard call.method == "open" else { return result(FlutterMethodNotImplemented) }
          var target = UIApplication.openSettingsURLString
          if #available(iOS 18.3, *) { target = UIApplication.openDefaultApplicationsSettingsURLString }
          guard let url = URL(string: target) else { return result(false) }
          UIApplication.shared.open(url) { ok in result(ok) }
        }
    }
    // Apple Erinnerungen (Erweiterung „Erinnerungen“)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroReminders") {
      FlutterMethodChannel(name: "angaro/reminders", binaryMessenger: registrar.messenger())
        .setMethodCallHandler { call, result in AngaroReminders.handle(call, result) }
    }
    // Goldenes App-Symbol (Angaro Pro): name = "AppIconGold" oder nil (normales Symbol)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AngaroAppIcon") {
      let channel = FlutterMethodChannel(name: "angaro/app_icon", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "set" else { return result(FlutterMethodNotImplemented) }
        let name = (call.arguments as? [String: Any])?["name"] as? String
        let app = UIApplication.shared
        // Nur bei echtem Wechsel – iOS zeigt dabei jedes Mal einen Hinweis
        // Ohne zusätzliche Symbole in dieser App-Version nicht still „erfolgreich“ melden
        guard app.supportsAlternateIcons else {
          return result(FlutterError(code: "icon", message: "Zusätzliche App-Symbole fehlen in dieser App-Version", details: nil))
        }
        guard app.alternateIconName != name else { return result(true) }
        app.setAlternateIconName(name) { error in
          if let error = error { result(FlutterError(code: "icon", message: error.localizedDescription, details: nil)) } else { result(true) }
        }
      }
    }
  }

  // Angetippte Push-Meldung (Mail): selbst an Dart melden – unabhängig davon, ob das
  // Firebase-Plugin den Tipp bekommt (UIScene-Start, Plugins noch nicht registriert).
  static var tapChannel: FlutterMethodChannel?
  static let tapKey = "angaro.tappedPush"

  // MARK: Push direkt über Apple (APNs) – ohne Firebase

  private static var apnsPending: [FlutterResult] = []
  private static var apnsToken: String?
  /// Direkter Weg aktiv: Firebase ist dann nicht gestartet und darf das Token nicht bekommen (würde abstürzen)
  private static var directMode = false

  static func apnsRegister(_ result: @escaping FlutterResult) {
    directMode = true
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      DispatchQueue.main.async {
        guard granted else { return result(["status": "denied"]) }
        apnsPending.append(result)
        UIApplication.shared.registerForRemoteNotifications()
        // Kommt kein Token (kein Netz, Apple nicht erreichbar): nach 20 s ohne Token antworten
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { finishApns(["status": "failed", "error": "Zeitüberschreitung"]) }
      }
    }
  }

  private static func finishApns(_ value: [String: String]) {
    let waiting = apnsPending
    apnsPending = []
    for r in waiting { r(value) }
  }

  /// Xcode-Builds (Entwicklung) nutzen Apples Test-Server, TestFlight und App Store den echten
  static var apsEnvironment: String {
    guard let path = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
          let data = FileManager.default.contents(atPath: path),
          let text = String(data: data, encoding: .isoLatin1) else { return "prod" }
    let compact = text.replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
    return compact.contains("<key>aps-environment</key><string>development</string>") ? "dev" : "prod"
  }

  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
    Self.apnsToken = hex
    Self.finishApns(["token": hex, "env": Self.apsEnvironment])
    if !Self.directMode { super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken) }
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    Self.finishApns(["status": "failed", "error": error.localizedDescription])
    if !Self.directMode { super.application(application, didFailToRegisterForRemoteNotificationsWithError: error) }
  }

  /// Direkt von Apple (nicht über Firebase): hat eigene Schlüssel „k“/„n“, aber keine Firebase-Kennung
  private static func isDirect(_ info: [AnyHashable: Any]) -> Bool {
    info["gcm.message_id"] == nil && info["k"] is String
  }

  private static func forward(_ info: [AnyHashable: Any]) {
    var data: [String: String] = [:]
    for key in ["k", "n"] { if let v = info[key] as? String { data[key] = v } }
    tapChannel?.invokeMethod("message", arguments: data)
  }

  // App offen: Meldung trotzdem zeigen (Extension hat sie schon entschlüsselt) und der App Bescheid geben
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    let info = notification.request.content.userInfo
    if Self.isDirect(info) {
      Self.forward(info)
      completionHandler([.banner, .list, .sound, .badge])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  // Stiller Push (zurückziehen, Abgleich, Safety Check) direkt von Apple
  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    if Self.isDirect(userInfo) {
      Self.forward(userInfo)
      // der App kurz Zeit geben (z. B. Meldungen zurückziehen), dann fertig melden
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { completionHandler(.newData) }
      return
    }
    super.application(application, didReceiveRemoteNotification: userInfo, fetchCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let info = response.notification.request.content.userInfo
    if (info["k"] as? String) == "mail", let n = info["n"] as? String {
      let data: [String: Any] = ["k": "mail", "n": n, "t": Date().timeIntervalSince1970]
      if let channel = Self.tapChannel {
        channel.invokeMethod("tap", arguments: data)
      } else {
        UserDefaults.standard.set(data, forKey: Self.tapKey)
      }
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }
}

/// E-Mail-Adressen mit der Kamera erfassen: eigener Streifen am unteren Rand (Kopfzeile, Kamerabild mit Rahmen),
/// sobald eine Adresse im Rahmen erkannt ist, wird sie übernommen. Ohne Live Text: Foto + Vision. Nichts verlässt das Gerät.
final class ScanTextBridge: NSObject, DataScannerViewControllerDelegate, UIAdaptivePresentationControllerDelegate,
  UIImagePickerControllerDelegate, UINavigationControllerDelegate {
  static let shared = ScanTextBridge()
  private var result: FlutterResult?
  private weak var sheet: ScanSheetController?
  private weak var picker: UIImagePickerController?
  private var taking = false

  func scan(_ args: [String: Any]?, _ result: @escaping FlutterResult) {
    if self.result != nil {
      // Läuft wirklich noch → ignorieren; sonst hängengeblieben (Fenster nie erschienen) → zurücksetzen
      if sheet?.presentingViewController != nil || picker?.presentingViewController != nil { return result(nil) }
      finish(nil)
    }
    self.result = result
    taking = false
    Self.topController()?.view.window?.endEditing(true)
    present(args ?? [:], attempt: 0)
  }

  /// Erst zeigen, wenn nichts mehr ein- oder ausgeblendet wird (Tastatur, Dialog) – sonst verwirft iOS das Fenster still
  private func present(_ args: [String: Any], attempt: Int) {
    guard result != nil else { return }
    guard let top = Self.topController(), !top.isBeingDismissed, !top.isBeingPresented, top.transitionCoordinator == nil else {
      if attempt < 12 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.present(args, attempt: attempt + 1) }
      } else {
        finish(nil)
      }
      return
    }
    if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
      let scanner = DataScannerViewController(
        recognizedDataTypes: [.text(textContentType: .emailAddress)], qualityLevel: .accurate,
        recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: false)
      scanner.delegate = self
      let vc = ScanSheetController(
        scanner: scanner,
        title: args["title"] as? String ?? "",
        hint: args["hint"] as? String ?? "",
        auto: args["auto"] as? String ?? "")
      vc.onClose = { [weak self] in self?.cancel() }
      sheet = vc
      vc.modalPresentationStyle = .pageSheet
      if let s = vc.sheetPresentationController {
        let strip = UISheetPresentationController.Detent.Identifier("angaro.scan")
        s.detents = [.custom(identifier: strip) { _ in 292 }]
        s.largestUndimmedDetentIdentifier = strip
        s.prefersGrabberVisible = true
        s.preferredCornerRadius = 28
      }
      vc.presentationController?.delegate = self
      top.present(vc, animated: true) { self.start(scanner, attempt: 0) }
      // Nicht erschienen (iOS hat das Zeigen verworfen) → nochmals versuchen
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
        guard self.result != nil, self.sheet === vc, vc.presentingViewController == nil else { return }
        if attempt < 12 { self.present(args, attempt: attempt + 1) } else { self.finish(nil) }
      }
    } else if UIImagePickerController.isSourceTypeAvailable(.camera) {
      let p = UIImagePickerController()
      p.sourceType = .camera
      p.delegate = self
      picker = p
      top.present(p, animated: true)
    } else {
      finish(nil)
    }
  }

  /// Kamera kann kurz belegt sein (z. B. gleich nach dem Schließen) → ein paar Mal nachfassen
  private func start(_ scanner: DataScannerViewController, attempt: Int) {
    do {
      try scanner.startScanning()
    } catch {
      if attempt < 6 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.start(scanner, attempt: attempt + 1) }
      } else {
        sheet?.dismiss(animated: true)
        finish(nil)
      }
    }
  }

  // Blatt nach unten gewischt
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    sheet?.scanner.stopScanning()
    finish(nil)
  }

  // Erkannt: sofort übernehmen, ohne Tippen
  func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
    take(dataScanner, addedItems)
  }

  func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
    take(dataScanner, [item])
  }

  private func take(_ dataScanner: DataScannerViewController, _ items: [RecognizedItem]) {
    guard result != nil, !taking else { return }
    for item in items {
      guard case .text(let t) = item, t.transcript.contains("@") else { continue }
      taking = true
      dataScanner.stopScanning()
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      let text = t.transcript
      sheet?.success(text.trimmingCharacters(in: .whitespacesAndNewlines))
      // kurz grün zeigen, dann schließen
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        self.sheet?.dismiss(animated: true)
        self.finish(text)
      }
      return
    }
  }

  private func cancel() {
    sheet?.scanner.stopScanning()
    sheet?.dismiss(animated: true)
    finish(nil)
  }

  private func finish(_ text: String?) {
    result?(text)
    result = nil
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    picker.dismiss(animated: true)
    finish(nil)
  }

  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    picker.dismiss(animated: true)
    guard let image = info[.originalImage] as? UIImage, let cg = image.cgImage else { return finish(nil) }
    let request = VNRecognizeTextRequest { [weak self] req, _ in
      let lines = (req.results as? [VNRecognizedTextObservation])?.compactMap { $0.topCandidates(1).first?.string } ?? []
      DispatchQueue.main.async { self?.finish(lines.joined(separator: "\n")) }
    }
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    let orientation = Self.orientation(image.imageOrientation)
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        try VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:]).perform([request])
      } catch {
        DispatchQueue.main.async { self.finish(nil) }
      }
    }
  }

  private static func orientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
    switch o {
    case .up: return .up
    case .down: return .down
    case .left: return .left
    case .right: return .right
    case .upMirrored: return .upMirrored
    case .downMirrored: return .downMirrored
    case .leftMirrored: return .leftMirrored
    case .rightMirrored: return .rightMirrored
    @unknown default: return .up
    }
  }

  static func topController() -> UIViewController? {
    // Fenster der App (nicht Tastatur- oder Systemfenster), dann das oberste nicht gerade verschwindende Fenster darauf
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
      .filter { !$0.isHidden && $0.windowLevel == .normal && $0.rootViewController != nil }
    var vc = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let presented = vc?.presentedViewController, !presented.isBeingDismissed { vc = presented }
    return vc
  }
}

/// Pille mit Innenabstand (Erkannt-Anzeige im Scan-Streifen)
final class PaddedLabel: UILabel {
  override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 14, dy: 8)) }
  override var intrinsicContentSize: CGSize {
    let s = super.intrinsicContentSize
    return CGSize(width: s.width + 28, height: s.height + 16)
  }
}

/// Scan-Streifen: dunkle Fläche, Kopfzeile (Symbol, Titel, Hinweis, ✕), Kamerabild mit Rahmen, Fußzeile/Erkannt-Pille.
final class ScanSheetController: UIViewController {
  let scanner: DataScannerViewController
  var onClose: (() -> Void)?
  private let titleText: String
  private let hintText: String
  private let autoText: String
  private let icon = UIView()
  private let cam = UIView()
  private let frameView = ScanFrameView()
  private let footer = UILabel()
  private let pill = PaddedLabel()

  static let accent = UIColor(red: 0x62 / 255, green: 0x47 / 255, blue: 0xFF / 255, alpha: 1)
  static let green = UIColor(red: 0x34 / 255, green: 0xD3 / 255, blue: 0x99 / 255, alpha: 1)

  init(scanner: DataScannerViewController, title: String, hint: String, auto: String) {
    self.scanner = scanner
    titleText = title
    hintText = hint
    autoText = auto
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = UIColor(red: 0.08, green: 0.07, blue: 0.13, alpha: 1)
    overrideUserInterfaceStyle = .dark

    icon.backgroundColor = Self.accent
    icon.layer.cornerRadius = 10
    let glyph = UIImageView(image: UIImage(systemName: "text.viewfinder",
      withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)))
    glyph.tintColor = .white
    glyph.translatesAutoresizingMaskIntoConstraints = false
    icon.addSubview(glyph)

    let title = UILabel()
    title.text = titleText
    title.font = .systemFont(ofSize: 16, weight: .bold)
    title.textColor = .white
    let hint = UILabel()
    hint.text = hintText
    hint.font = .systemFont(ofSize: 12.5)
    hint.textColor = UIColor.white.withAlphaComponent(0.63)
    let texts = UIStackView(arrangedSubviews: [title, hint])
    texts.axis = .vertical
    texts.spacing = 1

    let close = UIButton(type: .system)
    close.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)), for: .normal)
    close.tintColor = UIColor.white.withAlphaComponent(0.85)
    close.backgroundColor = UIColor.white.withAlphaComponent(0.12)
    close.layer.cornerRadius = 15
    close.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
    close.accessibilityLabel = "✕"

    cam.backgroundColor = .black
    cam.layer.cornerRadius = 20
    cam.clipsToBounds = true
    addChild(scanner)
    cam.addSubview(scanner.view)
    scanner.didMove(toParent: self)
    frameView.isUserInteractionEnabled = false
    cam.addSubview(frameView)

    footer.text = autoText
    footer.font = .systemFont(ofSize: 13)
    footer.textColor = UIColor.white.withAlphaComponent(0.7)
    footer.textAlignment = .center

    pill.font = .systemFont(ofSize: 14, weight: .bold)
    pill.textColor = UIColor(red: 0, green: 0.27, blue: 0.16, alpha: 1)
    pill.backgroundColor = Self.green
    pill.layer.cornerRadius = 18
    pill.clipsToBounds = true
    pill.alpha = 0
    pill.lineBreakMode = .byTruncatingMiddle

    for v in [icon, texts, close, cam, footer, pill] as [UIView] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
    }
    for v in [scanner.view!, frameView] {
      v.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        v.leadingAnchor.constraint(equalTo: cam.leadingAnchor), v.trailingAnchor.constraint(equalTo: cam.trailingAnchor),
        v.topAnchor.constraint(equalTo: cam.topAnchor), v.bottomAnchor.constraint(equalTo: cam.bottomAnchor),
      ])
    }
    NSLayoutConstraint.activate([
      glyph.centerXAnchor.constraint(equalTo: icon.centerXAnchor), glyph.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
      icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
      icon.widthAnchor.constraint(equalToConstant: 34), icon.heightAnchor.constraint(equalToConstant: 34),
      texts.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
      texts.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
      texts.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -10),
      close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      close.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
      close.widthAnchor.constraint(equalToConstant: 30), close.heightAnchor.constraint(equalToConstant: 30),
      cam.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      cam.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      cam.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 14),
      cam.heightAnchor.constraint(equalToConstant: 150),
      footer.topAnchor.constraint(equalTo: cam.bottomAnchor, constant: 14),
      footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      pill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      pill.centerYAnchor.constraint(equalTo: footer.centerYAnchor),
      pill.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    // Nur im Rahmen erkennen (Koordinaten des Kamerabilds)
    let r = frameView.scanRect(in: cam.bounds)
    if r.width > 0 && r.height > 0 { scanner.regionOfInterest = r.insetBy(dx: 0, dy: -6) }
  }

  @objc private func closeTapped() { onClose?() }

  func success(_ text: String) {
    frameView.success()
    pill.text = "✓ \(text)"
    UIView.animate(withDuration: 0.2) {
      self.icon.backgroundColor = Self.green
      self.footer.alpha = 0
      self.pill.alpha = 1
    }
  }
}

/// Rahmen im Kamerabild: außen abgedunkelt, Ecken, eine langsam wandernde Linie (ohne bei „Bewegung reduzieren“)
final class ScanFrameView: UIView {
  private let shade = CAShapeLayer()
  private let corners = CAShapeLayer()
  private let line = CAGradientLayer()
  private let fill = CALayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    shade.fillRule = .evenOdd
    shade.fillColor = UIColor.black.withAlphaComponent(0.4).cgColor
    corners.strokeColor = UIColor.white.cgColor
    corners.fillColor = UIColor.clear.cgColor
    corners.lineWidth = 3
    corners.lineCap = .round
    let c = UIColor(red: 0x8F / 255, green: 0x7B / 255, blue: 1, alpha: 1)
    line.colors = [c.withAlphaComponent(0).cgColor, c.cgColor, c.withAlphaComponent(0).cgColor]
    line.startPoint = CGPoint(x: 0, y: 0.5)
    line.endPoint = CGPoint(x: 1, y: 0.5)
    line.shadowColor = c.cgColor
    line.shadowRadius = 6
    line.shadowOpacity = 1
    line.shadowOffset = .zero
    fill.cornerRadius = 12
    for l in [shade, fill, corners, line] { layer.addSublayer(l) }
  }

  required init?(coder: NSCoder) { fatalError() }

  func scanRect(in b: CGRect) -> CGRect {
    CGRect(x: 18, y: b.midY - 23, width: max(0, b.width - 36), height: 46)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = scanRect(in: bounds)
    let shadePath = UIBezierPath(rect: bounds)
    shadePath.append(UIBezierPath(roundedRect: w, cornerRadius: 12))
    shade.path = shadePath.cgPath
    fill.frame = w
    let p = UIBezierPath()
    let l: CGFloat = 16, r: CGFloat = 10
    // vier Ecken mit Rundung
    p.move(to: CGPoint(x: w.minX, y: w.minY + l)); p.addLine(to: CGPoint(x: w.minX, y: w.minY + r))
    p.addQuadCurve(to: CGPoint(x: w.minX + r, y: w.minY), controlPoint: CGPoint(x: w.minX, y: w.minY)); p.addLine(to: CGPoint(x: w.minX + l, y: w.minY))
    p.move(to: CGPoint(x: w.maxX - l, y: w.minY)); p.addLine(to: CGPoint(x: w.maxX - r, y: w.minY))
    p.addQuadCurve(to: CGPoint(x: w.maxX, y: w.minY + r), controlPoint: CGPoint(x: w.maxX, y: w.minY)); p.addLine(to: CGPoint(x: w.maxX, y: w.minY + l))
    p.move(to: CGPoint(x: w.maxX, y: w.maxY - l)); p.addLine(to: CGPoint(x: w.maxX, y: w.maxY - r))
    p.addQuadCurve(to: CGPoint(x: w.maxX - r, y: w.maxY), controlPoint: CGPoint(x: w.maxX, y: w.maxY)); p.addLine(to: CGPoint(x: w.maxX - l, y: w.maxY))
    p.move(to: CGPoint(x: w.minX + l, y: w.maxY)); p.addLine(to: CGPoint(x: w.minX + r, y: w.maxY))
    p.addQuadCurve(to: CGPoint(x: w.minX, y: w.maxY - r), controlPoint: CGPoint(x: w.minX, y: w.maxY)); p.addLine(to: CGPoint(x: w.minX, y: w.maxY - l))
    corners.path = p.cgPath
    line.frame = CGRect(x: w.minX + 10, y: w.midY - 1, width: w.width - 20, height: 2)
    if line.animation(forKey: "move") == nil && !UIAccessibility.isReduceMotionEnabled && !line.isHidden {
      let a = CABasicAnimation(keyPath: "position.y")
      a.fromValue = w.minY + 8
      a.toValue = w.maxY - 8
      a.duration = 1.2
      a.autoreverses = true
      a.repeatCount = .infinity
      a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      line.add(a, forKey: "move")
    }
  }

  func success() {
    line.removeAllAnimations()
    line.isHidden = true
    corners.strokeColor = ScanSheetController.green.cgColor
    fill.backgroundColor = ScanSheetController.green.withAlphaComponent(0.18).cgColor
  }
}

/// Apple Watch: hält die letzten Pakete (Mail, Kalender) und schickt sie als Application Context an die Uhr.
/// Nur der neueste Stand zählt – iOS liefert ihn aus, sobald die Uhr erreichbar ist.
final class WatchBridge: NSObject, WCSessionDelegate {
  static let shared = WatchBridge()
  private var context: [String: Any] = [:]

  override init() {
    super.init()
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }

  func update(key: String, value: String) {
    let short = key.replacingOccurrences(of: "angaro.", with: "")
    guard context[short] as? String != value else { return }
    context[short] = value
    context["at"] = Date().timeIntervalSince1970
    send()
  }

  private func send() {
    guard WCSession.isSupported() else { return }
    let s = WCSession.default
    guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled, !context.isEmpty else { return }
    try? s.updateApplicationContext(context)
  }

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) { send() }
  func sessionWatchStateDidChange(_ session: WCSession) { send() }
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

/// mailto:-Links aus anderen Apps (Angaro als Standard-Mail-App, Einstellungen → Apps → Standard-Apps → E-Mail).
/// Kanal „angaro/mailto“: „initial“ holt den Link vom Kaltstart, spätere Links kommen als „open“.
/// Empfängt Links über die App- und die Szenen-Schnittstelle (wie home_widget), andere Adressen bleiben unberührt.
final class MailtoPlugin: NSObject, FlutterPlugin, FlutterSceneLifeCycleDelegate {
  private var channel: FlutterMethodChannel?
  private var pending: String?

  static func register(with registrar: FlutterPluginRegistrar) {
    let instance = MailtoPlugin()
    let channel = FlutterMethodChannel(name: "angaro/mailto", binaryMessenger: registrar.messenger())
    instance.channel = channel
    registrar.addMethodCallDelegate(instance, channel: channel)
    let appSel = NSSelectorFromString("addApplicationDelegate:")
    if registrar.responds(to: appSel) { registrar.perform(appSel, with: instance) }
    let sceneSel = NSSelectorFromString("addSceneDelegate:")
    if registrar.responds(to: sceneSel) { registrar.perform(sceneSel, with: instance) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "initial" else { return result(FlutterMethodNotImplemented) }
    result(pending)
    pending = nil
  }

  private func take(_ url: URL, launch: Bool) -> Bool {
    guard url.scheme?.lowercased() == "mailto" else { return false }
    if launch || channel == nil {
      pending = url.absoluteString
    } else {
      channel?.invokeMethod("open", arguments: url.absoluteString)
    }
    return true
  }

  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [AnyHashable: Any] = [:]) -> Bool {
    if let url = (launchOptions[UIApplication.LaunchOptionsKey.url] as? NSURL)?.absoluteURL { _ = take(url, launch: true) }
    return true
  }

  func application(_ application: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    take(url, launch: false)
  }

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
    var handled = false
    for context in connectionOptions?.urlContexts ?? [] where take(context.url, launch: true) { handled = true }
    return handled
  }

  func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) -> Bool {
    var handled = false
    for context in urlContexts where take(context.url, launch: false) { handled = true }
    return handled
  }
}


// MARK: - Live-Aktivität (Dynamic Island) – entfernt, nur Aufräumen

/// Typ der früheren Live-Aktivität (nötig, um noch laufende zu beenden).
struct AngaroUnreadAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var unread: Int
    var fresh: Bool
    var at: Double?
    var sender: String?
    var subject: String?
  }
  var accent: String
  var unreadText: String
  var newText: String
  var doneText: String
}

/// Die Dynamic-Island-Funktion ist entfernt – nur noch aufräumen, falls aus einer älteren Version eine Aktivität läuft.
enum LiveActivityCleanup {
  static func endAll() {
    guard #available(iOS 16.2, *) else { return }
    Task {
      for a in Activity<AngaroUnreadAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
    }
  }
}

/// Apple Erinnerungen (Erweiterung „Erinnerungen“): Mail als Erinnerung mit Datum und Link zurück zur Mail.
/// Kanal „angaro/reminders“: status → granted | unknown | denied; add {title, notes?, url?, due? (ms)} → ok | denied | nolist | error
enum AngaroReminders {
  static let store = EKEventStore()

  static func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "status":
      result(status())
    case "add":
      guard let a = call.arguments as? [String: Any], let title = a["title"] as? String else { return result("error") }
      request { ok in
        let done: (String) -> Void = { s in DispatchQueue.main.async { result(s) } }
        guard ok else { return done("denied") }
        guard let list = store.defaultCalendarForNewReminders() else { return done("nolist") }
        let r = EKReminder(eventStore: store)
        r.title = title
        r.calendar = list
        r.notes = a["notes"] as? String
        if let u = a["url"] as? String { r.url = URL(string: u) }
        if let ms = a["due"] as? NSNumber {
          let d = Date(timeIntervalSince1970: ms.doubleValue / 1000)
          r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: d)
          r.addAlarm(EKAlarm(absoluteDate: d))
        }
        do { try store.save(r, commit: true); done("ok") } catch { done("error") }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  static func status() -> String {
    let s = EKEventStore.authorizationStatus(for: .reminder)
    if #available(iOS 17.0, macOS 14.0, *) {
      if s == .fullAccess { return "granted" }
    }
    switch s {
    case .notDetermined: return "unknown"
    case .denied, .restricted: return "denied"
    default: return s.rawValue == 3 ? "granted" : "denied" // 3 = authorized (vor iOS 17 / macOS 14)
    }
  }

  static func request(_ done: @escaping (Bool) -> Void) {
    if #available(iOS 17.0, macOS 14.0, *) {
      store.requestFullAccessToReminders { ok, _ in done(ok) }
    } else {
      store.requestAccess(to: .reminder) { ok, _ in done(ok) }
    }
  }
}
