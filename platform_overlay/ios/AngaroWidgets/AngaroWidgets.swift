// Angaro Mail – Mail-, Kalender- und Monats-Widgets (WidgetKit, ab iOS 17).
//
// Die App (lib/services/home_widgets.dart) schreibt zwei JSON-Pakete in die App Group
// group.io.angaro.angaro: „angaro.mail“ und „angaro.calendar“. Die Widgets lesen nur und
// verlassen das Gerät nie. Überschriften kommen übersetzt mit, Datum und Uhrzeit formatiert
// das Widget in der App-Sprache (locale).
//
// Design je Widget: lange drücken (Mac: Rechtsklick) → „Widget bearbeiten“ → Standard / Hell / Dunkel / Automatisch.
// Dieselbe Datei läuft auf iPhone/iPad und Mac (configure_platforms kopiert sie nach ios/ und macos/).
import AppIntents
import SwiftUI
import WidgetKit
#if os(iOS)
#endif

#if os(macOS)
/// Mac: Gruppe mit Team-Präfix aus der Info.plist (AngaroAppGroup = $(TeamIdentifierPrefix)io.angaro.angaro)
private let appGroup = (Bundle.main.object(forInfoDictionaryKey: "AngaroAppGroup") as? String) ?? "io.angaro.angaro"
#else
private let appGroup = "group.io.angaro.angaro"
#endif

// MARK: - Daten

struct MailItem: Codable, Hashable {
  let from: String
  let subject: String
  let time: String
  let unread: Bool
  let danger: Bool
  let url: String
}

/// Farben und Überschrift-Schrift aus Einstellungen → Design (fehlt bei älteren App-Versionen → Standard)
struct WidgetStyle: Codable {
  let accent: String?
  let accentDark: String?
  let bgLight: String?
  let bgDark: String?
  let lineLight: String?
  let font: String?
}

struct MailData: Codable {
  let style: WidgetStyle?
  let hide: Bool
  let unread: Int
  let warn: Int
  let items: [MailItem]
  let links: [String: String]
  let t: [String: String]
}

struct CalItem: Codable, Hashable {
  let title: String
  let start: Double
  let end: Double
  let allDay: Bool
  let color: String
  let cal: String

  var startDate: Date { Date(timeIntervalSince1970: start / 1000) }
  var endDate: Date { Date(timeIntervalSince1970: end / 1000) }
}

struct MonthData: Codable {
  let start: Double
  let year: Int
  let month: Int
  let days: [String: [String]]
  let holidays: [String]

  var startDate: Date { Date(timeIntervalSince1970: start / 1000) }
}

struct CalData: Codable {
  let style: WidgetStyle?
  let hide: Bool
  let locale: String
  let events: [CalItem]
  let month: MonthData?
  let links: [String: String]
  let t: [String: String]
}

private func loadJSON<T: Decodable>(_ key: String) -> T? {
  guard let s = UserDefaults(suiteName: appGroup)?.string(forKey: key), let d = s.data(using: .utf8) else { return nil }
  return try? JSONDecoder().decode(T.self, from: d)
}

private func storedMail() -> MailData? { loadJSON("angaro.mail") }

/// Überschrift-Schriften der App liegen fest im Widget (AngaroW-<id>.ttf, Info.plist: UIAppFonts bzw.
/// ATSApplicationFontsPath) – iOS zeichnet Widgets außerhalb der Erweiterung, Laufzeit-Anmeldung reicht dort nicht.
private enum HeadingFont {
  static let ids: Set<String> = ["fraunces", "roboto", "opensans", "notosans", "ubuntu", "quicksand", "titillium", "comfortaa", "manrope"]

  static func name(_ id: String?) -> String? {
    guard let id, ids.contains(id) else { return nil }
    return "AngaroW-\(id)"
  }
}

private func storedCalendar() -> CalData? { loadJSON("angaro.calendar") }

private var isGerman: Bool { (Locale.preferredLanguages.first ?? "en").hasPrefix("de") }

