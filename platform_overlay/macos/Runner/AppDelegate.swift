import Cocoa
import FlutterMacOS
import UserNotifications

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Widget angetippt (angaro://widget/…) bzw. Dateien geöffnet – an die App weiterreichen; andere Adressen wie bisher
  override func application(_ application: NSApplication, open urls: [URL]) {
    var rest: [URL] = []
    // Dateien („Öffnen mit“, aufs Dock-Symbol gezogen) → neue Mail mit Anhängen
    let files = urls.filter { $0.isFileURL }
    if !files.isEmpty {
      ShareBridge.shared.open(files)
      NSApp.activate(ignoringOtherApps: true)
    }
    for url in urls where !url.isFileURL {
      if url.scheme?.lowercased() == "mailto" {
        // Angaro als Standard-E-Mail-Programm (Mail → Einstellungen): neue Mail
        MailtoBridge.shared.open(url)
        NSApp.activate(ignoringOtherApps: true)
      } else if url.scheme == "angaro" && url.host == "widget" {
        WidgetBridge.shared.open(url)
        NSApp.activate(ignoringOtherApps: true)
      } else {
        rest.append(url)
      }
    }
    if !rest.isEmpty { super.application(application, open: rest) }
  }

  // Push direkt über Apple (APNs, ohne Firebase) – optionale NSApplicationDelegate-Methoden, daher „override“ ohne super
  override func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    PushBridge.shared.registered(deviceToken)
  }

  override func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
    PushBridge.shared.failed(error)
  }

  override func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
    PushBridge.shared.received(userInfo)
  }
}

/// Push direkt über Apple auf dem Mac – Kanal „angaro/push_tap“ wie auf dem iPhone:
/// „apnsRegister“ (Erlaubnis + Token), „initial“ (Tipp beim Start); an die App: „tap“, „message“.
/// Hängt sich als Mitteilungs-Delegate vor die bisherigen (lokale Mitteilungen, ggf. Firebase) und reicht alles
/// Fremde an diese weiter.
final class PushBridge: NSObject, UNUserNotificationCenterDelegate {
  static let shared = PushBridge()
  private var channel: FlutterMethodChannel?
  private weak var previous: UNUserNotificationCenterDelegate?
  private var pending: [FlutterResult] = []
  private var initialTap: [String: Any]?
  private var ready = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "angaro/push_tap", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "initial":
        self.ready = true
        result(self.initialTap)
        self.initialTap = nil
      case "apnsRegister":
        self.register(result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
    let center = UNUserNotificationCenter.current()
    if center.delegate !== self {
      previous = center.delegate
      center.delegate = self
    }
  }

  private func register(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
      DispatchQueue.main.async {
        guard granted else { return result(["status": "denied"]) }
        self.pending.append(result)
        NSApplication.shared.registerForRemoteNotifications()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.finish(["status": "failed", "error": "Zeitüberschreitung"]) }
      }
    }
  }

  private func finish(_ value: [String: String]) {
    let waiting = pending
    pending = []
    for r in waiting { r(value) }
  }

  func registered(_ token: Data) {
    finish(["token": token.map { String(format: "%02x", $0) }.joined(), "env": Self.apsEnvironment])
  }

  func failed(_ error: Error) {
    finish(["status": "failed", "error": error.localizedDescription])
  }

  /// Entwicklungs-Signatur (Xcode) → Apples Test-Server, sonst der echte
  static var apsEnvironment: String {
    let url = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
    guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .isoLatin1) else { return "prod" }
    let compact = text.replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
    return compact.contains("aps-environment</key><string>development</string>") ? "dev" : "prod"
  }

  /// Direkt von Apple (nicht über Firebase): eigene Schlüssel „k“/„n“, keine Firebase-Kennung
  private static func isDirect(_ info: [AnyHashable: Any]) -> Bool {
    info["gcm.message_id"] == nil && info["k"] is String
  }

  private static func data(_ info: [AnyHashable: Any]) -> [String: Any] {
    var d: [String: Any] = [:]
    for key in ["k", "n"] { if let v = info[key] as? String { d[key] = v } }
    return d
  }

  func received(_ userInfo: [String: Any]) {
    let info = userInfo as [AnyHashable: Any]
    if Self.isDirect(info) { channel?.invokeMethod("message", arguments: Self.data(info)) }
  }

  // App offen: Meldung zeigen (Extension hat sie entschlüsselt) und der App Bescheid geben
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                              withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
    let info = notification.request.content.userInfo
    if Self.isDirect(info) {
      channel?.invokeMethod("message", arguments: Self.data(info))
      if #available(macOS 11.0, *) { completionHandler([.banner, .list, .sound, .badge]) } else { completionHandler([.alert, .sound, .badge]) }
      return
    }
    if let p = previous, p.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))) {
      p.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
    } else {
      completionHandler([])
    }
  }

  // Meldung angetippt → Mail öffnen (beim Start gemerkt, bis die App fragt)
  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                              withCompletionHandler completionHandler: @escaping () -> Void) {
    let info = response.notification.request.content.userInfo
    if info["k"] as? String == "mail", info["n"] is String {
      var d = Self.data(info)
      d["t"] = Date().timeIntervalSince1970
      if ready, let channel { channel.invokeMethod("tap", arguments: d) } else { initialTap = d }
      NSApp.activate(ignoringOtherApps: true)
      if Self.isDirect(info) { return completionHandler() }
    }
    if let p = previous, p.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))) {
      p.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler)
    } else {
      completionHandler()
    }
  }
}

/// mailto:-Links (Angaro als Standard-E-Mail-Programm). Kanal „angaro/mailto“: „initial“ = Link vom Start, danach „open“.
final class MailtoBridge {
  static let shared = MailtoBridge()
  private var channel: FlutterMethodChannel?
  private var pending: String?
  /// Erst wenn die App einmal „initial“ gefragt hat, hört sie auf „open“ – vorher merken
  private var ready = false

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "angaro/mailto", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self, call.method == "initial" else { return result(FlutterMethodNotImplemented) }
      self.ready = true
      result(self.pending)
      self.pending = nil
    }
    channel = ch
  }

  func open(_ url: URL) {
    if ready, let channel { channel.invokeMethod("open", arguments: url.absoluteString) } else { pending = url.absoluteString }
  }
}
