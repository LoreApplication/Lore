import SwiftUI

// "People with my number can find me" (`users.findable_by_number`): whether your account comes up when
// someone who has your number checks their contacts. On unless you turn it off. The server decides
// (`match_contacts`, `match_contact_hashes`), so off holds for every version of the app.

@MainActor
final class FindableByNumberModel: ObservableObject {
    static let title = "People with my number can find me"
    static let icon = "phone"
    static let line = "When they check their contacts, Lore shows them your name, photo and @username."
    /// With the switch off.
    static let lineOff = "Off, so checking their contacts doesn't show them your account."
    nonisolated static let saveFailed = "Couldn't save. Check your connection and try again."

    @Published private(set) var isOn = true
    /// False until the server has answered, and for as long as it has no such setting: no row then.
    @Published private(set) var available = false
    @Published private(set) var saving = false
    /// A change that didn't go through. The switch is back where it was.
    @Published private(set) var failure: String?

    /// Tests and screenshots swap these.
    var fetch: () async throws -> Bool? = { try await SupabaseAPI.shared.fetchFindableByNumber() }
    var save: (Bool) async throws -> Bool = { try await SupabaseAPI.shared.setFindableByNumber($0) }

    /// Goes up with every change. The page reads the setting again each time it shows, and an answer
    /// asked for before a change is the old one.
    private var changes = 0

    func load() async {
        let asked = changes
        guard let value = try? await fetch(), asked == changes else { return }
        isOn = value
        available = true
    }

    /// Shows the new value straight away, and puts the old one back if the server didn't take it.
    func set(_ on: Bool) async {
        guard available, !saving, on != isOn else { return }
        isOn = on
        changes += 1
        saving = true
        failure = nil
        do {
            isOn = try await save(on)
        } catch {
            isOn = !on
            failure = Self.saveFailed
        }
        saving = false
    }
}

/// The switch and its line, for one Settings row. Nothing until the server has the setting. Whoever
/// shows it calls `model.load()`.
struct FindableByNumberRow: View {
    @ObservedObject var model: FindableByNumberModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if model.available {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                toggle
                Text(model.isOn ? FindableByNumberModel.line : FindableByNumberModel.lineOff)
                    .foregroundColor(Theme.textSecondary)
                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                if let failure = model.failure {
                    Text(failure).foregroundColor(Theme.accent)
                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var toggle: some View {
        let isOn = Binding(get: { model.isOn }, set: { on in Task { await model.set(on) } })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: FindableByNumberModel.title, icon: FindableByNumberModel.icon)
                        .accessibilityHidden(true)
                    Toggle(FindableByNumberModel.title, isOn: isOn).labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    SettingsRowLabel(title: FindableByNumberModel.title, icon: FindableByNumberModel.icon)
                }
            }
        }
        .tint(Theme.accent)
        .disabled(model.saving)
    }
}
