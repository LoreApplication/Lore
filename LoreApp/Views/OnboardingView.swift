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
    /// Runs before the screen closes when the person picks "Log last night →".
    /// The presenter opens the add flow (prefilled to yesterday) once this cover is gone.
    var onLogLastNight: () -> Void = {}
    /// Runs before the screen closes to go on to the past-nights step (`ImportNightsView`), which
    /// the presenter opens once this cover is gone: from "Add past nights", and after Find friends.
    var onAddPastNights: () -> Void = {}
    @State private var showFindFriends = false

    static let headline = "Your nights out, ranked"
    static let subhead = "Log where you went. Rank it against your other nights. See where friends go."
    static let primaryAction = "Log last night →"
    static let friendsAction = "Find friends first"
    static let pastNightsAction = "Add past nights"

    var body: some View {
        // Standard sizes: the buttons sit in a bar under the scrolling content. Accessibility sizes:
        // they come after the content inside the scroll view, so a pinned bar never covers the
        // example night (Ben's XL rule: a button never covers content).
        ScreenWithActions {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.headline)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceXL)
                Text(Self.subhead)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceXL)

                NightCard(ev: Self.exampleNight, rank: 1, score: 9.1, db: Self.exampleDB,
                          fresh: false, bucket: .loved, showScore: false)
                Text("Example night")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceXL)

                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    OnboardingRow(icon: "plus", title: "Log it the morning after",
                                  detail: "Who you were with and where you stopped.")
                    OnboardingRow(icon: "sparkle", title: "Rank it, don't rate it",
                                  detail: "Give your gut take, then pick between two nights.")
                    OnboardingRow(icon: "person.badge.plus", title: "Bring your friends",
                                  detail: "Their nights show up in your feed.")
                }
                .padding(.bottom, Theme.spaceLG)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                PrimaryButton(title: Self.primaryAction) {
                    Onboarding.markDone()
                    onLogLastNight()
                    isPresented = false
                }
                // Side by side, or one under the other when both don't fit on a row.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.spaceLG) { links }
                    VStack(spacing: Theme.spaceXS) { links }
                }
            }
            // ScreenWithActions puts 12pt above the bar; 4 more keeps the 16pt gap onboarding had.
            .padding(.top, Theme.spaceXS)
        }
        .padding(.horizontal, Theme.spaceXL)
        .padding(.vertical, Theme.spaceLG)
        .background(Theme.background.ignoresSafeArea())
        // Onboarding is already done by now; closing Find friends goes on to past nights, over the
        // feed, which RootView rebuilds so follows made here show up.
        .sheet(isPresented: $showFindFriends, onDismiss: {
            onAddPastNights()
            isPresented = false
        }) {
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

    @ViewBuilder private var links: some View {
        link(Self.pastNightsAction) {
            Onboarding.markDone()
            onAddPastNights()
            isPresented = false
        }
        link(Self.friendsAction) {
            Onboarding.markDone()
            showFindFriends = true
        }
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
    }

    private static let exampleNight = Evening(id: "example", title: "Tacos and a long walk",
                                              person: "Maya", date: "May 3",
                                              stopIds: ["example-1", "example-2"])

    private static let exampleDB: AppDatabase = {
        var db = AppDatabase()
        // Real NYC spots: Lore launches in New York.
        db.items["example-1"] = Venue(id: "example-1", name: "Los Tacos No. 1",
                                      category: .dinner, eveningId: "example", area: "Chelsea")
        db.items["example-2"] = Venue(id: "example-2", name: "Westlight",
                                      category: .drinks, eveningId: "example", area: "Williamsburg")
        db.highlights = ["example-2"]
        return db
    }()
}

/// An icon tile with a title and one line under it.
private struct OnboardingRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            Image(systemName: icon)
                .font(Theme.caption.weight(.semibold))
                // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(Theme.accent)
                .frame(width: 28, height: 28)
                .background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