private func dayKey(_ d: Date) -> String {
  let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
  return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// Beispieldaten für die Widget-Galerie (bevor die App Daten geschrieben hat)
private func sampleMail() -> MailData {
  let de = isGerman
  return MailData(
    style: nil, hide: false, unread: 12, warn: 1,
    items: [
      MailItem(from: "Hetzner", subject: de ? "Standardkarte festlegen" : "Set default card", time: "9:12", unread: true, danger: true, url: "angaro://widget/inbox?homeWidget=1"),
      MailItem(from: "Christine", subject: de ? "Termin am Freitag" : "Meeting on Friday", time: "8:47", unread: true, danger: false, url: "angaro://widget/inbox?homeWidget=1"),
      MailItem(from: "PayPal", subject: de ? "Beleg für Ihre Zahlung" : "Your payment receipt", time: de ? "Gestern" : "Yesterday", unread: false, danger: false, url: "angaro://widget/inbox?homeWidget=1"),
    ],
    links: ["inbox": "angaro://widget/inbox?homeWidget=1", "compose": "angaro://widget/compose?homeWidget=1"],
    t: de
      ? ["inbox": "Posteingang", "unread": "ungelesen", "all": "Alle Posteingänge", "new": "12 neu", "warn": "1 Warnung vom Safety Check", "caution": "Vorsicht", "empty": "Alles gelesen", "hidden": "Inhalte ausgeblendet"]
      : ["inbox": "Inbox", "unread": "unread", "all": "All inboxes", "new": "12 new", "warn": "1 Safety Check warning", "caution": "Caution", "empty": "All read", "hidden": "Content hidden"])
}

private func sampleCalendar() -> CalData {
  let de = isGerman
  let cal = Calendar.current
  let day = cal.startOfDay(for: Date())
  func at(_ h: Double) -> Double { (day.timeIntervalSince1970 + h * 3600) * 1000 }
  // Monatsraster: Montag vor dem Monatsersten
  let first = cal.date(from: cal.dateComponents([.year, .month], from: day)) ?? day
  let back = (cal.component(.weekday, from: first) + 5) % 7
  let gridStart = cal.date(byAdding: .day, value: -back, to: first) ?? first
  var days: [String: [String]] = [:]
  for (offset, colors) in [(0, ["#3a7bd5", "#2e9e6a"]), (1, ["#8e5bd0"]), (3, ["#3aa6b9", "#c2477f"]), (7, ["#3a7bd5"]), (-4, ["#6247ff"]), (-9, ["#3a7bd5"])] {
    if let d = cal.date(byAdding: .day, value: offset, to: day) { days[dayKey(d)] = colors }
  }
  return CalData(
    style: nil, hide: false, locale: de ? "de" : "en",
    events: [
      CalItem(title: de ? "Teammeeting" : "Team meeting", start: at(9.5), end: at(10.25), allDay: false, color: "#3a7bd5", cal: "iCloud"),
      CalItem(title: de ? "Zahnarzt" : "Dentist", start: at(14), end: at(14.75), allDay: false, color: "#2e9e6a", cal: "Angaro"),
      CalItem(title: de ? "Hochzeit Wörthersee" : "Wedding", start: at(39), end: at(47), allDay: false, color: "#8e5bd0", cal: "Angaro"),
    ],
    month: MonthData(start: gridStart.timeIntervalSince1970 * 1000, year: cal.component(.year, from: day), month: cal.component(.month, from: day), days: days, holidays: []),
    links: ["calendar": "angaro://widget/calendar?homeWidget=1", "newEvent": "angaro://widget/new-event?homeWidget=1"],
    t: de
      ? ["today": "Heute", "tomorrow": "Morgen", "week": "Diese Woche", "next": "Nächster Termin", "allDay": "ganztägig", "more": "+ {n} weitere", "none": "Keine Termine", "newEvent": "Neuer Termin", "inMin": "in {n} Min.", "now": "jetzt", "events": "{n} Termine", "oneEvent": "1 Termin"]
      : ["today": "Today", "tomorrow": "Tomorrow", "week": "This week", "next": "Next event", "allDay": "all-day", "more": "+ {n} more", "none": "No events", "newEvent": "New event", "inMin": "in {n} min", "now": "now", "events": "{n} events", "oneEvent": "1 event"])
}

// MARK: - Design (Widget bearbeiten)

enum WidgetTheme: String, AppEnum {
  case standard, light, dark, system

  // Muss ein fester Wert sein (Xcode liest ihn beim Bauen aus) – Übersetzung über de.lproj/Localizable.strings
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Design"
  static let caseDisplayRepresentations: [WidgetTheme: DisplayRepresentation] = [
    .standard: "Default",
    .light: "Light",
    .dark: "Dark",
    .system: "Automatic (like the device)",
  ]
}

struct ThemeIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Design"
  static let description = IntentDescription("Light or dark")

  @Parameter(title: "Design", default: .standard)
  var theme: WidgetTheme

  init() {}
}

extension Color {
  init(hex: String) {
    var s = hex.trimmingCharacters(in: .whitespaces)
    if s.hasPrefix("#") { s.removeFirst() }
    let v = UInt64(s, radix: 16) ?? 0x3a7bd5
    self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
  }
  static let angaroNavy = Color(hex: "#16133a")
  static let angaroCream = Color(hex: "#f6f4ff")
  static let angaroGold = Color(hex: "#6247ff")
  static let angaroGoldLight = Color(hex: "#a497ff")
  static let angaroMuted = Color(hex: "#5b6080")
  static let angaroMutedLight = Color(hex: "#cbc7ea")
  static let angaroRed = Color(hex: "#c2412d")
  static let angaroWarn = Color(hex: "#ff8a75")
}

