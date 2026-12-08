import SwiftUI

struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @StateObject private var profile = ProfileModel()
    @State private var showEdit = false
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
                        .font(.system(size: 22, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                    Text("@\(auth.currentUsername)")
                        .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    Text("\(st.nights) nights · \(st.spots) spots ranked")
                        .font(.system(size: 12)).foregroundColor(Theme.muted)
                }
                Spacer()
                Button(action: { showEdit = true }) {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Theme.rose)
                        .frame(width: 36, height: 36)
                        .background(Theme.blush).clipShape(Circle())
                }
            }
            .padding(.bottom, profile.bio.isEmpty && profile.tasteTags.isEmpty ? 20 : 12)

            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(.system(size: 13.5)).foregroundColor(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, profile.tasteTags.isEmpty ? 20 : 10)
            }

            if !profile.tasteTags.isEmpty {
                WrapHStack(spacing: 6) {
                    ForEach(profile.tasteTags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 11.5, weight: .medium)).foregroundColor(Theme.wine)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Theme.blush).clipShape(Capsule())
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
                StatCard(icon: "chart.line.uptrend.xyaxis", label: "Avg night", value: String(format: "%.1f", st.avg), accent: true)
                StatCard(icon: "trophy", label: "Top night",
                         value: st.best.flatMap { model.eveningScores[$0.id] }.map { String(format: "%.1f", $0) } ?? "—",
                         sub: st.best?.title)
            }
            .padding(.top, 10).padding(.bottom, 20)

            Button(action: { showWantToDo = true }) {
                HStack(spacing: 9) {
                    Image(systemName: "bookmark").foregroundColor(Theme.rose)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Want to do").font(.system(size: 13.5, weight: .semibold)).foregroundColor(Theme.ink)
                        Text("Places and nights you've saved to try")
                            .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.muted)
                }
                .padding(12)
                .background(Theme.cream)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)

            if let tp = st.topPerson {
                HStack(spacing: 9) {
                    Image(systemName: "flame").foregroundColor(Theme.rose)
                    Text("Most nights out with ").font(.system(size: 13.5)).foregroundColor(Theme.ink) +
                    Text(tp.0).font(.system(size: 13.5, weight: .bold)).foregroundColor(Theme.ink)
                    Spacer()
                    Text("\(tp.1)×").font(.system(size: 12.5)).foregroundColor(Theme.muted)
                }
                .padding(12)
                .background(Theme.cream)
                .cornerRadius(12)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
            }

            Text("WHERE YOU GO")
                .font(.system(size: 11.5, weight: .bold)).foregroundColor(Theme.muted)
                .padding(.top, 22).padding(.bottom, 12)

            ForEach(Category.allCases) { cat in
                let n = st.catCounts[cat] ?? 0
                if n > 0 {
                    HStack(spacing: 10) {
                        Image(systemName: cat.icon).font(.system(size: 15)).foregroundColor(Theme.rose)
                        Text(cat.label).font(.system(size: 13)).foregroundColor(Theme.ink).frame(width: 64, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.line)
                                Capsule().fill(Theme.rose)
                                    .frame(width: geo.size.width * CGFloat(n) / CGFloat(st.maxCat))
                            }
                        }
                        .frame(height: 8)
                        Text("\(n)").font(.system(size: 12)).foregroundColor(Theme.muted).frame(width: 18, alignment: .trailing)
                    }
                    .padding(.bottom, 10)
                }
            }

            Button(action: { auth.logOut() }) {
                Text("Log out")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Theme.rose)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 24)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 90)
        .task { await profile.load() }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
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
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 16)).foregroundColor(Theme.rose)
            Text(value).font(.system(size: 30, weight: .semibold, design: .serif)).foregroundColor(Theme.ink)
                .padding(.top, 4)
            Text(sub ?? label).font(.system(size: 11.5)).foregroundColor(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(accent ? Theme.blush : Theme.cream)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent ? Theme.blush : Theme.line, lineWidth: 1))
    }
}
