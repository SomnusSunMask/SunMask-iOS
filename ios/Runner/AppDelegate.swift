import Flutter
import UIKit
import UserNotifications
import WidgetKit
#if canImport(AlarmKit)
import AlarmKit
import SwiftUI
#endif

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Muss vor dem Ende von didFinishLaunching gesetzt sein: stille Mitteilung auch bei offener App
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // UIScene-Lebenszyklus (Pflicht ab iOS/iPadOS 27): Plugins und eigene Kanäle werden erst hier
  // registriert, wenn die Flutter-Engine der Szene bereit ist.
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Handywecker, Mitteilung und Widget: Kanal "somnus/alarm"
    let channel = FlutterMethodChannel(
      name: "somnus/alarm",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { call, result in
      PhoneAlarm.handle(call, result: result)
    }
  }

  // Eigene Status-Mitteilung bei geöffneter App: nur in die Liste, kein Banner, kein Ton.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.identifier.hasPrefix(StatusNotice.prefix) {
      if #available(iOS 14.0, *) {
        completionHandler([.list])
      } else {
        completionHandler([])
      }
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }
}

enum PhoneAlarm {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Stille Mitteilung mit dem gestellten Lichtwecker
    if call.method == "showStatus" || call.method == "cancelStatus" {
      StatusNotice.handle(call, result: result)
      return
    }
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      PhoneAlarmKit.handle(call, result: result)
      return
    }
    #endif
    // Vor iOS 26 gibt es keine Wecker-Schnittstelle für Apps.
    switch call.method {
    case "supported", "authorize": result(false)
    case "set": result(["ok": false, "error": "unsupported"])
    case "cancel": result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct SomnusAlarmData: AlarmMetadata {}

@available(iOS 26.0, *)
enum PhoneAlarmKit {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "supported":
      result(true)
    case "authorize":
      Task { @MainActor in
        result(await authorize())
      }
    case "set":
      guard let args = call.arguments as? [String: Any],
            let millis = (args["time"] as? NSNumber)?.doubleValue else {
        result(["ok": false, "error": "failed"])
        return
      }
      let title = (args["title"] as? String) ?? "Somnus"
      let stopText = (args["stop"] as? String) ?? "Stopp"
      let date = Date(timeIntervalSince1970: millis / 1000.0)
      Task { @MainActor in
        guard await authorize() else {
          result(["ok": false, "error": "denied"])
          return
        }
        do {
          let id = UUID()
          let stop = AlarmButton(text: LocalizedStringResource(stringLiteral: stopText), textColor: .white, systemImageName: "stop.circle")
          let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: title),
            stopButton: stop,
            secondaryButton: nil,
            secondaryButtonBehavior: nil)
          let attributes = AlarmAttributes<SomnusAlarmData>(
            presentation: AlarmPresentation(alert: alert),
            metadata: SomnusAlarmData(),
            tintColor: Color(red: 122.0 / 255.0, green: 156.0 / 255.0, blue: 163.0 / 255.0))
          let config = AlarmManager.AlarmConfiguration<SomnusAlarmData>(
            schedule: .fixed(date),
            attributes: attributes)
          _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
          result(["ok": true, "id": id.uuidString])
        } catch {
          result(["ok": false, "error": "failed"])
        }
      }
    case "cancel":
      if let s = call.arguments as? String, let id = UUID(uuidString: s) {
        try? AlarmManager.shared.cancel(id: id)
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @MainActor
  static func authorize() async -> Bool {
    switch AlarmManager.shared.authorizationState {
    case .authorized:
      return true
    case .denied:
      return false
    default:
      do {
        return try await AlarmManager.shared.requestAuthorization() == .authorized
      } catch {
        return false
      }
    }
  }
}
#endif

/// Stille Mitteilung "Lichtwecker 06:30 · Lautlos – nur Licht": ohne Ton und Banner, bleibt in der
/// Mitteilungszentrale und auf dem Sperrbildschirm, bis die App sie ersetzt oder entfernt.
enum StatusNotice {
  static let prefix = "somnus.status."

  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = prefix + "\((args["id"] as? NSNumber)?.intValue ?? 0)"
    let center = UNUserNotificationCenter.current()

    // Widget (Sperr-/Home-Bildschirm) bekommt dieselben Daten – unabhängig von der Mitteilungs-Erlaubnis
    WidgetData.save(id: id, args: call.method == "showStatus" ? args : nil, empty: args["empty"] as? String)

    if call.method == "cancelStatus" {
      center.removeDeliveredNotifications(withIdentifiers: [id])
      center.removePendingNotificationRequests(withIdentifiers: [id])
      result(true)
      return
    }

    let title = (args["title"] as? String) ?? "Lichtwecker"
    let body = (args["text"] as? String) ?? ""
    let sub = (args["sub"] as? String) ?? ""

    center.requestAuthorization(options: [.alert]) { granted, _ in
      guard granted else {
        DispatchQueue.main.async { result(false) }
        return
      }
      center.getDeliveredNotifications { delivered in
        // Gleicher Inhalt schon da (z. B. beim App-Start): nicht erneut zustellen
        if delivered.contains(where: {
          $0.request.identifier == id && $0.request.content.title == title && $0.request.content.body == body
        }) {
          DispatchQueue.main.async { result(true) }
          return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = sub
        content.body = body
        content.sound = nil
        content.threadIdentifier = "somnus.status"
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .passive
        }
        center.removeDeliveredNotifications(withIdentifiers: [id])
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
          DispatchQueue.main.async { result(error == nil) }
        }
      }
    }
  }
}

/// Daten für das Widget in der gemeinsamen App Group (group.com.somnus.sunmask).
enum WidgetData {
  static let suite = "group.com.somnus.sunmask"

  static func save(id: String, args: [String: Any]?, empty: String?) {
    guard let d = UserDefaults(suiteName: suite) else { return }
    var all = d.dictionary(forKey: "alarms") as? [String: [String: Any]] ?? [:]
    if let a = args {
      all[id] = [
        "title": (a["title"] as? String) ?? "",
        "text": (a["text"] as? String) ?? "",
        "mask": (a["sub"] as? String) ?? "",
        "end": ((a["when"] as? NSNumber)?.doubleValue ?? 0) / 1000.0,
        "timer": (a["countdown"] as? Bool) ?? false,
        "short": (a["short"] as? String) ?? "",
        "modeShort": (a["modeShort"] as? String) ?? "",
      ]
    } else {
      all.removeValue(forKey: id)
    }
    d.set(all, forKey: "alarms")
    if let e = empty { d.set(e, forKey: "emptyText") }
    if #available(iOS 14.0, *) {
      WidgetCenter.shared.reloadAllTimelines()
    }
  }
}
