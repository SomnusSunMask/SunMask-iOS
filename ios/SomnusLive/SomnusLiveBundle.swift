import ActivityKit
import SwiftUI
import WidgetKit

/// Sperrbildschirm und Dynamic Island: zeigt den gestellten Lichtwecker bzw. Timer.
@main
struct SomnusLiveBundle: WidgetBundle {
  var body: some Widget {
    SomnusLiveActivity()
  }
}

private let blaugrau = Color(red: 122.0 / 255.0, green: 156.0 / 255.0, blue: 163.0 / 255.0)

struct SomnusLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: SomnusAlarmAttributes.self) { context in
      LockScreenView(state: context.state, maskName: context.attributes.maskName, stale: context.isStale)
        .activityBackgroundTint(Color.black.opacity(0.8))
        .activitySystemActionForegroundColor(blaugrau)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "sunrise.fill").foregroundColor(blaugrau).font(.title2)
        }
        DynamicIslandExpandedRegion(.trailing) {
          RightTime(state: context.state, stale: context.isStale)
            .font(.title2.monospacedDigit())
            .foregroundColor(.white)
        }
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading, spacing: 2) {
            Text(context.state.title).font(.headline)
            Text(context.state.subtitle).font(.subheadline).foregroundColor(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      } compactLeading: {
        Image(systemName: "sunrise.fill").foregroundColor(blaugrau)
      } compactTrailing: {
        RightTime(state: context.state, stale: context.isStale)
          .font(.caption.monospacedDigit())
          .foregroundColor(blaugrau)
          .frame(maxWidth: 52)
      } minimal: {
        Image(systemName: "sunrise.fill").foregroundColor(blaugrau)
      }
      .keylineTint(blaugrau)
    }
  }
}

/// Timer: Countdown; Weckzeit: die Uhrzeit.
struct RightTime: View {
  let state: SomnusAlarmAttributes.ContentState
  let stale: Bool

  var body: some View {
    if stale || state.end <= Date() {
      Image(systemName: "checkmark")
    } else if state.isTimer {
      Text(timerInterval: Date()...state.end, countsDown: true)
        .multilineTextAlignment(.trailing)
    } else {
      Text(state.end, style: .time)
        .multilineTextAlignment(.trailing)
    }
  }
}

struct LockScreenView: View {
  let state: SomnusAlarmAttributes.ContentState
  let maskName: String
  let stale: Bool

  var body: some View {
    HStack(alignment: .center, spacing: 14) {
      Image(systemName: "sunrise.fill")
        .font(.title)
        .foregroundColor(blaugrau)
      VStack(alignment: .leading, spacing: 3) {
        Text(maskName.uppercased())
          .font(.caption2.weight(.semibold))
          .foregroundColor(blaugrau)
        Text(stale ? "Weckzeit erreicht" : state.title)
          .font(.headline)
          .foregroundColor(.white)
        Text(state.subtitle)
          .font(.subheadline)
          .foregroundColor(.white.opacity(0.65))
      }
      Spacer(minLength: 8)
      if state.isTimer && !stale && state.end > Date() {
        Text(timerInterval: Date()...state.end, countsDown: true)
          .font(.title2.monospacedDigit().weight(.light))
          .foregroundColor(.white)
          .multilineTextAlignment(.trailing)
          .frame(maxWidth: 110, alignment: .trailing)
      }
    }
    .padding(16)
  }
}
