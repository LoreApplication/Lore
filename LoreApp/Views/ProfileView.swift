import SwiftUI

struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @StateObject private var profile = ProfileModel()
    @State private var showEdit = false
    @State private var showBlocked = false
    @State private var showMap = false
    @State private var showWantToDo = false

    struct Stats {
        var nights = 0, spots = 0
        var avg: Double = 0
        var best: Evening?
        var catCounts: [Category: Int] = [:]
        var maxCat = 1
        var topPerson: (String, Int)?
    }

    var stats: Stats {
        var s = Stats()
        let evs = Array(model.db.evenings.values)
        let scores = model.eveningScores
        let nightVals = evs.compactMap { scores[$0.id] }
        s.avg = nightVals.isEmpty ? 0 : nightVals.reduce(0, +) / Double(nightVals.count)
        s.best = evs.max(by: { (scores[$0.id] ?? 0) < (scores[$1.id] ?? 0) })
        var people: [String: Int] = [:]
        for e in evs { people[e.person, default: 0] += 1 }
        s.topPerson = people.sorted { $0.value > $1.value }.first.map { ($0.key, $0.value) }
        var catCounts: [Category: Int] = [:]
        for v in model.db.items.values { catCounts[v.category, default: 0] += 1 }
        s.catCounts = catCounts
        s.maxCat = max(1, catCounts.values.max() ?? 1)
        s.nights = evs.count
        s.spots = model.db.items.count
        return s
    }

    var body: some View {
        let st = stats
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                AvatarView(url: profile.avatarUrl,
                           initial: String(auth.currentUsername.prefix(1)).uppercased(),
                           size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName.isEmpty ? auth.currentUsername : profile.displayName)
                        .font(Theme.title).foregroundColor(Theme.text)
                    Text("@\(auth.currentUsername)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    Text("\(st.nights) nights · \(st.spots) spots ranked")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer()
                Button(action: { showEdit = true }) {
                    Image(systemName: "pencil")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.accent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accentWash).clipShape(Circle())
                }
            }
            .padding(.bottom, profile.bio.isEmpty && profile.tasteTags.isEmpty ? 20 : 12)

            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, profile.tasteTags.isEmpty ? 20 : 10)
            }

            if !profile.tasteTags.isEmpty {
                WrapHStack(spacing: 6) {
                    ForEach(profile.tasteTags, id: \.self) { tag in
                        Text(tag)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.accentWash).clipShape(Capsule())
                    }
                }
                .padding(.bottom, 20)
            }

            HStack(spacing: 10) {
                NavigationLink(value: ProfileDestination.nights) {
                    StatCard(icon: "heart", label: "Nights logged", value: "\(st.nights)")
                }
                .buttonStyle(.plain)
                NavigationLink(value: ProfileDestination.spots) {
                    StatCard(icon: "mappin", label: "Spots ranked", value: "\(st.spots)")
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                if model.nightScoresVisible {
                    StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night", value: String(format: "%.1f", st.avg), accent: true)
                    StatCard(icon: "trophy", label: "Top night",
                             value: st.best.flatMap { model.eveningScores[$0.id] }.map { String(format: "%.1f", $0) } ?? "—",
                             sub: st.best?.title)
                } else {
                    // Night scores are still locked: no numbers, just your #1 night.
                    let top = model.db.eveningRank.first { model.db.eveningBucket[$0] != nil }
                        .flatMap { model.db.evenings[$0] }
                    StatCard(icon: "lock", label: "Avg night", value: "—", accent: true)
                    StatCard(icon: "trophy", label: "Top night", value: top != nil ? "#1" : "—",
                             sub: top?.title)
                }
            }
            .padding(.top, 10).padding(.bottom, 20)

            Button(action: { showWantToDo = true }) {
                HStack(spacing: 9) {
                    Image(systemName: "bookmark").foregroundColor(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Want to do").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        Text("Places and nights you've saved to try")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(12)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)

            if let tp = st.topPerson {
                HStack(spacing: 9) {
                    Image(systemName: "flame").foregroundColor(Theme.accent)
                    Text("Most nights out with ").font(Theme.body).foregroundColor(Theme.text) +
                    Text(tp.0).font(Theme.body).bold().foregroundColor(Theme.text)
                    Spacer()
                    Text("\(tp.1)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                .padding(Theme.spaceMD)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }

            Text("WHERE YOU GO")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                .padding(.top, 22).padding(.bottom, Theme.spaceMD)

            // The map is a sheet from here; tabs and ProfileDestination routes belong to RootView.
            Button(action: { showMap = true }) {
                HStack(spacing: 9) {
                    Image(systemName: "map").foregroundColor(Theme.accent)
                    Text("Map of places")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(12)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 14)

            ForEach(Category.allCases) { cat in
                let n = st.catCounts[cat] ?? 0
                if n > 0 {
                    HStack(spacing: 10) {
                        Image(systemName: cat.icon).font(Theme.body).foregroundColor(Theme.accent)
                        Text(cat.label).font(Theme.caption).foregroundColor(Theme.text).frame(width: 64, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.border)
                                Capsule().fill(Theme.accent)
                                    .frame(width: geo.size.width * CGFloat(n) / CGFloat(st.maxCat))
                            }
                        }
                        .frame(height: 8)
                        Text("\(n)").font(Theme.caption).foregroundColor(Theme.textSecondary).frame(width: 18, alignment: .trailing)
                    }
                    .padding(.bottom, 10)
                }
            }

            // Account settings live here until there is a settings screen of its own.
            Text("SETTINGS")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                .padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceMD)

            Button(action: { showBlocked = true }) {
                HStack(spacing: 9) {
                    Image(systemName: "hand.raised").foregroundColor(Theme.accent)
                    Text("Blocked users")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(Theme.spaceMD)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button(action: { auth.logOut() }) {
                Text("Log out")
                    .font(Theme.body).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.spaceXL)
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, 14).padding(.bottom, 90)
        .task { await profile.load() }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showBlocked) {
            BlockedUsersView(isPresented: $showBlocked)
        }
        .sheet(isPresented: $showMap) {
            PlacesMapView(model: model, isPresented: $showMap)
        }
        .sheet(isPresented: $showWantToDo) {
            WantToDoView(isPresented: $showWantToDo)
        }
    }
}

struct StatCard: View {
    let icon: String
    let label: String
    let value: String
    var sub: String? = nil
    var accent: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Image(systemName: icon).font(Theme.body).foregroundColor(Theme.accent)
            Text(value).font(Theme.display).foregroundColor(Theme.text)
                .padding(.top, Theme.spaceXS)
            Text(sub ?? label).font(Theme.caption).foregroundColor(Theme.textSecondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(accent ? Theme.accentWash : Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent ? Theme.accentWash : Theme.border, lineWidth: 1))
    }
}