/// Farben eines Widgets – hell (Creme) oder dunkel (Navy), getönt nach der Farbwelt der App
struct Palette {
  let dark: Bool
  var style: WidgetStyle? = nil
  private func c(_ hex: String?, _ fallback: Color) -> Color { hex.map { Color(hex: $0) } ?? fallback }
  var bg: Color { dark ? c(style?.bgDark, .angaroNavy) : c(style?.bgLight, .angaroCream) }
  var text: Color { dark ? .white : .angaroNavy }
  var muted: Color { dark ? .angaroMutedLight : .angaroMuted }
  var faint: Color { dark ? Color.white.opacity(0.35) : Color(hex: "#bdb8d8") }
  var accent: Color { dark ? c(style?.accentDark, .angaroGoldLight) : c(style?.accent, .angaroGold) }
  /// Flächen mit weißer Schrift (Heute-Kreis, Schaltfläche)
  var strong: Color { c(style?.accent, .angaroGold) }
  var red: Color { dark ? .angaroWarn : .angaroRed }
  var line: Color { dark ? Color.white.opacity(0.1) : c(style?.lineLight, Color(hex: "#e6e2f7")) }

  /// Große Zahlen und Monatsname in der Überschrift-Schrift der App
  func heading(_ size: CGFloat) -> Font {
    if let name = HeadingFont.name(style?.font) { return .custom(name, fixedSize: size) }
    return .system(size: size, weight: .semibold, design: .serif)
  }

  static func of(_ theme: WidgetTheme, standardDark: Bool, scheme: ColorScheme, style: WidgetStyle? = nil) -> Palette {
    switch theme {
    case .standard: return Palette(dark: standardDark, style: style)
    case .light: return Palette(dark: false, style: style)
    case .dark: return Palette(dark: true, style: style)
    case .system: return Palette(dark: scheme == .dark, style: style)
    }
  }
}

private func fill(_ s: String?, _ n: Int) -> String { (s ?? "").replacingOccurrences(of: "{n}", with: "\(n)") }

/// Kopfzeile mit Logo
private struct Header: View {
  let text: String
  let color: Color
  /// größer, neben einer großen Überschrift (großes Kalender-Widget)
  var large = false
  var body: some View {
    HStack(spacing: large ? 8 : 6) {
      Image("AngaroLogo").resizable().scaledToFit().frame(width: large ? 24 : 16, height: large ? 24 : 16)
        .clipShape(RoundedRectangle(cornerRadius: large ? 6 : 4))
      if !text.isEmpty {
        Text(text.uppercased()).font(.system(size: large ? 14 : 11, weight: .heavy)).tracking(0.7).foregroundStyle(color).lineLimit(1)
      }
    }
  }
}

/// Größen: am iPhone auch Sperrbildschirm (Zubehör), am Mac nur Schreibtisch/Mitteilungszentrale
private var widgetFamilies: [WidgetFamily] {
  #if os(iOS)
  return [.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
  #else
  return [.systemSmall, .systemMedium, .systemLarge]
  #endif
}

private func url(_ s: String?) -> URL { URL(string: s ?? "") ?? URL(string: "angaro://widget/inbox?homeWidget=1")! }

// MARK: - Mail-Widget

struct MailEntry: TimelineEntry {
  let date: Date
  let data: MailData
  let theme: WidgetTheme
}

struct MailProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> MailEntry { MailEntry(date: Date(), data: sampleMail(), theme: .standard) }
  func snapshot(for configuration: ThemeIntent, in context: Context) async -> MailEntry {
    MailEntry(date: Date(), data: (context.isPreview ? nil : storedMail()) ?? sampleMail(), theme: configuration.theme)
  }
  func timeline(for configuration: ThemeIntent, in context: Context) async -> Timeline<MailEntry> {
    let entry = MailEntry(date: Date(), data: storedMail() ?? sampleMail(), theme: configuration.theme)
    // Die App stößt bei neuen Mails selbst eine Aktualisierung an; sonst alle 30 Minuten
    return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60)))
  }
}

