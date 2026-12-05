// Angaro Mail für die Apple Watch (watchOS 10+).
//
// Die iPhone-App schickt dieselben Pakete wie für die Widgets („angaro.mail“, „angaro.calendar“,
// siehe lib/services/home_widgets.dart) per WatchConnectivity an die Uhr. Die Uhr zeigt sie nur an –
// sie meldet sich nirgends an und spricht mit keinem Server. Mitteilungen zu neuen Mails spiegelt
// iOS ohnehin auf die Uhr.
//
// configure_platforms kopiert diese Dateien nach ios/AngaroWatch (Ziel „AngaroWatch“ in Xcode,
// Vorlage „watchOS → App“, „Watch App for Existing iOS App“).
import Combine
import SwiftUI
import WatchConnectivity

// MARK: - Daten (gleiche Felder wie bei den Widgets)

struct WatchMailItem: Codable, Hashable {
  let from: String
  let subject: String
  let time: String
  let unread: Bool
  let danger: Bool
}

struct WatchMail: Codable {
  let hide: Bool
  let unread: Int
  let warn: Int
  let items: [WatchMailItem]
  let t: [String: String]
}

struct WatchEvent: Codable, Hashable {
  let title: String
  let start: Double
  let end: Double
  let allDay: Bool
  let color: String
  let cal: String

  var startDate: Date { Date(timeIntervalSince1970: start / 1000) }
  var endDate: Date { Date(timeIntervalSince1970: end / 1000) }
}

struct WatchCalendar: Codable {
  let hide: Bool
  let locale: String?
  let events: [WatchEvent]
  let t: [String: String]
}

/// Empfängt die Pakete vom iPhone und merkt sie sich (die Uhr zeigt beim nächsten Öffnen den letzten Stand)
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
  static let shared = WatchStore()

  @Published var mail: WatchMail?
  @Published var calendar: WatchCalendar?
  @Published var updated: Date?

  private let defaults = UserDefaults.standard

  override init() {
    super.init()
    load(defaults.dictionary(forKey: "angaro.context") ?? [:])
    if WCSession.isSupported() {
      WCSession.default.delegate = self
      WCSession.default.activate()
    }
  }

  private func load(_ ctx: [String: Any]) {
    let dec = JSONDecoder()
    if let s = ctx["mail"] as? String, let d = s.data(using: .utf8), let m = try? dec.decode(WatchMail.self, from: d) { mail = m }
    if let s = ctx["calendar"] as? String, let d = s.data(using: .utf8), let c = try? dec.decode(WatchCalendar.self, from: d) { calendar = c }
    if let t = ctx["at"] as? Double { updated = Date(timeIntervalSince1970: t) }
  }

  private func receive(_ ctx: [String: Any]) {
    guard !ctx.isEmpty else { return }
    var all = defaults.dictionary(forKey: "angaro.context") ?? [:]
    for (k, v) in ctx { all[k] = v }
    defaults.set(all, forKey: "angaro.context")
    DispatchQueue.main.async { self.load(all) }
  }

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
    receive(session.receivedApplicationContext)
  }

  func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) { receive(ctx) }

  #if os(iOS)
  // Nur damit die Datei auch mit dem iPhone-SDK übersetzt (die Uhr-App selbst läuft nur auf watchOS)
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) {}
  #endif
}

// MARK: - Oberfläche

// Akzent der neuen Farbwelt (Angaro-Lila, auf Schwarz etwas heller)
private let gold = Color(red: 0.545, green: 0.482, blue: 1.0)
private let danger = Color(red: 0.878, green: 0.337, blue: 0.247) // auf Schwarz gut lesbar

@main
struct AngaroWatchApp: App {
  @StateObject private var store = WatchStore.shared

  var body: some Scene {
    WindowGroup {
      TabView {
        MailPage().environmentObject(store)
        CalendarPage().environmentObject(store)
      }
      .tint(gold)
      #if os(watchOS)
      .tabViewStyle(.verticalPage)
      #else
      .tabViewStyle(.page)
      #endif
    }
  }
}

struct MailPage: View {
  @EnvironmentObject var store: WatchStore

