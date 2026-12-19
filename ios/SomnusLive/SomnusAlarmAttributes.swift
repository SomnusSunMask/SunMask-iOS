import ActivityKit
import Foundation

/// Gemeinsam für App und Sperrbildschirm-Erweiterung: gestellter Lichtwecker bzw. Timer einer Maske.
@available(iOS 16.1, *)
struct SomnusAlarmAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var isTimer: Bool
    /// Weckzeit bzw. Ende des Timers
    var end: Date
    /// z. B. "Lichtwecker 06:30" oder "Timer · wach um 07:42"
    var title: String
    /// "Mit Handywecker" oder "Lautlos – nur Licht"
    var subtitle: String
  }

  var maskName: String
  var maskId: String
}