private struct MailRow: View {
  let item: MailItem
  let caution: String
  let p: Palette
  var body: some View {
    Link(destination: url(item.url)) {
      HStack(alignment: .top, spacing: 8) {
        ZStack {
          Circle().fill(Color(hex: avatarColor(item.from)))
          Text(String(item.from.prefix(1)).uppercased()).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
        }.frame(width: 24, height: 24)
        VStack(alignment: .leading, spacing: 1) {
          HStack(spacing: 5) {
            if item.unread { Circle().fill(p.accent).frame(width: 6, height: 6) }
            Text(item.from).font(.system(size: 13, weight: .bold)).foregroundStyle(p.text).lineLimit(1)
            if item.danger {
              Text("⛨ " + caution).font(.system(size: 9.5, weight: .bold)).foregroundStyle(p.red)
                .padding(.horizontal, 6).padding(.vertical, 1.5).background(Capsule().fill(p.red.opacity(0.16)))
            }
          }
          Text(item.subject).font(.system(size: 12)).foregroundStyle(p.muted).lineLimit(1)
        }
        Spacer(minLength: 4)
        Text(item.time).font(.system(size: 11, weight: .semibold)).foregroundStyle(p.muted.opacity(0.85))
      }
    }
  }

  private func avatarColor(_ s: String) -> String {
    let colors = ["#3a7bd5", "#2e9e6a", "#8e5bd0", "#d0573b", "#6247ff", "#3aa6b9", "#c2477f"]
    let sum = s.unicodeScalars.reduce(0) { $0 + Int($1.value) }
    return colors[sum % colors.count]
  }
}

struct MailWidgetView: View {
  @Environment(\.widgetFamily) var family
  @Environment(\.colorScheme) var scheme
  let entry: MailEntry
  private var d: MailData { entry.data }
  private var p: Palette { Palette.of(entry.theme, standardDark: true, scheme: scheme, style: entry.data.style) }

  var body: some View {
    switch family {
    #if os(iOS)
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: 0) {
          Text("\(d.unread)").font(.system(size: 20, weight: .bold)).minimumScaleFactor(0.6)
          Image(systemName: d.warn > 0 ? "exclamationmark.shield" : "envelope").font(.system(size: 11, weight: .semibold))
        }
      }.widgetURL(url(d.links["inbox"]))
    case .accessoryInline:
      Label("\(d.unread) \(d.t["unread"] ?? "")", systemImage: "envelope").widgetURL(url(d.links["inbox"]))
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 1) {
        Label("\(d.unread) \(d.t["unread"] ?? "")", systemImage: "envelope").font(.system(size: 13, weight: .bold))
        if let first = d.items.first(where: { $0.unread }), !d.hide {
          Text(first.from).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Text(first.subject).font(.system(size: 12)).lineLimit(1).opacity(0.8)
        } else if d.warn > 0 {
          Text(d.t["warn"] ?? "").font(.system(size: 12)).lineLimit(2)
        }
      }.widgetURL(url(d.links["inbox"]))
    #endif
    case .systemSmall:
      small
    default:
      list(max: family == .systemLarge ? 6 : 2)
    }
  }

  private var small: some View {
    VStack(alignment: .leading, spacing: 0) {
      Header(text: d.t["inbox"] ?? "", color: p.accent)
      Text("\(d.unread)").font(p.heading(46)).foregroundStyle(p.text)
        .minimumScaleFactor(0.5).lineLimit(1).padding(.top, 8)
      Text(d.t["unread"] ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.muted)
      Spacer(minLength: 0)
      if d.warn > 0 {
        Text("⚠︎ " + (d.t["warn"] ?? "")).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(p.red).lineLimit(2)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .widgetURL(url(d.links["inbox"]))
    .containerBackground(for: .widget) { p.bg }
  }

  private func list(max: Int) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Header(text: "\(d.t["all"] ?? "") · \(d.t["new"] ?? "")", color: p.accent)
        Spacer()
        Link(destination: url(d.links["compose"])) {
          Image(systemName: "square.and.pencil").font(.system(size: 15, weight: .semibold)).foregroundStyle(p.text)
        }
      }
      if d.hide {
        Spacer(minLength: 0)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text("\(d.unread)").font(p.heading(40)).foregroundStyle(p.text)
          Text(d.t["unread"] ?? "").font(.system(size: 14, weight: .semibold)).foregroundStyle(p.muted)
        }
        Text(d.t["hidden"] ?? "").font(.system(size: 12)).foregroundStyle(p.muted)
        Spacer(minLength: 0)
      } else if d.items.isEmpty {
        Spacer()
        Text(d.t["empty"] ?? "").font(.system(size: 14, weight: .semibold)).foregroundStyle(p.muted)
        Spacer()
      } else {
        ForEach(Array(d.items.prefix(max).enumerated()), id: \.offset) { i, item in
          if i > 0 { Rectangle().fill(p.line).frame(height: 1) }
          MailRow(item: item, caution: d.t["caution"] ?? "", p: p)
        }
        Spacer(minLength: 0)
        if d.warn > 0 && max > 2 {
          Text("⚠︎ " + (d.t["warn"] ?? "")).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.red)
        }
      }
    }
    .widgetURL(url(d.links["inbox"]))
    .containerBackground(for: .widget) { p.bg }
  }
}

