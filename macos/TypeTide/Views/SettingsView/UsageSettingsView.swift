import SwiftUI

struct UsageSettingsView: View {
    @ObservedObject private var store = UsageStore.shared
    @ObservedObject private var llms = LLMProfileStore.shared
    @State private var month = UsageStore.month()
    @State private var editing: LLMProfile?
    @State private var confirmsReset = false

    private var months: [String] { Set(store.rows.map(\.month) + [UsageStore.month()]).sorted(by: >) }
    private var rows: [UsageRow] {
        store.rows.filter { $0.month == month }.sorted { ($0.cost, $0.input) > ($1.cost, $1.input) }
    }

    var body: some View {
        Form {
            Section {
                Picker(tr("Month"), selection: $month) {
                    ForEach(months, id: \.self) { Text(Self.title($0)).tag($0) }
                }
                LabeledContent(tr("Estimated cost"), value: cost(rows))
                LabeledContent(tr("Tokens sent"), value: rows.reduce(0) { $0 + $1.input }.formatted())
                LabeledContent(tr("Tokens received"), value: rows.reduce(0) { $0 + $1.output }.formatted())
                LabeledContent(tr("Requests"), value: rows.reduce(0) { $0 + $1.requests }.formatted())
            } header: {
                SettingsSectionHeader(symbol: "dollarsign.circle.fill", color: .mint, title: tr("Cloud usage"),
                                      subtitle: tr("Translations on this Mac are free and not counted"))
            }

            Section {
                if rows.isEmpty {
                    SettingsEmptyState(title: tr("Nothing used yet"),
                                       message: tr("Translate with a cloud LLM and its tokens appear here."),
                                       symbol: "chart.bar", tint: .secondary)
                }
                ForEach(rows) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                            Text(row.model).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Text(tr("%@ sent · %@ received · %@ requests", row.input.formatted(), row.output.formatted(), row.requests.formatted()))
                                .font(.caption).foregroundStyle(.secondary)
                            if row.unmeasured > 0 {
                                Text(tr("%@ requests without numbers from the service", row.unmeasured.formatted()))
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        if row.needsPrice, let profile = llms.profiles.first(where: { $0.id == row.profileID && $0.model == row.model }) {
                            Button(tr("Enter Price…")) { editing = profile }
                        } else {
                            Text(cost([row])).monospacedDigit()
                        }
                    }
                }
            } header: {
                SettingsSectionHeader(symbol: "server.rack", color: .teal, title: tr("By LLM"))
            }

            Section {
                SettingsNote(text: tr("Token counts come from each service. The cost is an estimate from the prices you enter, without cache discounts, free tiers or taxes. OpenRouter reports its own cost. The bill on the service’s website is the correct one."))
                SettingsNote(text: tr("Only counts are stored, on this Mac. Counting starts with this version."), symbol: "lock.shield.fill", tint: .green)
                Button(tr("Reset Usage…"), role: .destructive) { confirmsReset = true }
                    .disabled(store.rows.isEmpty)
            }
        }
        .settingsPage(tr("Usage"))
        .sheet(item: $editing) { LLMEditor(profile: $0, key: llms.key(for: $0)) }
        .confirmationDialog(tr("Delete all usage numbers?"), isPresented: $confirmsReset) {
            Button(tr("Delete"), role: .destructive) { store.removeAll() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(tr("This doesn’t change anything at the services."))
        }
    }

    private func cost(_ rows: [UsageRow]) -> String {
        let total = rows.reduce(0) { $0 + $1.cost }
        let text = "\(total.formatted(.number.precision(.fractionLength(2...4)))) USD"
        guard rows.contains(where: \.needsPrice) else { return text }
        return total > 0 ? tr("%@ + LLMs without a price", text) : tr("No price entered")
    }

    static func title(_ month: String) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar(identifier: .gregorian).date(from: .init(year: parts[0], month: parts[1])) else { return month }
        return date.formatted(.dateTime.month(.wide).year().locale(AppLanguage.current.locale))
    }
}