  var body: some View {
    NavigationStack {
      List {
        if let m = store.mail {
          Section {
            HStack(alignment: .firstTextBaseline) {
              Text("\(m.unread)").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(gold)
              Text(m.t["unread"] ?? "").font(.footnote).foregroundStyle(.secondary)
            }
            if m.warn > 0 {
              Label(m.t["warn"] ?? "", systemImage: "exclamationmark.shield").font(.footnote).foregroundStyle(danger)
            }
          }
          if m.hide {
            Text(m.t["hidden"] ?? "").font(.footnote).foregroundStyle(.secondary)
          } else if m.items.isEmpty {
            Text(m.t["empty"] ?? "").font(.footnote).foregroundStyle(.secondary)
          } else {
            ForEach(m.items, id: \.self) { item in
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                  if item.unread { Circle().fill(gold).frame(width: 6, height: 6) }
                  if item.danger { Image(systemName: "exclamationmark.shield.fill").foregroundStyle(danger).font(.caption2) }
                  Text(item.from).font(.headline).lineLimit(1)
                  Spacer(minLength: 2)
                  Text(item.time).font(.caption2).foregroundStyle(.secondary)
                }
                Text(item.subject).font(.footnote).foregroundStyle(item.unread ? .primary : .secondary).lineLimit(2)
              }
              .padding(.vertical, 2)
            }
          }
        } else {
          NoData()
        }
      }
      .navigationTitle(store.mail?.t["all"] ?? "Angaro")
    }
  }
}

struct CalendarPage: View {
  @EnvironmentObject var store: WatchStore

  private func when(_ e: WatchEvent, _ t: [String: String], _ locale: Locale) -> String {
    let cal = Calendar.current
    let day: String
    if cal.isDateInToday(e.startDate) { day = t["today"] ?? "" }
    else if cal.isDateInTomorrow(e.startDate) { day = t["tomorrow"] ?? "" }
    else { day = e.startDate.formatted(Date.FormatStyle(locale: locale).weekday(.abbreviated).day().month(.abbreviated)) }
    if e.allDay { return "\(day) · \(t["allDay"] ?? "")" }
    return "\(day) · \(e.startDate.formatted(Date.FormatStyle(locale: locale).hour().minute()))"
  }

  var body: some View {
    NavigationStack {
      List {
        if let c = store.calendar {
          let locale = Locale(identifier: c.locale ?? Locale.current.identifier)
          if c.events.isEmpty {
            Text(c.t["none"] ?? "").font(.footnote).foregroundStyle(.secondary)
          }
          ForEach(c.events.prefix(12), id: \.self) { e in
            HStack(spacing: 8) {
              RoundedRectangle(cornerRadius: 2).fill(Color(hex: e.color)).frame(width: 4)
              VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.headline).lineLimit(2)
                Text(when(e, c.t, locale)).font(.caption2).foregroundStyle(.secondary)
              }
            }
            .padding(.vertical, 2)
          }
        } else {
          NoData()
        }
      }
      .navigationTitle(store.calendar?.t["week"] ?? "Angaro")
    }
  }
}

/// Noch nichts vom iPhone bekommen
struct NoData: View {
  var body: some View {
    VStack(spacing: 6) {
      Image(systemName: "iphone.and.arrow.forward").font(.title2).foregroundStyle(gold)
      Text(noDataText).font(.footnote).multilineTextAlignment(.center).foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
  }

  /// Gleiche Sprachen wie die App
  private var noDataText: String {
    let texts = [
      "de": "Öffne Angaro auf dem iPhone, dann erscheinen hier deine Mails und Termine.",
      "en": "Open Angaro on your iPhone and your emails and events will appear here.",
      "it": "Apri Angaro sull’iPhone e qui compariranno email e appuntamenti.",
      "fr": "Ouvre Angaro sur l’iPhone pour voir ici tes e-mails et rendez-vous.",
      "es": "Abre Angaro en el iPhone y aquí aparecerán tus correos y citas.",
      "pt": "Abre o Angaro no iPhone e os teus e-mails e compromissos aparecem aqui.",
      "nl": "Open Angaro op je iPhone, dan verschijnen hier je e-mails en afspraken.",
      "pl": "Otwórz Angaro na iPhonie, a tutaj pojawią się wiadomości i spotkania.",
      "tr": "iPhone’da Angaro’yu aç, e-postaların ve randevuların burada görünsün.",
      "uk": "Відкрий Angaro на iPhone, і тут з’являться листи та події.",
      "cs": "Otevři Angaro na iPhonu a zobrazí se tu tvé e-maily a schůzky.",
      "sv": "Öppna Angaro på iPhone så visas dina mejl och möten här.",
      "da": "Åbn Angaro på iPhone, så vises dine mails og aftaler her.",
    ]
    let lang = String((Locale.preferredLanguages.first ?? "en").prefix(2))
    return texts[lang] ?? texts["en"]!
  }
}

extension Color {
  /// "#rrggbb" → Farbe (sonst Gold)
  init(hex: String) {
    let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard s.count == 6, let v = UInt32(s, radix: 16) else { self = gold; return }
    self = Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
  }
}
