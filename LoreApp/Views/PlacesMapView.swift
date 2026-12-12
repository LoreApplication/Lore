import SwiftUI
import MapKit
import LoreCore

// MARK: - Pins

enum PlaceScope: String, CaseIterable, Identifiable {
    case mine = "Mine", friends = "Friends"
    var id: String { rawValue }
}

/// One place on the map: every visit that shares a normalized name and a coordinate
/// rounded to four decimal places (about 11 m).
struct PlacePin: Identifiable {
    let id: String
    let name: String
    let category: Category
    let coordinate: CLLocationCoordinate2D
    /// Distinct nights that stopped here.
    let visits: Int
    /// Best night score among those visits. Nil when none of the nights has a score.
    let bestScore: Double?
    /// The night that score belongs to. The callout opens it.
    let bestNight: SBNight
}

// The grouping key, `placeKey(name:latitude:longitude:)`, lives in LoreCore (PlaceKey.swift).

/// Builds the pins from server nights. Stops without both coordinates are skipped, which
/// is every stop saved before the stop_coordinates migration.
func placePins(from nights: [SBNight]) -> [PlacePin] {
    struct Tally {
        let name: String
        let category: Category
        let coordinate: CLLocationCoordinate2D
        var nightIds: Set<String>
        var best: SBNight
    }
    var tallies: [String: Tally] = [:]
    var order: [String] = []
    for night in nights {
        for stop in night.stops ?? [] {
            guard let lat = stop.latitude, let lng = stop.longitude else { continue }
            let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            guard CLLocationCoordinate2DIsValid(coordinate) else { continue }
            let key = placeKey(name: stop.name, latitude: lat, longitude: lng)
            if var tally = tallies[key] {
                tally.nightIds.insert(night.id)
                // A scored night beats an unscored one. On a tie the earlier night in the
                // list stays, and the list is newest first.
                if let score = night.score, score > (tally.best.score ?? -Double.infinity) {
                    tally.best = night
                }
                tallies[key] = tally
            } else {
                tallies[key] = Tally(name: stop.name,
                                     category: Category(rawValue: stop.category) ?? .other,
                                     coordinate: coordinate, nightIds: [night.id], best: night)
                order.append(key)
            }
        }
    }
    return order.compactMap { key in
        guard let tally = tallies[key] else { return nil }
        return PlacePin(id: key, name: tally.name, category: tally.category,
                        coordinate: tally.coordinate, visits: tally.nightIds.count,
                        bestScore: tally.best.score, bestNight: tally.best)
    }
}

/// Pin colors for the three score bands. Plain system colors on purpose: the theme branch
/// restyles these, and nothing here adds to Theme.swift.
func pinColor(for bucket: Bucket) -> Color {
    switch bucket {
    case .loved: return .red
    case .fine: return .orange
    case .meh: return .gray
    }
}

/// `bandForScore` is the rule: Loved at 7 and above, Fine from 4 up to 7, Meh below 4.
/// It puts a missing score in Fine, so an unscored place is never colored Loved.
func pinColor(forScore score: Double?) -> Color {
    pinColor(for: bandForScore(score).key)
}

// MARK: - Map

struct PlacesMapView: View {
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool
    /// Profile's Map tab: the map in a rounded frame on the page, without its own navigation
    /// bar or Done.
    var embedded: Bool = false

    private enum Status { case loading, loaded, coordinatesMissing, failed }

    private enum OpenedNight: Identifiable {
        case local(String)
        case server(SBNight)
        var id: String {
            switch self {
            case .local(let id): return "local-\(id)"
            case .server(let night): return "server-\(night.id)"
            }
        }
    }

    @State private var scope: PlaceScope = .mine
    @State private var status: Status = .loading
    @State private var pins: [PlacePin] = []
    @State private var position: MapCameraPosition = .automatic
    @State private var selectedPinId: String? = nil
    @State private var opened: OpenedNight? = nil
    /// Bumped by "Try again" so the load task restarts.
    @State private var attempt = 0
    /// Blocking someone from a night's sheet closes it and reloads the pins without them.
    @ObservedObject private var blocks = BlockList.shared

    private var selectedPin: PlacePin? { pins.first { $0.id == selectedPinId } }

