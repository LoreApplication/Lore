import SwiftUI
import LoreCore

/// First-run state. Kept per account on this device, so a second account still gets the intro.
enum Onboarding {
    private static var key: String { "onboardingDone.\(SupabaseAPI.shared.userId ?? "")" }
    static var isDone: Bool { UserDefaults.standard.bool(forKey: key) }
    static func markDone() { UserDefaults.standard.set(true, forKey: key) }
}

struct OnboardingView: View {
    @Binding var isPresented: Bool
    @State private var step: Step = .lore
    @State private var showFindFriends = false

    enum Step: Int, CaseIterable {
        case lore, log, friends

        var title: String {
            switch self {
            case .lore: return "Your nights out, ranked"
            case .log: return "The morning after"
            case .friends: return "Bring your friends"
            }
        }

        var sub: String {
            switch self {
            case .lore: return "Lore keeps every night with friends, and every stop along the way."
            case .log: return "Tap + to log last night before the details fade."
            case .friends: return "Follow friends and their nights show up in your feed."
            }
        }

        /// Names the next step; the last one names where you land.
        var action: String {
            switch self {
            case .lore: return "See how it works →"
            case .log: return "Bring your friends →"
            case .friends: return "Go to your feed"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: step.title, sub: step.sub, onBack: onBack)
                // Without a back button StepHeader's top row has no height. Hold the row on the
                // first step so the title doesn't jump between steps and Skip isn't on its line.
                .padding(.top, onBack == nil ? 34 : 0)
                .overlay(alignment: .topTrailing) {
                    // The last step's button already finishes, so Skip steps aside there.
                    if step != .friends { skipButton }
                }
            ProgressDots(done: step.rawValue + 1, total: Step.allCases.count)
                .padding(.bottom, 18)

            switch step {
            case .lore: lorePage
            case .log: logPage
            case .friends: friendsPage
            }

            Spacer(minLength: 16)
            PrimaryButton(title: step.action) { advance() }
                .accessibilityIdentifier("onboarding.next")
        }
        .padding(24)
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $showFindFriends) {
            NavigationStack {
                FindFriendsView()
                    .navigationTitle("Find friends")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFindFriends = false }
                                .foregroundColor(Theme.accent)
                        }
                    }
            }
        }
    }

    // MARK: Controls

    private var skipButton: some View {
        Button(action: finish) {
            Text("Skip")
                .font(Theme.caption.weight(.semibold))
                .foregroundColor(Theme.textSecondary)
                .frame(minWidth: 44, minHeight: 34, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("onboarding.skip")
    }

    private var onBack: (() -> Void)? {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return nil }
        return { step = previous }
    }

    private func advance() {
        if let next = Step(rawValue: step.rawValue + 1) { step = next } else { finish() }
    }

    private func finish() {
        Onboarding.markDone()
        isPresented = false
    }

    // MARK: Step 1: what Lore is

    private var lorePage: some View {
        VStack(alignment: .leading, spacing: 0) {
            NightCard(ev: Self.exampleNight, rank: 1, score: 9.1, db: Self.exampleDB, fresh: false)
            Text("Example night — log yours to start your rankings.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8).padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 16) {
                OnboardingRow(icon: "heart", title: "Every night gets ranked",
                              detail: "Against all your others, by your own call.")
                OnboardingRow(icon: "mappin", title: "So does every stop",
                              detail: "No star ratings. Your ranking is the only verdict.")
            }
        }
    }

    private static let exampleNight = Evening(id: "example", title: "Tacos and a long walk",
                                              person: "Maya", date: "May 3",
                                              stopIds: ["example-1", "example-2"])

    private static let exampleDB: AppDatabase = {
        var db = AppDatabase()
        db.items["example-1"] = Venue(id: "example-1", name: "La Taqueria",
                                      category: .dinner, eveningId: "example")
        db.items["example-2"] = Venue(id: "example-2", name: "El Techo",
                                      category: .drinks, eveningId: "example")
        db.highlights = ["example-2"]
        return db
    }()

    // MARK: Step 2: how to log a night

    private var logPage: some View {
        card {
            OnboardingRow(icon: "plus", title: "Start a new night",
                          detail: "Say who you were with. Naming it is optional.")
                .padding(.horizontal, 14).padding(.vertical, 12)
                .overlay(hairline, alignment: .bottom)
            OnboardingRow(icon: "mappin", title: "Add the stops",
                          detail: "Search each place, then star the one that made the night.")
                .padding(.horizontal, 14).padding(.vertical, 12)
                .overlay(hairline, alignment: .bottom)
            OnboardingRow(icon: "sparkles", title: "Rank it",
                          detail: "Give your gut take, then say which was better. Lore works out the score.")
                .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    // MARK: Step 3: friends

    private var friendsPage: some View {
        card {
            HStack(spacing: 10) {
                OnboardingRow(icon: "person.badge.plus", title: "Already on Lore",
                              detail: "Search by username or sync your contacts.")
                Button(action: { showFindFriends = true }) {
                    Text("Find friends")
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.onAccent)
                        .fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Theme.accent).clipShape(Capsule())
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .overlay(hairline, alignment: .bottom)
            OnboardingRow(icon: "envelope.fill", title: "Not on Lore yet",
                          detail: "Invite them from the top of your feed.")
                .padding(.horizontal, 14).padding(.vertical, 12)
        }
    }

    // MARK: Pieces

    private var hairline: some View {
        Rectangle().fill(Theme.border).frame(height: 1)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
    }
}

/// An icon tile with a title and one line under it.
private struct OnboardingRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(Theme.body.weight(.semibold))
                // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Theme.accent)
                .frame(width: 28, height: 28)
                .background(Theme.accentWash).cornerRadius(8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                Text(detail)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
