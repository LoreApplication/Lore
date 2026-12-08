import SwiftUI
import UIKit

enum ProfileDestination: Hashable { case nights, spots }

enum AppTab: String { case feed, profile }

final class AppModel: ObservableObject {
    @Published var db: AppDatabase = seedDatabase()
    @Published var justAdded: String? = nil

    var venueScores: [String: Double] {
        var out: [String: Double] = [:]
        for (_, ids) in db.catRanks {
            let ordered = ids.compactMap { id -> (id: String, bucket: Bucket)? in
                guard let v = db.items[id], let b = v.bucket else { return nil }
                return (id, b)
            }
            out.merge(computeScores(ordered)) { _, new in new }
        }
        return out
    }

    var eveningScores: [String: Double] {
        let ordered = db.eveningRank.compactMap { id -> (id: String, bucket: Bucket)? in
            guard let b = db.eveningBucket[id] else { return nil }
            return (id, b)
        }
        return computeScores(ordered)
    }

    var aggregate: [String: Double] {
        let vs = venueScores
        var out: [String: Double] = [:]
        for ev in db.evenings.values {
            var wsum = 0.0, w = 0.0
            for sid in ev.stopIds {
                let wt: Double = db.highlights.contains(sid) ? 2 : 1
                wsum += (vs[sid] ?? 0) * wt
                w += wt
            }
            out[ev.id] = w > 0 ? ((wsum / w) * 10).rounded() / 10 : 0
        }
        return out
    }

    func commit(_ next: AppDatabase, addedId: String, pendingPhotos: [UIImage] = []) {
        db = next
        justAdded = addedId
        if let ev = next.evenings[addedId] {
            let score = eveningScores[addedId]
            let stops: [(name: String, category: Category, subtype: String?, area: String?, highlight: Bool)] =
                ev.stopIds.compactMap { sid in
                    guard let v = next.items[sid] else { return nil }
                    return (v.name, v.category, v.subtype, v.area, next.highlights.contains(sid))
                }
            let photoData = pendingPhotos.compactMap { $0.jpegData(compressionQuality: 0.8) }
            Task {
                try? await SupabaseAPI.shared.syncNight(
                    id: addedId, title: ev.title, person: ev.person,
                    date: ev.date, score: score, stops: stops
                )
                if !photoData.isEmpty {
                    await SupabaseAPI.shared.uploadNightPhotos(photoData, nightId: addedId)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.justAdded == addedId { self?.justAdded = nil }
        }
    }

    func updateNight(eveningId: String, title: String, person: String, date: String, stops: [StopDraft]) {
        var next = db
        next.evenings[eveningId]?.title = title
        next.evenings[eveningId]?.person = person
        next.evenings[eveningId]?.date = date

        let oldIds = Set(next.evenings[eveningId]?.stopIds ?? [])
        let newIds = Set(stops.map { $0.tmpId })

        for sid in oldIds.subtracting(newIds) {
            if let v = next.items[sid] {
                next.catRanks[v.category]?.removeAll { $0 == sid }
            }
            next.items.removeValue(forKey: sid)
            next.highlights.remove(sid)
        }

        for s in stops {
            if s.highlight { next.highlights.insert(s.tmpId) }
            else { next.highlights.remove(s.tmpId) }
        }

        for s in stops where next.items[s.tmpId] == nil {
            next.items[s.tmpId] = Venue(id: s.tmpId, name: s.name, category: s.category,
                                        eveningId: eveningId, bucket: nil,
                                        subtype: s.subtype, area: s.area, price: s.price)
            next.catRanks[s.category, default: []].append(s.tmpId)
        }

        next.evenings[eveningId]?.stopIds = stops.map { $0.tmpId }

        db = next

        Task {
            try? await SupabaseAPI.shared.updateNight(id: eveningId, title: title,
                                                      person: person, date: date)
        }
    }
}

struct RootView: View {
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: AppTab = .feed
    @State private var showAddFlow = false
    @State private var showDebrief = false
    @State private var debriefEditId: String? = nil
    @State private var didLogNight = false
    @State private var profilePath: [ProfileDestination] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Theme.frameBg.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: tab)
                NavigationStack(path: $profilePath) {
                    ScrollView {
                        Group {
                            switch tab {
                            case .feed: FeedView()
                            case .profile: ProfileView(model: model, auth: auth)
                            }
                        }
                    }
                    .navigationDestination(for: ProfileDestination.self) { dest in
                        switch dest {
                        case .nights: NightsView(model: model).navigationTitle("Nights")
                        case .spots: SpotsView(model: model).navigationTitle("Spots")
                        }
                    }
                }
                TabBarView(tab: $tab, onAdd: { showAddFlow = true })
            }
        }
        .sheet(isPresented: $showAddFlow, onDismiss: {
            if didLogNight {
                didLogNight = false
                tab = .profile
                profilePath = [.nights]
            }
        }) {
            AddFlowView(model: model, auth: auth, isPresented: $showAddFlow, didLogNight: $didLogNight)
        }
        .fullScreenCover(isPresented: $showDebrief, onDismiss: markMorningDebriefShown) {
            MorningDebriefView(
                model: model, auth: auth,
                isPresented: $showDebrief,
                detectedPlace: LocationManager.shared.pendingVisit?.placeName,
                onEditNight: { id in debriefEditId = id },
                onStartNight: {
                    let cal = Calendar.current
                    if let yesterday = cal.date(byAdding: .day, value: -1, to: Date()) {
                        auth.prefillNightDate = isoString(yesterday)
                    }
                    showAddFlow = true
                }
            )
        }
        .sheet(item: Binding(
            get: { debriefEditId.map { IdentifiableStr(value: $0) } },
            set: { debriefEditId = $0?.value }
        )) { item in
            EditNightView(eveningId: item.value, model: model,
                          isPresented: Binding(
                            get: { debriefEditId != nil },
                            set: { if !$0 { debriefEditId = nil } }))
        }
        .onAppear { presentMorningDebriefIfNeeded() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { presentMorningDebriefIfNeeded() }
        }
    }

    /// Per-user key. A shared key would hide the debrief for everyone else on this phone.
    private var morningDebriefKey: String? {
        guard let uid = SupabaseAPI.shared.userId, !uid.isEmpty else { return nil }
        return "lastDebriefDate.\(uid)"
    }

    /// Calendar day in the device timezone, so "today" matches the user's local midnight.
    private func localDayStamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar.current
        f.timeZone = .current
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private var morningDebriefShownToday: Bool {
        guard let key = morningDebriefKey else { return false }
        return UserDefaults.standard.string(forKey: key) == localDayStamp()
    }

    private func presentMorningDebriefIfNeeded() {
        guard !showDebrief, !morningDebriefShownToday else { return }
        showDebrief = true
    }

    /// Log last night, Nothing to log, and the close button all dismiss the cover.
    private func markMorningDebriefShown() {
        guard let key = morningDebriefKey else { return }
        UserDefaults.standard.set(localDayStamp(), forKey: key)
    }
}

