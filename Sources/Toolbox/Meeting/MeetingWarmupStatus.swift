import SwiftUI

/// History survives a relaunch. Readiness is only true while this process holds the unused engine.
struct MeetingWarmupRecord: Codable, Equatable, Sendable {
    static let message: StaticString = "Prepared NVIDIA speech before capture"
    let date: Date
    let milliseconds: Int?

    static func previous(in store: LogStore, metrics: MeetingMetrics) async -> Self? {
        await Task.detached(priority: .utility) {
            do {
                guard let event = try store.latestEvent(category: "meeting", message: String(describing: message), level: .info) else { return nil }
                let duration = event.metadata["elapsed_ms"].flatMap(Int.init)
                return Self(date: event.timestamp, milliseconds: duration)
            } catch {
                metrics.event("Couldn’t read the last speech warm-up", stage: .modelLoad, level: .warning, error: error)
                return nil
            }
        }.value
    }

    var summary: String {
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return "Last warm-up · " + time + (milliseconds.map { " · \($0) ms" } ?? "")
    }
}

enum MeetingWarmupStatus {
    case optional, warming, ready, installing, missing, checking, active, paused

    var guidance: String {
        switch self {
        case .optional: "Warm up before a call for a faster start. Skip it and NVIDIA loads automatically."
        case .warming: "Warming up NVIDIA…"
        case .ready: "Ready for your next meeting. No need to warm up again."
        case .installing: "Finish setting up the models before warming up."
        case .missing: "Install the models below to use NVIDIA."
        case .checking: "You can warm up after the audio check."
        case .active: "NVIDIA loads automatically for this meeting. No action needed."
        case .paused: "NVIDIA will reload automatically when you resume."
        }
    }

    var color: Color {
        switch self {
        case .ready: Theme.success
        case .optional, .warming, .missing, .paused: Theme.caution
        case .checking, .active, .installing: Theme.info
        }
    }

    var symbol: String {
        switch self {
        case .optional: "bolt.fill"
        case .ready: "checkmark.circle.fill"
        default: "info.circle"
        }
    }
}

extension MeetingModel {
    var warmupStatus: MeetingWarmupStatus {
        if warming { return .warming }
        if assets.step != nil { return .installing }
        if phase == .paused || phase == .pausing { return .paused }
        if running && !checking { return .active }
        if !assets.ready { return .missing }
        if warm { return .ready }
        return checking ? .checking : .optional
    }
}

struct MeetingWarmupAction: View {
    let status: MeetingWarmupStatus
    let prepare: () -> Void

    var body: some View {
        Group {
            switch status {
            case .ready:
                SuccessLabel("Ready").font(.callout.weight(.medium))
            case .warming:
                Text("Warming up…").font(.callout).foregroundStyle(Theme.caution)
            default:
                Button("Warm Up", action: prepare)
                    .buttonStyle(StatusButtonStyle(.preparation))
                    .disabled(status != .optional)
            }
        }.help(status.guidance)
    }
}

struct MeetingWarmupHint: View {
    let status: MeetingWarmupStatus
    let last: MeetingWarmupRecord?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: status.symbol).foregroundStyle(status.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(status.guidance).font(.callout).fixedSize(horizontal: false, vertical: true)
                Text(last?.summary ?? "No warm-up recorded").meetingHint()
            }
            Spacer(minLength: 0)
        }
        .padding(10).background(Theme.inset.opacity(0.7), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