struct AngaroMailWidget: Widget {
  let kind = "AngaroMailWidget"
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: kind, intent: ThemeIntent.self, provider: MailProvider()) { entry in
      MailWidgetView(entry: entry)
    }
    .configurationDisplayName("Angaro Mail")
    .description(isGerman ? "Ungelesene Mails und Warnungen vom Safety Check." : "Unread mail and Safety Check warnings.")
    .supportedFamilies(widgetFamilies)
  }
}

// MARK: - Kalender (gemeinsam für Termin- und Monats-Widget)

struct CalEntry: TimelineEntry {
  let date: Date
  let data: CalData
  let theme: WidgetTheme
}

struct CalProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> CalEntry { CalEntry(date: Date(), data: sampleCalendar(), theme: .standard) }
  func snapshot(for configuration: ThemeIntent, in context: Context) async -> CalEntry {
    CalEntry(date: Date(), data: (context.isPreview ? nil : storedCalendar()) ?? sampleCalendar(), theme: configuration.theme)
  }
  func timeline(for configuration: ThemeIntent, in context: Context) async -> Timeline<CalEntry> {
    let data = storedCalendar() ?? sampleCalendar()
    let now = Date()
    // Neue Ansicht zu jedem Terminbeginn/-ende der nächsten 24 Stunden und um Mitternacht
    var times: [Date] = [now]
    let limit = now.addingTimeInterval(24 * 3600)
    for e in data.events where !e.allDay {
      for t in [e.startDate, e.endDate] where t > now && t < limit { times.append(t) }
      // „in 49 Min.“ läuft mit: in den 2 Stunden vor Beginn alle 5 Minuten, in den letzten 15 Minuten jede Minute
      // (vorher blieb der Wert vom letzten Wechsel stehen – z. B. „in 100 Min.“ fünf Minuten vor Beginn)
      var m = 120
      while m > 0 {
        let t = e.startDate.addingTimeInterval(TimeInterval(-m * 60))
        if t > now && t < limit { times.append(t) }
        m -= m > 15 ? 5 : 1
      }
    }
    let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(24 * 3600))
    times.append(midnight)
    let entries = Array(Set(times)).sorted().prefix(150).map { CalEntry(date: $0, data: data, theme: configuration.theme) }
    return Timeline(entries: entries, policy: .after(min(midnight.addingTimeInterval(60), now.addingTimeInterval(3 * 3600))))
  }
}

/// Formatierung und Auswahl der Termine – geteilt von beiden Kalender-Widgets
private struct CalHelper {
  let d: CalData
  let date: Date
  let cal = Calendar.current
  var locale: Locale { Locale(identifier: d.locale) }

  var upcoming: [CalItem] { d.events.filter { $0.endDate > date } }
  var today: [CalItem] { upcoming.filter { cal.isDate($0.startDate, inSameDayAs: date) || ($0.startDate < date && $0.endDate > date) } }

  func fmt(_ f: String, _ value: Date) -> String {
    let df = DateFormatter()
    df.locale = locale
    df.setLocalizedDateFormatFromTemplate(f)
    return df.string(from: value)
  }
  func time(_ value: Date) -> String {
    let df = DateFormatter()
    df.locale = locale
    df.timeStyle = .short
    df.dateStyle = .none
    return df.string(from: value)
  }
  func when(_ e: CalItem) -> String { e.allDay ? (d.t["allDay"] ?? "") : "\(time(e.startDate)) – \(time(e.endDate))" }
  func dayName(_ value: Date) -> String {
    if cal.isDate(value, inSameDayAs: date) { return d.t["today"] ?? "" }
    if let tm = cal.date(byAdding: .day, value: 1, to: date), cal.isDate(value, inSameDayAs: tm) { return d.t["tomorrow"] ?? "" }
    return fmt("EEEdMMM", value)
  }
  func dayLabel(_ value: Date) -> String {
    if cal.isDate(value, inSameDayAs: date) { return "\(d.t["today"] ?? "") · \(fmt("EEEdMMM", value))" }
    if let tm = cal.date(byAdding: .day, value: 1, to: date), cal.isDate(value, inSameDayAs: tm) {
      return "\(d.t["tomorrow"] ?? "") · \(fmt("EEEdMMM", value))"
    }
    return fmt("EEEEdMMM", value)
  }
  func relative(_ e: CalItem) -> String {
    if e.allDay { return d.t["allDay"] ?? "" }
    let mins = Int(e.startDate.timeIntervalSince(date) / 60)
    if mins <= 0 { return d.t["now"] ?? "" }
    if mins < 120 { return "\(time(e.startDate)) · \(fill(d.t["inMin"], mins))" }
    if !cal.isDate(e.startDate, inSameDayAs: date) { return "\(fmt("EEE", e.startDate)) \(time(e.startDate))" }
    return time(e.startDate)
  }
  /// Nur „in 49 Min.“ / „jetzt“ (für die rechte Spalte), sonst nil
  func soon(_ e: CalItem) -> String? {
    if e.allDay { return nil }
    let mins = Int(e.startDate.timeIntervalSince(date) / 60)
    if mins <= 0 { return d.t["now"] }
    return mins < 120 ? fill(d.t["inMin"], mins) : nil
  }
}

