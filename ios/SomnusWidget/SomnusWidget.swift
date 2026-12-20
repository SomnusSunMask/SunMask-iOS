import SwiftUI
import WidgetKit

/// Widget für Sperrbildschirm und Home-Bildschirm: zeigt den gestellten Lichtwecker bzw. Timer.
/// Die App schreibt die Daten in die gemeinsame App Group (siehe AppDelegate.swift, WidgetData).
private let appGroup = "group.com.somnus.sunmask"
private let blaugrau = Color(red: 122.0 / 255.0, green: 156.0 / 255.0, blue: 163.0 / 255.0)

struct AlarmEntry: TimelineEntry {
  let date: Date
  let title: String?     // "Lichtwecker 06:30" / "Timer · wach um 07:42"; nil = kein Wecker
  let text: String       // "Mit Handywecker" / "Lautlos – nur Licht" bzw. Leertext
  let mask: String
  let end: Date?
  let isTimer: Bool
  var short: String = ""      // "Wach 15:27" – für den Sperrbildschirm
  var modeShort: String = ""  // "Lautlos" / "Mit Handywecker"
}

struct StoredAlarm {
  let title: String
  let text: String
  let mask: String
  let end: Date
  let isTimer: Bool
  let short: String
  let modeShort: String
}

enum Store {
  static func load() -> (alarms: [StoredAlarm], empty: String) {
    let d = UserDefaults(suiteName: appGroup)
    let empty = d?.string(forKey: "emptyText") ?? "Kein Lichtwecker"
    let raw = d?.dictionary(forKey: "alarms") as? [String: [String: Any]] ?? [:]
    let list = raw.values.compactMap { v -> StoredAlarm? in
      guard let t = v["title"] as? String, let e = v["end"] as? Double else { return nil }
      return StoredAlarm(
        title: t,
        text: v["text"] as? String ?? "",
        mask: v["mask"] as? String ?? "",
        end: Date(timeIntervalSince1970: e),
        isTimer: v["timer"] as? Bool ?? false,
        short: v["short"] as? String ?? t,
        modeShort: v["modeShort"] as? String ?? (v["text"] as? String ?? ""))
    }
    return (list.sorted { $0.end < $1.end }, empty)
  }
}

struct Provider: TimelineProvider {
  func placeholder(in context: Context) -> AlarmEntry {
    AlarmEntry(date: Date(), title: "Lichtwecker 06:30", text: "Lautlos – nur Licht", mask: "Schlafmaske",
               end: nil, isTimer: false)
  }

  func getSnapshot(in context: Context, completion: @escaping (AlarmEntry) -> Void) {
    completion(entries().first ?? placeholder(in: context))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<AlarmEntry>) -> Void) {
    completion(Timeline(entries: entries(), policy: .never))
  }

  /// Ein Eintrag für jetzt und je einer kurz nach jeder Weckzeit – so springt das Widget
  /// von selbst zum nächsten Wecker bzw. auf "Kein Lichtwecker".
  private func entries() -> [AlarmEntry] {
    let (alarms, empty) = Store.load()
    let now = Date()
    let upcoming = alarms.filter { $0.end.addingTimeInterval(60) > now }
    var result: [AlarmEntry] = []
    var start = now
    for (i, a) in upcoming.enumerated() {
      result.append(AlarmEntry(date: start, title: a.title, text: a.text, mask: a.mask, end: a.end, isTimer: a.isTimer,
                               short: a.short.isEmpty ? a.title : a.short,
                               modeShort: a.modeShort.isEmpty ? a.text : a.modeShort))
      start = a.end.addingTimeInterval(60)
      if i == upcoming.count - 1 {
        result.append(AlarmEntry(date: start, title: nil, text: empty, mask: "", end: nil, isTimer: false))
      }
    }
    if result.isEmpty {
      result.append(AlarmEntry(date: now, title: nil, text: empty, mask: "", end: nil, isTimer: false))
    }
    return result
  }
}

struct SomnusWidgetView: View {
  @Environment(\.widgetFamily) var family
  let entry: AlarmEntry

  var icon: String { entry.title == nil ? "moon.zzz" : "sunrise.fill" }

  var body: some View {
    switch family {
    case .accessoryInline:
      // Über der Uhr steht schon das Datum – nur das Nötigste
      Label(entry.title == nil ? entry.text : entry.short, systemImage: icon)
    case .accessoryCircular:
      VStack(spacing: 1) {
        Image(systemName: icon).font(.system(size: 14))
        if let end = entry.end {
          if entry.isTimer {
            Text(end, style: .timer).font(.system(size: 11).monospacedDigit()).multilineTextAlignment(.center)
          } else {
            Text(end, style: .time).font(.system(size: 12, weight: .semibold))
          }
        }
      }
    case .accessoryRectangular:
      VStack(alignment: .leading, spacing: 1) {
        Label(entry.title == nil ? entry.text : entry.short, systemImage: icon)
          .font(.headline)
          .lineLimit(1)
          .minimumScaleFactor(0.75)
        if entry.title != nil {
          Text(entry.modeShort).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
          if entry.isTimer, let end = entry.end {
            Text(end, style: .timer).font(.caption.monospacedDigit()).lineLimit(1)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    default:
      VStack(alignment: .leading, spacing: 6) {
        Image(systemName: icon).font(.title2).foregroundColor(blaugrau)
        Spacer(minLength: 0)
        if !entry.mask.isEmpty {
          Text(entry.mask.uppercased()).font(.caption2.weight(.semibold)).foregroundColor(blaugrau)
        }
        Text(entry.title ?? entry.text).font(.headline).foregroundColor(.white)
        if entry.title != nil {
          Text(entry.text).font(.caption).foregroundColor(.white.opacity(0.65))
          if entry.isTimer, let end = entry.end {
            Text(end, style: .timer).font(.title3.monospacedDigit()).foregroundColor(.white)
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
}

struct WidgetBackground: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 17.0, *) {
      content.containerBackground(Color.black, for: .widget)
    } else {
      content.padding().background(Color.black)
    }
  }
}

@main
struct SomnusWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "SomnusWidget", provider: Provider()) { entry in
      SomnusWidgetView(entry: entry).modifier(WidgetBackground())
    }
    .configurationDisplayName("Somnus")
    .description("Gestellter Lichtwecker · Light alarm")
    .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular, .systemSmall])
  }
}
