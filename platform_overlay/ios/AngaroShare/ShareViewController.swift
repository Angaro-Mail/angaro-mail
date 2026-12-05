// „Mit Angaro Mail teilen“: Dateien, Fotos, Texte und Links aus anderen Apps.
// Eigenständig (ohne Paket): legt die Inhalte in die App Group group.io.angaro.angaro – im selben Format,
// das receive_sharing_intent in der App liest (UserDefaults „ShareKey“) – und öffnet Angaro.
// Dort geht eine neue Mail mit den Anhängen auf (lib/services/share_inbox.dart).
// Kopiert von tool/configure_platforms.dart – hier nicht von Hand ändern.
import UIKit
import UniformTypeIdentifiers

private let appGroup = "group.io.angaro.angaro"
private let hostScheme = "ShareMedia-io.angaro.angaro"

/// Gleicher Aufbau wie SharedMediaFile in receive_sharing_intent
private struct Shared: Codable {
  var path: String
  var mimeType: String?
  var thumbnail: String?
  var duration: Double?
  var message: String?
  var type: String
}

class ShareViewController: UIViewController {
  private var items: [Shared] = []
  private let lock = NSLock()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .clear
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return finish() }
    let dir = container.appendingPathComponent("Share", isDirectory: true)
    try? FileManager.default.removeItem(at: dir)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    let group = DispatchGroup()
    let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
    for p in providers {
      group.enter()
      load(p, into: dir) { group.leave() }
    }
    group.notify(queue: .main) { [weak self] in self?.redirect() }
  }

  /// Datei (Bild, Video, beliebig) kopieren; sonst Link oder Text übernehmen
  private func load(_ p: NSItemProvider, into dir: URL, done: @escaping () -> Void) {
    let fileTypes = [UTType.image, UTType.movie, UTType.pdf, UTType.data, UTType.item]
    if let t = fileTypes.first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }),
       !p.hasItemConformingToTypeIdentifier(UTType.url.identifier) || p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
      p.loadFileRepresentation(forTypeIdentifier: t.identifier) { [weak self] url, _ in
        defer { done() }
        guard let self, let url else { return }
        let name = url.lastPathComponent.isEmpty ? UUID().uuidString : url.lastPathComponent
        var dst = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dst.path) {
          dst = dir.appendingPathComponent("\(UUID().uuidString.prefix(6))-\(name)")
        }
        guard (try? FileManager.default.copyItem(at: url, to: dst)) != nil else { return }
        let mime = UTType(filenameExtension: dst.pathExtension)?.preferredMIMEType
        let kind = t == .image ? "image" : t == .movie ? "video" : "file"
        self.add(Shared(path: dst.absoluteString.removingPercentEncoding ?? dst.absoluteString, mimeType: mime, type: kind))
      }
      return
    }
    if p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
      _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
        if let url { self?.add(Shared(path: url.absoluteString, type: "url")) }
        done()
      }
      return
    }
    if p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
      _ = p.loadObject(ofClass: String.self) { [weak self] text, _ in
        if let text { self?.add(Shared(path: text, mimeType: "text/plain", type: "text")) }
        done()
      }
      return
    }
    done()
  }

  private func add(_ s: Shared) {
    lock.lock(); items.append(s); lock.unlock()
  }

  private func redirect() {
    if let defaults = UserDefaults(suiteName: appGroup), let data = try? JSONEncoder().encode(items) {
      defaults.set(data, forKey: "ShareKey")
      defaults.removeObject(forKey: "ShareMessageKey")
      defaults.synchronize()
    }
    if let url = URL(string: "\(hostScheme):share") {
      // Erweiterungen dürfen Apps nur über die Responder-Kette öffnen
      var r: UIResponder? = self
      while let cur = r {
        if let app = cur as? UIApplication {
          app.open(url, options: [:], completionHandler: nil)
          break
        }
        r = cur.next
      }
    }
    finish()
  }

  private func finish() {
    extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
  }
}