private struct EventRow: View {
  let e: CalItem
  let sub: String
  let p: Palette
  var trailing: String? = nil
  var body: some View {
    HStack(alignment: .center, spacing: 8) {
      RoundedRectangle(cornerRadius: 2).fill(Color(hex: e.color)).frame(width: 4).frame(maxHeight: 30)
      VStack(alignment: .leading, spacing: 1) {
        Text(e.title).font(.system(size: 13, weight: .bold)).foregroundStyle(p.text).lineLimit(1)
        Text(sub).font(.system(size: 12)).foregroundStyle(p.muted).lineLimit(1)
      }
      if let trailing {
        Spacer(minLength: 4)
        Text(trailing).font(.system(size: 11, weight: .bold)).foregroundStyle(p.muted).lineLimit(1)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }
}

/// Heutige Termine (oder die nächsten, wenn heute nichts mehr ansteht)
private struct TodayList: View {
  let h: CalHelper
  let p: Palette
  let max: Int
  var body: some View {
    let list = h.today.isEmpty ? Array(h.upcoming.prefix(max)) : Array(h.today.prefix(max))
    return VStack(alignment: .leading, spacing: 6) {
      Header(text: h.today.isEmpty ? (h.d.t["next"] ?? "")
        : "\(h.d.t["today"] ?? "") · \(h.today.count == 1 ? (h.d.t["oneEvent"] ?? "") : fill(h.d.t["events"], h.today.count))", color: p.accent)
      if list.isEmpty {
        Text(h.d.t["none"] ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.muted)
      }
      ForEach(list, id: \.self) { e in
        EventRow(e: e, sub: h.today.isEmpty ? "\(h.fmt("EEEdMMM", e.startDate)) · \(h.when(e))" : h.when(e), p: p)
      }
      Spacer(minLength: 0)
      let rest = h.today.count - list.count
      if rest > 0 && !h.today.isEmpty {
        Text(fill(h.d.t["more"], rest)).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.muted)
      }
    }
  }
}

// MARK: - Kalender-Widget (Termine)

struct CalendarWidgetView: View {
  @Environment(\.widgetFamily) var family
  @Environment(\.colorScheme) var scheme
  let entry: CalEntry
  private var d: CalData { entry.data }
  private var h: CalHelper { CalHelper(d: entry.data, date: entry.date) }
  private var p: Palette { Palette.of(entry.theme, standardDark: false, scheme: scheme, style: entry.data.style) }

  var body: some View {
    switch family {
    #if os(iOS)
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 1) {
        Text((d.t["next"] ?? "").uppercased()).font(.system(size: 10, weight: .heavy)).opacity(0.8)
        if let e = h.upcoming.first {
          Text(e.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
          Text(h.relative(e)).font(.system(size: 12, weight: .semibold)).opacity(0.85).lineLimit(1)
        } else {
          Text(d.t["none"] ?? "").font(.system(size: 13, weight: .semibold))
        }
      }.widgetURL(url(d.links["calendar"]))
    case .accessoryInline:
      if let e = h.upcoming.first {
        Label("\(e.title) · \(e.allDay ? (d.t["allDay"] ?? "") : h.time(e.startDate))", systemImage: "calendar").widgetURL(url(d.links["calendar"]))
      } else {
        Label(d.t["none"] ?? "", systemImage: "calendar").widgetURL(url(d.links["calendar"]))
      }
    case .accessoryCircular:
      ZStack {
        AccessoryWidgetBackground()
        VStack(spacing: -2) {
          Text(h.fmt("EEE", entry.date).uppercased()).font(.system(size: 10, weight: .heavy))
          Text(h.fmt("d", entry.date)).font(.system(size: 22, weight: .bold))
        }
      }.widgetURL(url(d.links["calendar"]))
    #endif
    case .systemSmall:
      small
    case .systemMedium:
      medium
    default:
      large
    }
  }

