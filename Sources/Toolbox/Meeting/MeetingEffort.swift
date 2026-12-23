import Foundation

enum MeetingEffort: String, CaseIterable, Sendable {
    case off = "none", minimal, low, medium, high, xhigh, max

    var title: String {
        switch self {
        case .off: "None"
        case .low: "Light"
        case .xhigh: "Extra high"
        default: rawValue.capitalized
        }
    }

    var hint: String {
        switch self {
        case .off: "No extra reasoning. Useful when you need an immediate cue."
        case .minimal, .low: "Less reasoning for a quicker reply."
        case .medium: "A balance between speed and detail."
        case .high, .xhigh, .max: "More reasoning can take longer and use more of your plan."
        }
    }
}

struct MeetingModelChoice: Decodable, Equatable, Identifiable {
    let slug: String
    let label: String
    let visibility: String
    let efforts: [MeetingEffort]
    let liveDefault: MeetingEffort?
    var id: String { slug }

    private enum CodingKeys: String, CodingKey {
        case slug, name = "display_name", visibility
        case levels = "supported_reasoning_levels", preferred = "default_reasoning_level"
    }

    private struct Level: Decodable {
        let effort: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        slug = try container.decode(String.self, forKey: .slug)
        label = try container.decodeIfPresent(String.self, forKey: .name) ?? slug
        visibility = try container.decode(String.self, forKey: .visibility)
        let levels = (try? container.decode([Level].self, forKey: .levels)) ?? []
        var supported = Set(levels.compactMap { $0.effort.flatMap(MeetingEffort.init(rawValue:)) })
        // The sign-in catalog lists reasoning levels. Luna also supports turning reasoning
        // off in Responses. Keep the existing live defaults for older catalog responses.
        if slug == "gpt-6-luna" { supported.insert(.off) }
        if slug == "gpt-6.3-astra" && !container.contains(.levels) { supported.insert(.low) }
        efforts = MeetingEffort.allCases.filter { supported.contains($0) }
        let preferred = (try? container.decode(String.self, forKey: .preferred)).flatMap(MeetingEffort.init(rawValue:))
        if slug == "gpt-6-luna" { liveDefault = .off }
        else if slug == "gpt-6.3-astra", supported.contains(.low) { liveDefault = .low }
        else if let preferred, supported.contains(preferred) { liveDefault = preferred }
        else { liveDefault = efforts.first }
    }

    func liveEffort(preference: String?) -> MeetingEffort? {
        guard let preference, let chosen = MeetingEffort(rawValue: preference), efforts.contains(chosen) else { return liveDefault }
        return chosen
    }
}

extension MeetingSettings {
    mutating func forgetChatPreferences() {
        preferredChatModel = nil
        preferredLiveEfforts = nil
    }
}

extension MeetingOpenAI {
    func restorePreferences(from settings: MeetingSettings) {
        livePreferences = settings.preferredLiveEfforts ?? [:]
        if let slug = settings.preferredChatModel, models.contains(where: { $0.slug == slug }) { selected = slug }
    }

    var selectedModel: MeetingModelChoice? { models.first { $0.slug == selected } }
    var liveEffort: MeetingEffort? { selectedModel?.liveEffort(preference: livePreferences[selected]) }
}

extension MeetingModel {
    func selectLiveEffort(_ effort: MeetingEffort) {
        guard serviceAvailable, !running, plan.selectedModel?.efforts.contains(effort) == true, plan.liveEffort != effort else { return }
        plan.livePreferences[plan.selected] = effort.rawValue
        library.settings.preferredLiveEfforts = plan.livePreferences
        performance.metrics.event("Changed live reasoning effort", ["effort_" + effort.rawValue: 1], stage: .auth)
    }
}
