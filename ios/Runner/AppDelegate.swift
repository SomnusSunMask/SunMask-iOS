import Flutter
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(AlarmKit)
import AlarmKit
import SwiftUI
#endif

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    // Handywecker: Kanal "somnus/alarm" (ab iOS 26 über AlarmKit)
    if let registrar = self.registrar(forPlugin: "SomnusPhoneAlarm") {
      let channel = FlutterMethodChannel(name: "somnus/alarm", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        PhoneAlarm.handle(call, result: result)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

enum PhoneAlarm {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Anzeige auf dem Sperrbildschirm (Live-Aktivität, ab iOS 16.2)
    if call.method == "showStatus" || call.method == "cancelStatus" {
      #if canImport(ActivityKit)
      if #available(iOS 16.2, *) {
        LiveStatus.handle(call, result: result)
        return
      }
      #endif
      result(false)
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
      let date = Date(timeIntervalSince1970: millis / 1000.0)
      Task { @MainActor in
        guard await authorize() else {
          result(["ok": false, "error": "denied"])
          return
        }
        do {
          let id = UUID()
          let stop = AlarmButton(text: "Stopp", textColor: .white, systemImageName: "stop.circle")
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

#if canImport(ActivityKit)
/// Live-Aktivität: gestellter Lichtwecker bzw. Timer auf Sperrbildschirm und Dynamic Island.
@available(iOS 16.2, *)
enum LiveStatus {
  static func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let key = "\((args["id"] as? NSNumber)?.intValue ?? 0)"
    let running = Activity<SomnusAlarmAttributes>.activities.filter { $0.attributes.maskId == key }

    if call.method == "cancelStatus" {
      Task {
        for a in running { await a.end(nil, dismissalPolicy: .immediate) }
        result(true)
      }
      return
    }

    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      result(false)
      return
    }
    let millis = (args["when"] as? NSNumber)?.doubleValue ?? 0
    let end = Date(timeIntervalSince1970: millis / 1000.0)
    let state = SomnusAlarmAttributes.ContentState(
      isTimer: (args["countdown"] as? Bool) ?? false,
      end: end,
      title: (args["title"] as? String) ?? "Lichtwecker",
      subtitle: (args["text"] as? String) ?? "")
    let content = ActivityContent(state: state, staleDate: end.addingTimeInterval(60))
    let name = (args["sub"] as? String) ?? "Schlafmaske"

    Task {
      // Gleiche Maske und gleicher Name: aktualisieren; sonst neu starten.
      if let a = running.first, a.attributes.maskName == name {
        await a.update(content)
        for other in running.dropFirst() { await other.end(nil, dismissalPolicy: .immediate) }
        result(true)
        return
      }
      for a in running { await a.end(nil, dismissalPolicy: .immediate) }
      do {
        _ = try Activity.request(
          attributes: SomnusAlarmAttributes(maskName: name, maskId: key),
          content: content,
          pushType: nil)
        result(true)
      } catch {
        result(false)
      }
    }
  }
}
#endif