  private var dayBlock: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(h.fmt("EEEE", entry.date).uppercased()).font(.system(size: 12, weight: .heavy)).foregroundStyle(p.red).lineLimit(1)
      Text(h.fmt("d", entry.date)).font(p.heading(46)).foregroundStyle(p.text).lineLimit(1)
    }
  }

  private var small: some View {
    VStack(alignment: .leading, spacing: 4) {
      dayBlock
      if let e = h.upcoming.first {
        EventRow(e: e, sub: h.relative(e), p: p)
      } else {
        Text(d.t["none"] ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.muted)
      }
      Spacer(minLength: 0)
      let rest = max(0, h.today.count - 1)
      if rest > 0 { Text(fill(d.t["more"], rest)).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.muted) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .widgetURL(url(d.links["calendar"]))
    .containerBackground(for: .widget) { p.bg }
  }

  private var weekRow: some View {
    let start = h.cal.startOfDay(for: entry.date)
    return HStack(spacing: 2) {
      ForEach(0..<7, id: \.self) { i in
        let day = h.cal.date(byAdding: .day, value: i, to: start) ?? start
        VStack(spacing: 1) {
          Text(h.fmt("EEEEE", day)).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(p.muted)
          Text(h.fmt("d", day)).font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(i == 0 ? Color.white : p.text)
            .frame(width: 15, height: 15)
            .background(Circle().fill(i == 0 ? p.strong : Color.clear))
        }.frame(maxWidth: .infinity)
      }
    }
  }

  private var medium: some View {
    HStack(alignment: .top, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        dayBlock
        Spacer(minLength: 0)
        weekRow
      }.frame(width: 118)
      Rectangle().fill(p.line).frame(width: 1)
      TodayList(h: h, p: p, max: 2)
    }
    .widgetURL(url(d.links["calendar"]))
    .containerBackground(for: .widget) { p.bg }
  }

  private var large: some View {
    // Nach Tagen gruppiert, höchstens 6 Termine
    let shown = Array(h.upcoming.prefix(6))
    var days: [(Date, [CalItem])] = []
    for e in shown {
      let k = h.cal.startOfDay(for: max(e.startDate, entry.date))
      if let i = days.firstIndex(where: { $0.0 == k }) { days[i].1.append(e) } else { days.append((k, [e])) }
    }
    return VStack(alignment: .leading, spacing: 6) {
      HStack {
        Header(text: d.t["week"] ?? "", color: p.accent)
        Spacer()
        Link(destination: url(d.links["newEvent"])) {
          Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(p.text)
        }
      }
      if days.isEmpty {
        Spacer()
        Text(d.t["none"] ?? "").font(.system(size: 14, weight: .semibold)).foregroundStyle(p.muted)
      }
      ForEach(days, id: \.0) { day, list in
        Text(h.dayLabel(day).uppercased()).font(.system(size: 11.5, weight: .bold))
          .foregroundStyle(h.cal.isDate(day, inSameDayAs: entry.date) ? p.red : p.muted).padding(.top, 4)
        ForEach(list, id: \.self) { e in EventRow(e: e, sub: h.when(e), p: p) }
      }
      Spacer(minLength: 0)
      Link(destination: url(d.links["newEvent"])) {
        Text(d.t["newEvent"] ?? "").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
          .frame(maxWidth: .infinity).padding(.vertical, 8)
          .background(RoundedRectangle(cornerRadius: 12).fill(p.strong))
      }
    }
    .widgetURL(url(d.links["calendar"]))
    .containerBackground(for: .widget) { p.bg }
  }
}

struct AngaroCalendarWidget: Widget {
  let kind = "AngaroCalendarWidget"
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: kind, intent: ThemeIntent.self, provider: CalProvider()) { entry in
      CalendarWidgetView(entry: entry)
    }
    .configurationDisplayName(isGerman ? "Angaro Kalender" : "Angaro Calendar")
    .description(isGerman ? "Deine nächsten Termine – aus allen Kalendern." : "Your next events – from all calendars.")
    .supportedFamilies(widgetFamilies)
  }
}

// MARK: - Monats-Widget

private struct MonthGrid: View {
  let h: CalHelper
  let p: Palette
  let compact: Bool