    var body: some View {
        Group {
            if embedded {
                map
                    .frame(height: 520)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG))
                    .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
            } else {
                NavigationStack {
                    map
                        .navigationTitle("Places")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarTrailing) {
                                Button("Done") { isPresented = false }
                                    .foregroundColor(Theme.accent)
                            }
                        }
                }
            }
        }
        .task(id: "\(scope.rawValue)#\(attempt)") { await load() }
        .onChange(of: blocks.ids) { _, _ in
            guard scope == .friends else { return }
            opened = nil
            attempt += 1
        }
        .sheet(item: $opened) { item in
            switch item {
            case .local(let id):
                EditNightView(eveningId: id, model: model,
                              isPresented: Binding(
                                get: { opened != nil },
                                set: { if !$0 { opened = nil } }))
            case .server(let night):
                ServerNightSheet(night: night)
            }
        }
    }

    private var map: some View {
        Map(position: $position, selection: $selectedPinId) {
            ForEach(pins) { pin in
                Marker(pin.name, systemImage: pin.category.icon, coordinate: pin.coordinate)
                    .tint(pinColor(forScore: pin.bestScore))
                    .tag(pin.id)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let pin = selectedPin {
                PlaceCallout(pin: pin, showsOwner: scope == .friends) { open(pin.bestNight) }
            }
        }
    }

    // MARK: Filter + status

    private var header: some View {
        VStack(spacing: 8) {
            Picker("Whose places", selection: $scope) {
                ForEach(PlaceScope.allCases) { s in
                    Text(s.rawValue).tag(s)
                }
            }
            .pickerStyle(.segmented)
            statusLine
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var statusLine: some View {
        switch status {
        case .loading:
            ProgressView()
        case .coordinatesMissing:
            note("Coordinates are not on the server yet, so there is nothing to pin.")
        case .failed:
            HStack(spacing: 8) {
                note("Couldn't load places.")
                Button("Try again") { attempt += 1 }
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Theme.accent)
            }
        case .loaded:
            if pins.isEmpty {
                note(scope == .mine
                     ? "No places to show yet. Stops saved before locations were recorded have no coordinates, so they do not appear here."
                     : "No places from people you follow yet. Stops saved before locations were recorded have no coordinates, so they do not appear here.")
            } else {
                legend
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundColor(Theme.text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([Bucket.loved, .fine, .meh], id: \.self) { bucket in
                HStack(spacing: 5) {
                    Circle().fill(pinColor(for: bucket)).frame(width: 8, height: 8)
                    Text(band(for: bucket).label)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.textSecondary)
                }
            }
        }
    }

    // MARK: Loading

    @MainActor
    private func load() async {
        status = .loading
        pins = []
        selectedPinId = nil
        do {
            let nights = try await SupabaseAPI.shared.fetchMapNights(friends: scope == .friends)
            guard !Task.isCancelled else { return }
            pins = placePins(from: nights)
            status = .loaded
            position = .automatic
        } catch let error as SupabaseAPI.Err where error.isMissingColumn {
            // stop_coordinates migration not applied: an empty map and a line, not an error screen.
            guard !Task.isCancelled else { return }
            status = .coordinatesMissing
        } catch {
            guard !Task.isCancelled else { return }
            status = .failed
        }
    }

    // MARK: Opening a night

    /// RootView has no night-detail route, so the night opens as a sheet over the map:
    /// the editor when the night is the signed-in user's and in the local model, a
    /// read-only summary otherwise. The owner check is needed because a local night's id
    /// (`IDGen`) can equal the id of someone else's night on the server, and a friend's
    /// night must never open in the editor.
    private func open(_ night: SBNight) {
        let mine = night.userId == SupabaseAPI.shared.userId
        opened = mine && model.db.evenings[night.id] != nil ? .local(night.id) : .server(night)
    }
}

// MARK: - Callout

/// The pin callout. SwiftUI's iOS 17 `Marker` has no callout view of its own, so the
/// selected pin's details sit in a card at the bottom of the map.
private struct PlaceCallout: View {
    let pin: PlacePin
    let showsOwner: Bool
    let onOpen: () -> Void

    private var nightLine: String {
        let night = pin.bestNight
        let owner = showsOwner ? (night.users.map { "@\($0.username) · " } ?? "") : ""
        return "\(owner)\(night.title) · \(formatDateLabel(night.date))"
    }

    var body: some View {
        let color = pinColor(forScore: pin.bestScore)
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: pin.category.icon)
                    .font(.system(size: 15))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(color)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(pin.name)
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundColor(Theme.text)
                        .lineLimit(1)
                    Text(pin.visits == 1 ? "1 visit" : "\(pin.visits) visits")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Theme.text)
                    Text(nightLine)
                        .font(.system(size: 11.5))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text(scoreText(pin.bestScore))
                        .font(.system(size: 20, weight: .semibold, design: .serif))
                        .foregroundColor(color)
                    Text(pin.bestScore == nil ? "no score" : "best")
                        .font(.system(size: 10.5))
                        .foregroundColor(Theme.textSecondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.textSecondary)
            }
            .padding(14)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.bottom, 12)
        .accessibilityHint("Opens the night")
    }
}

// MARK: - Night from the server row

/// Read-only summary for a night that is not in the local model (a friend's, or one of
/// yours logged in another session). Everything shown comes from the fetched row.
private struct ServerNightSheet: View {
    let night: SBNight
    @Environment(\.dismiss) private var dismiss

    private var stops: [SBStopRow] {
        (night.stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
    }

    private var byline: String {
        let owner = night.users.map { "@\($0.username) · " } ?? ""
        return owner + revealSubtitle(dateLabel: formatDateLabel(night.date), person: night.person)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(night.title)
                                .font(.system(size: 22, weight: .semibold, design: .serif))
                                .foregroundColor(Theme.text)
                            Text(byline)
                                .font(.system(size: 12.5))
                                .foregroundColor(Theme.textSecondary)
                        }
                        Spacer(minLength: 0)
                        ScorePill(score: night.score, band: bandForScore(night.score))
                        // Report or block. Shows nothing when the night is your own.
                        ModerationMenu(target: .night(id: night.id, ownerId: night.userId,
                                                      ownerName: night.users?.username ?? ""),
                                       circled: false)
                    }

                    Text("THE STOPS")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(Theme.textSecondary)
                        .padding(.top, 20).padding(.bottom, 4)

                    if stops.isEmpty {
                        Text("No stops on this night.")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.textSecondary)
                            .padding(.vertical, 10)
                    }
                    ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                        let category = Category(rawValue: stop.category) ?? .other
                        HStack(spacing: 10) {
                            Image(systemName: category.icon)
                                .foregroundColor(stop.highlight ? Theme.fine : Theme.accent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 4) {
                                    Text(stop.name)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundColor(Theme.text)
                                    if let subtype = stop.subtype {
                                        Text("· \(subtype)")
                                            .font(.system(size: 12.5))
                                            .foregroundColor(Theme.textSecondary)
                                    }
                                    if stop.highlight {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 10))
                                            .foregroundColor(Theme.fine)
                                    }
                                }
                                PlaceMeta(area: stop.area, price: nil, compact: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10)
                        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                    }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundColor(Theme.accent)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
