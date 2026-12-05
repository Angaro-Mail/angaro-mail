import Cocoa
import FlutterMacOS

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