  var body: some View {
    let cal = h.cal
    let month = h.d.month
    let start = month?.startDate ?? fallbackStart
    let monthNo = month?.month ?? cal.component(.month, from: h.date)
    let holidays = Set(month?.holidays ?? [])
    let days = (0..<42).map { cal.date(byAdding: .day, value: $0, to: start) ?? start }
    // 6. Woche weglassen, wenn sie ganz im Folgemonat liegt
    let weeks = cal.component(.month, from: days[35]) != monthNo ? 5 : 6
    let symbols = weekdaySymbols
    return VStack(spacing: compact ? 1 : 2) {
      HStack(spacing: 0) {
        ForEach(0..<7, id: \.self) { i in
          Text(symbols[i]).font(.system(size: compact ? 8 : 10, weight: .bold)).foregroundStyle(p.muted).frame(maxWidth: .infinity)
        }
      }
      ForEach(0..<weeks, id: \.self) { w in
        HStack(spacing: 0) {
          ForEach(0..<7, id: \.self) { i in
            let day = days[w * 7 + i]
            DayCell(
              number: cal.component(.day, from: day), inMonth: cal.component(.month, from: day) == monthNo,
              isToday: cal.isDate(day, inSameDayAs: h.date), red: i == 6 || holidays.contains(dayKey(day)),
              dots: month?.days[dayKey(day)] ?? [], compact: compact, p: p)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        }
      }
    }
  }

  private var fallbackStart: Date {
    let cal = h.cal
    let first = cal.date(from: cal.dateComponents([.year, .month], from: h.date)) ?? h.date
    let back = (cal.component(.weekday, from: first) + 5) % 7
    return cal.date(byAdding: .day, value: -back, to: first) ?? first
  }

  /// Montag zuerst, in der App-Sprache
  private var weekdaySymbols: [String] {
    let df = DateFormatter()
    df.locale = h.locale
    let s = df.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
    return Array(s[1...]) + [s[0]]
  }
}

private struct DayCell: View {
  let number: Int
  let inMonth: Bool
  let isToday: Bool
  let red: Bool
  let dots: [String]
  let compact: Bool
  let p: Palette

  var body: some View {
    let size: CGFloat = compact ? 15 : 24
    let color: Color = isToday ? .white : !inMonth ? p.faint : red ? p.red : p.text
    VStack(spacing: compact ? 0 : 1) {
      Text("\(number)")
        .font(.system(size: compact ? 9.5 : 12.5, weight: isToday ? .heavy : .semibold))
        .foregroundStyle(color)
        .frame(width: size, height: size)
        .background(Circle().fill(isToday ? p.strong : Color.clear))
      HStack(spacing: 2) {
        if inMonth {
          ForEach(Array(dots.prefix(compact ? 1 : 3).enumerated()), id: \.offset) { _, c in
            Circle().fill(Color(hex: c)).frame(width: compact ? 3 : 4, height: compact ? 3 : 4)
          }
        }
      }.frame(height: compact ? 3 : 5)
    }
  }
}

struct MonthWidgetView: View {
  @Environment(\.widgetFamily) var family
  @Environment(\.colorScheme) var scheme
  let entry: CalEntry
  private var d: CalData { entry.data }
  private var h: CalHelper { CalHelper(d: entry.data, date: entry.date) }
  private var p: Palette { Palette.of(entry.theme, standardDark: false, scheme: scheme, style: entry.data.style) }

  private var monthTitle: String { h.fmt(family == .systemLarge ? "MMMMyyyy" : "MMMM", entry.date) }

  var body: some View {
    content
      .widgetURL(url(d.links["calendar"]))
      .containerBackground(for: .widget) { p.bg }
  }

  @ViewBuilder
  private var content: some View {
    switch family {
    case .systemSmall:
      VStack(alignment: .leading, spacing: 3) {
        Text(monthTitle).font(p.heading(13)).foregroundStyle(p.text).lineLimit(1)
        MonthGrid(h: h, p: p, compact: true)
      }
    case .systemMedium:
      HStack(alignment: .top, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(monthTitle).font(p.heading(13)).foregroundStyle(p.text).lineLimit(1)
          MonthGrid(h: h, p: p, compact: true)
        }.frame(width: 150)
        TodayList(h: h, p: p, max: 2)
      }
    default:
      VStack(alignment: .leading, spacing: 4) {
        // Logo mittig auf Höhe des Monats
        HStack(alignment: .center) {
          Text(monthTitle).font(p.heading(20)).foregroundStyle(p.text).lineLimit(1)
          Spacer()
          Header(text: "", color: p.accent, large: true)  // nur das A
        }
        MonthGrid(h: h, p: p, compact: false)
        Rectangle().fill(p.line).frame(height: 1)
        let next = Array(h.upcoming.prefix(2))
        if next.isEmpty {
          Text(d.t["none"] ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.muted)
        }
        ForEach(Array(next.enumerated()), id: \.offset) { i, e in
          EventRow(e: e, sub: "\(h.dayName(max(e.startDate, entry.date))) · \(h.when(e))", p: p,
                   trailing: i == 0 ? h.soon(e) : nil)
        }
      }
    }
  }
}

struct AngaroMonthWidget: Widget {
  let kind = "AngaroMonthWidget"
  var body: some WidgetConfiguration {
    AppIntentConfiguration(kind: kind, intent: ThemeIntent.self, provider: CalProvider()) { entry in
      MonthWidgetView(entry: entry)
    }
    .configurationDisplayName(isGerman ? "Angaro Monat" : "Angaro Month")
    .description(isGerman ? "Der ganze Monat mit deinen Terminen." : "The whole month with your events.")
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
  }
}
