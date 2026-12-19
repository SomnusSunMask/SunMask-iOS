import Flutter
import UIKit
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
