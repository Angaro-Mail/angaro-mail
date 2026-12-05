import CryptoKit
import Foundation
import Security
import UserNotifications

// Angaro – Notification Service Extension (iOS und macOS, gleicher Code).
// Der Push-Dienst schickt Absender und Betreff verschlüsselt für den Schlüssel dieses
// Geräts (P-256 ECDH → HKDF-SHA256 → AES-256-GCM, siehe lib/services/push.dart).
// Hier wird entschlüsselt und der Platzhalter „Neue E-Mail“ ersetzt.
// Den privaten Schlüssel legt die App im gemeinsamen Schlüsselbund ab
// (Gruppe: Info.plist-Eintrag AngaroKeychainGroup, z. B. ABCDE12345.io.angaro.shared).
class NotificationService: UNNotificationServiceExtension {
  private var handler: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?

  override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
    handler = contentHandler
    let best = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
    content = best
    // Gesperrt (Vorschau „Wenn entsperrt“): iOS zeigt nur den Platzhalter der Kategorie – „Neue E-Mail“
    best.categoryIdentifier = "angaro.mail"
    if let n = request.content.userInfo["n"] as? String, let note = Self.decrypt(n) {
      let from = (note["f"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (note["fa"] as? String) ?? ""
      let subject = (note["s"] as? String) ?? ""
      if !from.isEmpty { best.title = from }
      best.body = subject.isEmpty ? Self.noSubject : subject
      // Nur Absender (oben) und Betreff (unten) – keine Adresszeile dazwischen
      best.subtitle = ""
      if let a = note["a"] as? String { best.threadIdentifier = a }
      // Zahl am App-Symbol: Stand der App + neue Meldungen seit ihrem letzten Start (je Meldung nur einmal)
      let mailKey: String? = {
        guard let a = note["a"] as? String, let u = note["u"] as? Int else { return nil }
        return "\(a)/\(u)"
      }()
      if let badge = Self.nextBadge(mailKey ?? request.identifier) { best.badge = NSNumber(value: badge) }
      // Ruhezeiten & VIP (Angaro Pro): still zustellen (ohne Ton, ohne Aufwecken des Bildschirms)
      if !Self.focusAllows(note["fa"] as? String) {
        best.sound = nil
        if #available(iOS 15.0, macOS 12.0, *) { best.interruptionLevel = .passive }
      }
    }
    contentHandler(best)
  }

  // Gleiche Regeln wie lib/services/focus.dart; Einstellung legt die App im Schlüsselbund ab (push.focus)
  static func readItem(_ account: String) -> String? {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "io.angaro.push",
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    if let group = Bundle.main.object(forInfoDictionaryKey: "AngaroKeychainGroup") as? String, !group.isEmpty {
      q[kSecAttrAccessGroup as String] = group
    }
    #if os(macOS)
    q[kSecUseDataProtectionKeychain as String] = true
    #endif
    var out: AnyObject?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
    return String(data: d, encoding: .utf8)
  }

  /// push.badge = {"n": Ungelesene laut App, "ids": [hier schon mitgezählte Meldungen]} – die App setzt es zurück
  static func nextBadge(_ id: String) -> Int? {
    guard let raw = readItem("push.badge"), let data = raw.data(using: .utf8),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    let n = (j["n"] as? Int) ?? 0
    var ids = (j["ids"] as? [String]) ?? []
    // Mail hat die App schon mitgezählt (z. B. gerade selbst abgeholt) → nicht noch einmal dazuzählen
    if let have = j["have"] as? [String], have.contains(id) { return n + ids.count }
    if !ids.contains(id) {
      ids.append(id)
      if ids.count > 500 { ids.removeFirst(ids.count - 500) }
      var next = j
      next["ids"] = ids
      if let out = try? JSONSerialization.data(withJSONObject: next),
         let str = String(data: out, encoding: .utf8) {
        writeItem("push.badge", str)
      }
    }
    return n + ids.count
  }

  static func writeItem(_ account: String, _ value: String) {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "io.angaro.push",
      kSecAttrAccount as String: account,
    ]
    if let group = Bundle.main.object(forInfoDictionaryKey: "AngaroKeychainGroup") as? String, !group.isEmpty {
      q[kSecAttrAccessGroup as String] = group
    }
    #if os(macOS)
    q[kSecUseDataProtectionKeychain as String] = true
    #endif
    SecItemUpdate(q as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
  }

  static func minutes(_ hm: String) -> Int {
    let p = hm.split(separator: ":").map { Int($0) ?? 0 }
    return (p.first ?? 0) * 60 + (p.count > 1 ? p[1] : 0)
  }

  static func focusAllows(_ from: String?) -> Bool {
    guard let raw = readItem("push.focus"), let data = raw.data(using: .utf8),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
    var isVip = false
    if let f = from, let vip = j["vip"] as? [String] {
      let digest = SHA256.hash(data: Data("angaro-quiet:\(f.trimmingCharacters(in: .whitespaces).lowercased())".utf8))
      let hex = digest.map { String(format: "%02x", $0) }.joined().prefix(32)
      isVip = vip.contains(String(hex))
    }
    if (j["vipOnly"] as? Bool) == true && !isVip { return false }
    guard let q = j["quiet"] as? [String: Any], (q["enabled"] as? Bool) == true else { return true }
    let days = (q["days"] as? [Int]) ?? [0, 1, 2, 3, 4, 5, 6]
    let cal = Calendar.current
    let now = Date()
    let day = cal.component(.weekday, from: now) - 1 // 0 = Sonntag
    let cur = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
    let f = minutes(q["from"] as? String ?? "20:00"), t = minutes(q["to"] as? String ?? "07:00")
    var quiet = false
    if f == t { quiet = days.contains(day) }
    else if f < t { quiet = days.contains(day) && cur >= f && cur < t }
    else if cur >= f { quiet = days.contains(day) }
    else if cur < t { quiet = days.contains((day + 6) % 7) }
    if !quiet { return true }
    return (q["allowVip"] as? Bool ?? true) && isVip
  }

  override func serviceExtensionTimeWillExpire() {
    if let h = handler, let c = content { h(c) }
  }

  static var noSubject: String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("de") ? "(kein Betreff)" : "(no subject)"
  }