struct HeaderView: View {
    let tab: AppTab
    var subtitle: String {
        switch tab {
        case .feed: return "What your friends are up to"
        case .profile: return "Your taste, by the numbers"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Lore")
                .font(.system(size: 22, weight: .semibold, design: .serif))
                .foregroundColor(Theme.ink)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundColor(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 12)
        .background(Theme.cream)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }
}

struct TabBarView: View {
    @Binding var tab: AppTab
    var onAdd: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            tabButton(.feed, "newspaper", "Feed")
            Button(action: onAdd) {
                Image(systemName: "plus")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 52, height: 52)
                    .background(Theme.rose)
                    .clipShape(Circle())
                    .shadow(color: Theme.rose.opacity(0.36), radius: 10, y: 6)
            }
            .padding(6)
            .background(Theme.cream)
            .clipShape(Circle())
            .offset(y: -22)
            .zIndex(1)
            tabButton(.profile, "person", "Profile")
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 14)
        // The hairline used to be an overlay, which paints after the raised plus and cuts through it.
        .background {
            ZStack(alignment: .top) {
                Theme.cream
                Rectangle().fill(Theme.line).frame(height: 1)
            }
        }
    }

    private func tabButton(_ t: AppTab, _ icon: String, _ label: String) -> some View {
        Button(action: { tab = t }) {
            VStack(spacing: 3) {
                Image(systemName: tab == t ? icon + ".fill" : icon)
                    .font(.system(size: 17))
                Text(label).font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundColor(tab == t ? Theme.rose : Theme.muted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }
}

struct IdentifiableStr: Identifiable {
    let value: String
    var id: String { value }
}
