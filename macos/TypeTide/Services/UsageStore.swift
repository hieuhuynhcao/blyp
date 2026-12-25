import Combine
import Foundation

/// What a service says one request used.
nonisolated struct TokenUsage: Equatable, Sendable {
    var input = 0
    var output = 0
    /// Only some services, such as OpenRouter, report the amount charged (USD).
    var cost: Double?

    init(input: Int, output: Int, cost: Double? = nil) { (self.input, self.output, self.cost) = (input, output, cost) }

    /// The `usage` object of an OpenAI-compatible reply.
    init?(openAI json: Any?) {
        guard let json = json as? [String: Any], let input = json["prompt_tokens"] as? Int else { return nil }
        let output = json["completion_tokens"] as? Int ?? 0
        // Some services leave thinking tokens out of completion_tokens, but they are billed.
        let total = json["total_tokens"] as? Int ?? 0
        self.init(input: input, output: max(output, total - input), cost: json["cost"] as? Double)
    }
}

/// One month of one model. Counts only: never any text.
struct UsageRow: Codable, Identifiable, Equatable {
    let month: String        // "2026-12"
    let profileID: String
    var name: String
    let model: String
    var requests = 0
    /// Requests for which the service gave no numbers, for example because they were stopped halfway.
    var unmeasured = 0
    var input = 0
    var output = 0
    var reportedCost = 0.0
    /// Tokens without a reported cost; the user's prices apply to these.
    var unpricedInput = 0
    var unpricedOutput = 0
    /// USD per million tokens, kept so the estimate survives deleting the profile.
    var inputPrice: Double?
    var outputPrice: Double?

    var id: String { "\(month)|\(profileID)|\(model)" }
    var needsPrice: Bool { unpricedInput + unpricedOutput > 0 && (inputPrice == nil || outputPrice == nil) }
    var cost: Double {
        guard !needsPrice else { return reportedCost }
        return reportedCost + (Double(unpricedInput) * (inputPrice ?? 0) + Double(unpricedOutput) * (outputPrice ?? 0)) / 1_000_000
    }
}

@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()
    private static let key = "cloudUsage"

    private let defaults: UserDefaults
    @Published private(set) var rows: [UsageRow]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        rows = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([UsageRow].self, from: $0) } ?? []
    }

    nonisolated static func month(of date: Date = .now) -> String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    /// Nil usage: the request was sent, but the service gave no numbers.
    func record(_ usage: TokenUsage?, for profile: LLMProfile, month: String = UsageStore.month()) {
        var row = rows.first { $0.month == month && $0.profileID == profile.id && $0.model == profile.model }
            ?? UsageRow(month: month, profileID: profile.id, name: profile.name, model: profile.model)
        row.name = profile.name
        row.requests += 1
        if let usage {
            row.input += usage.input
            row.output += usage.output
            if let cost = usage.cost { row.reportedCost += cost } else {
                row.unpricedInput += usage.input
                row.unpricedOutput += usage.output
            }
        } else {
            row.unmeasured += 1
        }
        row.inputPrice = profile.inputPrice ?? row.inputPrice
        row.outputPrice = profile.outputPrice ?? row.outputPrice
        if let index = rows.firstIndex(where: { $0.id == row.id }) { rows[index] = row } else { rows.append(row) }
        persist()
    }

    /// A price entered later also applies to what was already used.
    func updatePrices(from profile: LLMProfile) {
        let matches = rows.indices.filter { rows[$0].profileID == profile.id && rows[$0].model == profile.model }
        guard !matches.isEmpty else { return }
        for index in matches {
            rows[index].name = profile.name
            rows[index].inputPrice = profile.inputPrice
            rows[index].outputPrice = profile.outputPrice
        }
        persist()
    }

    func removeAll() {
        rows = []
        defaults.removeObject(forKey: Self.key)
    }

    private func persist() { defaults.set(try? JSONEncoder().encode(rows), forKey: Self.key) }
}
