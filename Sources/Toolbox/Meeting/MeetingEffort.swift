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

/// Accept only a Fast tier explicitly offered for the selected model. The
/// service's display name and the value sent over the wire can differ.
enum MeetingFastTier: String, Sendable {
    case priority, fast
}

struct MeetingProcessingCounts: Equatable, Sendable {
    private(set) var requested = 0
    private(set) var fast = 0
    private(set) var standard = 0
    private(set) var unreported = 0
    var total: Int { fast + standard + unreported }

    mutating func record(_ tier: MeetingStream.Processing, fastRequested: Bool) {
        if fastRequested { requested += 1 }
        switch tier {
        case .fast: fast += 1
        case .standard: standard += 1
        case .unreported: unreported += 1
        }
    }

    var summary: String {
        "\(fast) Fast  ·  \(standard) Standard  ·  \(unreported) unreported"
    }
}

struct MeetingModelChoice: Decodable, Equatable, Identifiable {
    let slug: String
    let label: String
    let visibility: String
    let efforts: [MeetingEffort]
    let liveDefault: MeetingEffort?
    let fastTier: MeetingFastTier?
    var id: String { slug }

    private enum CodingKeys: String, CodingKey {
        case slug, name = "display_name", visibility
        case levels = "supported_reasoning_levels", preferred = "default_reasoning_level"
        case tiers = "service_tiers"
    }

    private struct Level: Decodable {
        let effort: String?
    }

    private struct Tier: Decodable {
        let id: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        slug = try container.decode(String.self, forKey: .slug)
        label = try container.decodeIfPresent(String.self, forKey: .name) ?? slug
        visibility = try container.decode(String.self, forKey: .visibility)
        let tiers = (try? container.decode([Tier].self, forKey: .tiers)) ?? []
        fastTier = tiers.compactMap { $0.id.flatMap(MeetingFastTier.init(rawValue:)) }.first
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
        fastOptIn = nil
    }
}

extension MeetingOpenAI {
    func restorePreferences(from settings: MeetingSettings) {
        livePreferences = settings.preferredLiveEfforts ?? [:]
        if let saved = settings.fastOptIn, account?.id == saved.accountID { fastLiveModels = saved.models }
        else { fastLiveModels = [] }
        if let slug = settings.preferredChatModel, models.contains(where: { $0.slug == slug }) { selected = slug }
    }

    var selectedModel: MeetingModelChoice? { models.first { $0.slug == selected } }
    var liveEffort: MeetingEffort? { selectedModel?.liveEffort(preference: livePreferences[selected]) }
    var liveTier: MeetingFastTier? { fastLiveModels.contains(selected) ? selectedModel?.fastTier : nil }
}

extension MeetingModel {
    func selectFastMode(_ enabled: Bool) {
        guard let account = plan.account, serviceAvailable, !running, !library.readError, plan.selectedModel?.fastTier != nil,
              enabled != (plan.liveTier != nil) else { return }
        if enabled { plan.fastLiveModels.insert(plan.selected) }
        else { plan.fastLiveModels.remove(plan.selected) }
        library.settings.fastOptIn = plan.fastLiveModels.isEmpty ? nil : .init(accountID: account.id, models: plan.fastLiveModels)
        performance.metrics.event("Changed live Fast mode", ["enabled": enabled ? 1 : 0], stage: .auth)
    }

    func selectLiveEffort(_ effort: MeetingEffort) {
        guard serviceAvailable, !running, plan.selectedModel?.efforts.contains(effort) == true, plan.liveEffort != effort else { return }
        plan.livePreferences[plan.selected] = effort.rawValue
        library.settings.preferredLiveEfforts = plan.livePreferences
        performance.metrics.event("Changed live reasoning effort", ["effort_" + effort.rawValue: 1], stage: .auth)
    }
}