  static func b64u(_ s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while t.count % 4 != 0 { t += "=" }
    return Data(base64Encoded: t)
  }

  static func privateKey() -> String? {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "io.angaro.push",
      kSecAttrAccount as String: "push.device.private",
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    if let group = Bundle.main.object(forInfoDictionaryKey: "AngaroKeychainGroup") as? String, !group.isEmpty {
      q[kSecAttrAccessGroup as String] = group
    }
    #if os(macOS)
    q[kSecUseDataProtectionKeychain as String] = true
    #endif
    var out: AnyObject?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
    return String(data: d, encoding: .utf8)
  }

  static func decrypt(_ json: String) -> [String: Any]? {
    guard
      let sealedData = json.data(using: .utf8),
      let sealed = try? JSONSerialization.jsonObject(with: sealedData) as? [String: Any],
      let epkS = sealed["epk"] as? String, let ivS = sealed["iv"] as? String, let ctS = sealed["ct"] as? String,
      let epk = b64u(epkS), let iv = b64u(ivS), let ct = b64u(ctS), ct.count > 16,
      let privS = privateKey(), let privRaw = b64u(privS)
    else { return nil }
    do {
      let priv = try P256.KeyAgreement.PrivateKey(rawRepresentation: privRaw)
      let peer = try P256.KeyAgreement.PublicKey(x963Representation: epk)
      let shared = try priv.sharedSecretFromKeyAgreement(with: peer)
      let salt = epk + priv.publicKey.x963Representation
      let key = shared.hkdfDerivedSymmetricKey(
        using: SHA256.self, salt: salt, sharedInfo: Data("angaro-push-notification-v1".utf8), outputByteCount: 32)
      let box = try AES.GCM.SealedBox(
        nonce: AES.GCM.Nonce(data: iv), ciphertext: ct.prefix(ct.count - 16), tag: ct.suffix(16))
      let plain = try AES.GCM.open(box, using: key)
      return try JSONSerialization.jsonObject(with: plain) as? [String: Any]
    } catch {
      return nil
    }
  }
}
