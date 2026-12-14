import Cocoa
import EventKit
import FlutterMacOS
import WidgetKit

// Hauptfenster von Angaro Mail: startet groß (drei Spalten wie im Webmailer),
// merkt sich Größe und Position, wird nicht kleiner als 720 × 520.
class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    let visible = (self.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let width = min(max(visible.width * 0.82, 1100), min(1560, visible.width))
    let height = min(max(visible.height * 0.86, 720), min(1000, visible.height))
    let frame = NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height)
    self.setFrame(frame, display: true)
    self.minSize = NSSize(width: 720, height: 520)
    self.title = "Angaro Mail"
    // Gespeicherte Größe/Position vom letzten Start (überschreibt den Standard)
    self.setFrameAutosaveName("AngaroMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    WidgetBridge.shared.attach(flutterViewController.engine.binaryMessenger)
    ShareBridge.shared.attach(flutterViewController.engine.binaryMessenger)
    MailtoBridge.shared.attach(flutterViewController.engine.binaryMessenger)
    AppIconBridge.shared.attach(flutterViewController.engine.binaryMessenger)
    PushBridge.shared.attach(flutterViewController.engine.binaryMessenger)
    RemindersBridge.channel = FlutterMethodChannel(name: "angaro/reminders", binaryMessenger: flutterViewController.engine.binaryMessenger)
    RemindersBridge.channel?.setMethodCallHandler { call, result in AngaroReminders.handle(call, result) }

    super.awakeFromNib()
  }
}

/// Verbindung App ↔ Widgets am Mac (iPhone/Android: Paket home_widget).
/// Kanal „angaro/widgets“: save (JSON in die App Group), reload (Widgets neu zeichnen),
/// initialTap (Widget-Tipp, der die App gestartet hat); die App bekommt spätere Tipps als „tap“.
final class WidgetBridge {
  static let shared = WidgetBridge()
  private var channel: FlutterMethodChannel?
  private var pending: String?

  /// App Group mit Team-Präfix aus der Info.plist (AngaroAppGroup)
  private var defaults: UserDefaults? {
    guard let group = Bundle.main.object(forInfoDictionaryKey: "AngaroAppGroup") as? String, !group.contains("$(") else { return nil }
    return UserDefaults(suiteName: group)
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "angaro/widgets", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "save":
        let args = call.arguments as? [String: Any]
        if let key = args?["key"] as? String {
          self.defaults?.set(args?["value"] as? String, forKey: key)
        }
        result(self.defaults != nil)
      case "reload":
        if #available(macOS 11.0, *) { WidgetCenter.shared.reloadAllTimelines() }
        result(true)
      case "initialTap":
        result(self.pending)
        self.pending = nil
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  /// Von AppDelegate: angaro://widget/… geöffnet
  func open(_ url: URL) {
    let s = url.absoluteString
    guard let ch = channel else { pending = s; return }
    // Hört die App noch nicht zu (Kaltstart), holt sie den Tipp später über initialTap ab
    ch.invokeMethod("tap", arguments: s) { [weak self] r in
      if (r as AnyObject?) === FlutterMethodNotImplemented || r is FlutterError { self?.pending = s }
    }
  }
}

/// Kanal „angaro/share“: Dateien aus „Öffnen mit › Angaro Mail“ oder vom Dock-Symbol → neue Mail mit Anhängen.
/// Der Inhalt wird hier gelesen (die Sandbox erlaubt den Zugriff nur beim Öffnen) und als Bytes übergeben.
final class ShareBridge {
  static let shared = ShareBridge()
  private var channel: FlutterMethodChannel?
  private var pending: [[String: Any]] = []
  private let maxBytes = 25 * 1024 * 1024

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "angaro/share", binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      if call.method == "initialFiles" {
        result(self.pending)
        self.pending = []
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    channel = ch
  }

  func open(_ urls: [URL]) {
    var files: [[String: Any]] = []
    var total = 0
    for url in urls where url.isFileURL {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      var isDir: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue,
            let data = try? Data(contentsOf: url), total + data.count <= maxBytes else { continue }
      total += data.count
      files.append(["name": url.lastPathComponent, "bytes": FlutterStandardTypedData(bytes: data)])
    }
    if files.isEmpty { return }
    guard let ch = channel else { pending += files; return }
    // Hört die App noch nicht zu (Kaltstart), holt sie die Dateien über initialFiles ab
    ch.invokeMethod("files", arguments: files) { [weak self] r in
      if (r as AnyObject?) === FlutterMethodNotImplemented || r is FlutterError { self?.pending += files }
    }
  }
}

/// Goldenes App-Symbol (Angaro Pro) am Mac: Symbol im Dock, solange Angaro läuft (Finder zeigt das normale).
/// Kanal „angaro/app_icon“: set mit png (Bilddaten) oder ohne (normales Symbol).
final class AppIconBridge {
  static let shared = AppIconBridge()
  private var channel: FlutterMethodChannel?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: "angaro/app_icon", binaryMessenger: messenger)
    ch.setMethodCallHandler { call, result in
      guard call.method == "set" else { return result(FlutterMethodNotImplemented) }
      let data = ((call.arguments as? [String: Any])?["png"] as? FlutterStandardTypedData)?.data
      NSApp.applicationIconImage = data.flatMap { NSImage(data: $0) }
      result(true)
    }
    channel = ch
  }
}

enum RemindersBridge { static var channel: FlutterMethodChannel? }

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
