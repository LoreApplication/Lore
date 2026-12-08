import SwiftUI

struct AddFlowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    @Binding var didLogNight: Bool
    @State private var flow = FlowState()

    var body: some View {
        VStack {
            switch flow.phase {
            case "details":
                DetailsStepView(flow: $flow, auth: auth, onClose: { isPresented = false })
            case "stops":
                StopsStepView(flow: $flow)
            case "rank":
                RankStepView(flow: $flow, model: model)
            case "reveal":
                if let result = flow.result {
                    RevealStepView(result: result, onDone: {
                        didLogNight = true
                        isPresented = false
                    })
                }
            default:
                EmptyView()
            }
        }
        .padding(18)
        .background(Theme.paper)
        .interactiveDismissDisabled()
    }
}

// MARK: - Step 1: Details

struct DetailsStepView: View {
    @Binding var flow: FlowState
    @ObservedObject var auth: AuthModel
    var onClose: () -> Void
    var ready: Bool { !flow.person.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "New night out", sub: "Tag who you were with — naming it is optional.", onClose: onClose)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: "What was the night? (optional)")
                AppTextField(placeholder: "e.g. Tacos and a long walk", text: $flow.title)
            }.padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: "Who with?")
                AppTextField(placeholder: "A name or nickname", text: $flow.person)
            }.padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(label: "When?")
                DatePicker("", selection: Binding(
                    get: { isoDate(flow.date) ?? Date() },
                    set: { flow.date = isoString($0) }
                ), displayedComponents: .date)
                .labelsHidden()
            }
            Spacer()
            PrimaryButton(title: "Add the stops →", disabled: !ready) {
                if flow.title.trimmingCharacters(in: .whitespaces).isEmpty {
                    flow.title = autoTitle(date: flow.date, username: auth.currentUsername)
                }
                flow.phase = "stops"
            }
        }
        .onAppear {
            if let prefill = auth.prefillNightDate {
                flow.date = prefill
                auth.prefillNightDate = nil
            }
        }
    }
}

/// e.g. "Noah's Friday night"
func autoTitle(date: String, username: String) -> String {
    let weekday = isoDate(date).map { d -> String in
        let f = DateFormatter(); f.dateFormat = "EEEE"; return f.string(from: d)
    } ?? "night"
    let name = username.trimmingCharacters(in: .whitespaces)
    let possessive = name.isEmpty ? "Your" : (name.hasSuffix("s") ? "\(name)'" : "\(name)'s")
    return "\(possessive) \(weekday) night"
}

/// Staggers new stops across a typical evening: 7pm, 8:30, 10, 11:30, 1am…
func defaultStopTime(_ existingCount: Int) -> Int {
    let base = 19 * 60            // 7:00 PM
    let step = 90                 // 90 min apart
    let total = base + existingCount * step
    return total >= 24 * 60 ? total - 24 * 60 : total
}

func isoDate(_ s: String) -> Date? {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.date(from: s)
}
func isoString(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
}

// MARK: - Step 2: Stops

struct StopsStepView: View {
    @Binding var flow: FlowState
    @State private var name = ""
    @State private var cat: Category = .dinner
    @State private var subtype: String? = nil
    @StateObject private var searcher = VenueSearcher()
    /// A failed bookmark save from a suggestion row. Shown here because the row
    /// is gone once the suggestions clear (picking one, tapping +).
    @State private var bookmarkError: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StepHeader(title: "The itinerary", sub: "Each stop is a place. Star the one that made the night.",
                           onBack: { flow.phase = "details" })

                WrapHStack(spacing: 6) {
                    ForEach(Category.allCases) { cm in
                        let on = cat == cm
                        Button(action: { cat = cm; if cm != .activity { subtype = nil } }) {
                            HStack(spacing: 5) {
                                Image(systemName: cm.icon).font(.system(size: 12))
                                Text(cm.label).font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundColor(on ? .white : Theme.muted)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(on ? Theme.rose : Color.white)
                            .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, lineWidth: 1))
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(.bottom, 10)

                if cat == .activity {
                    WrapHStack(spacing: 6) {
                        ForEach(ACTIVITY_TYPES, id: \.self) { t in
                            let on = subtype == t
                            Button(action: { subtype = on ? nil : t }) {
                                Text(t).font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(on ? Theme.rose : Theme.muted)
                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                    .background(on ? Theme.blush : Color.white)
                                    .overlay(Capsule().stroke(on ? Theme.rose : Theme.line, style: StrokeStyle(lineWidth: 1, dash: on ? [] : [3])))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }

                HStack(spacing: 8) {
                    ZStack(alignment: .trailing) {
                        TextField("Search a place…", text: $name)
                            .font(.system(size: 15))
                            .padding(12).padding(.trailing, searcher.isSearching ? 24 : 0)
                            .background(Color.white).cornerRadius(12)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                            .onChange(of: name) { _, newVal in searcher.update(query: newVal) }
                        if searcher.isSearching {
                            ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                        }
                    }
                    Button(action: addStop) {
                        Image(systemName: "plus").foregroundColor(.white)
                            .frame(width: 46, height: 46).background(Theme.ink).cornerRadius(12)
                    }
                }
                .padding(.bottom, 8)

                if !searcher.results.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                            HStack(spacing: 0) {
                                Button(action: { pickSuggestion(r) }) {
                                    HStack(spacing: 10) {
                                        Image(systemName: r.category.icon).foregroundColor(Theme.rose)
                                            .frame(width: 28, height: 28).background(Theme.blush).cornerRadius(8)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(r.name).font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.ink).lineLimit(1)
                                                if let tag = r.tag { Text(tag).font(.system(size: 11, weight: .semibold)).foregroundColor(Theme.rose) }
                                            }
                                            PlaceMeta(area: r.area, price: r.price)
                                        }
                                        Spacer()
                                        Image(systemName: "plus").foregroundColor(Theme.muted)
                                    }
                                    .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 10)
                                }
                                // Save for later: adds the venue to the want-to-do list,
                                // not to tonight's stops. Resolves it first for coordinates.
                                SaveToListButton(key: r.name, onFailure: { bookmarkError = $0 }) {
                                    let full = await searcher.resolve(r)
                                    return .place(full, name: r.name)
                                }
                                .padding(.trailing, 8)
                            }
                            .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
                        }
                    }
                    .background(Color.white).cornerRadius(12)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
                    .padding(.bottom, 8)
                } else if searcher.hasError {
                    Text("Couldn't reach search. Type the name and hit +.")
                        .font(.system(size: 12.5)).foregroundColor(Theme.muted)
                        .padding(.bottom, 8)
                }

                Text("Search returns real venues with their area, price, and type — auto-tagged. No star ratings: your ranking is the only verdict. Or type a name and we'll tag it.")
                    .font(.system(size: 11)).foregroundColor(Theme.muted)
                    .padding(.bottom, 14)

                if flow.stops.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "mappin").font(.system(size: 26)).foregroundColor(Theme.line)
                        Text("No stops yet. Add where the night took you.")
                    }
                    .font(.system(size: 13.5)).foregroundColor(Theme.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                if !flow.stops.isEmpty {
                    Text("Set each stop's time with − / +, or drag the time to scrub. They reorder onto the timeline.")
                        .font(.system(size: 11)).foregroundColor(Theme.muted)
                        .padding(.bottom, 8)
                    TimelineSection(stops: $flow.stops)
                }

                NightPhotosSection(images: $flow.photos)
                    .padding(.top, 10)

                PrimaryButton(title: "Rank this night →",
                              disabled: flow.stops.isEmpty || flow.stops.contains(where: { $0.pending })) {
                    flow.phase = "rank"
                }
                .padding(.top, 14)
            }
        }
        .alert("Couldn't save", isPresented: Binding(
            get: { bookmarkError != nil },
            set: { if !$0 { bookmarkError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(bookmarkError ?? "")
        }
    }

    private func addStop() {
        let nm = name.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        let tmpId = IDGen.next()
        let provisional = cat == .activity ? subtype : nil
        flow.stops.append(StopDraft(tmpId: tmpId, name: nm, category: cat, highlight: false, subtype: provisional, pending: true, timeMinutes: defaultStopTime(flow.stops.count)))
        name = ""; subtype = nil; searcher.update(query: "")
        Task {
            let r = await classifyVenue(nm)
            if let idx = flow.stops.firstIndex(where: { $0.tmpId == tmpId }) {
                flow.stops[idx].category = r.category
                flow.stops[idx].subtype = r.tag ?? provisional
                flow.stops[idx].area = r.area
                flow.stops[idx].price = r.price
                flow.stops[idx].pending = false
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        flow.stops.append(StopDraft(tmpId: tmpId, name: r.name, category: r.category, highlight: false,
                                     subtype: r.tag, area: r.area, price: r.price, pending: true,
                                     timeMinutes: defaultStopTime(flow.stops.count)))
        name = ""; searcher.update(query: ""); subtype = nil
        Task {
            let full = await searcher.resolve(r)
            if let idx = flow.stops.firstIndex(where: { $0.tmpId == tmpId }) {
                flow.stops[idx].category = full.category
                flow.stops[idx].subtype = full.tag
                flow.stops[idx].area = full.area
                flow.stops[idx].price = full.price
                flow.stops[idx].pending = false
            }
        }
    }
}

struct StopRowEditing: View {
    let index: Int
    @Binding var stop: StopDraft
    var onRemove: () -> Void = {}
    var body: some View {
        HStack(spacing: 10) {
            Text("\(index + 1)").font(.system(size: 12, weight: .bold)).foregroundColor(Theme.rose)
                .frame(width: 22, height: 22).background(Theme.blush).clipShape(Circle())
            Image(systemName: stop.category.icon).foregroundColor(Theme.rose)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(stop.name).font(.system(size: 14.5, weight: .medium)).foregroundColor(Theme.ink)
                    if stop.pending {
                        HStack(spacing: 5) {
                            ProgressView().scaleEffect(0.5)
                            Text("tagging…").font(.system(size: 12.5)).foregroundColor(Theme.muted)
                        }
                    } else if let st = stop.subtype {
                        Text("· \(st)").font(.system(size: 12.5)).foregroundColor(Theme.muted)
                    }
                }
                if !stop.pending && (stop.area != nil || stop.price != nil) {
                    PlaceMeta(area: stop.area, price: stop.price, compact: true)
                }
            }
            Spacer()
            Button(action: { stop.highlight.toggle() }) {
                Image(systemName: stop.highlight ? "star.fill" : "star")
                    .foregroundColor(stop.highlight ? Theme.amber : Theme.line)
            }
            Button(action: onRemove) {
                Image(systemName: "xmark").foregroundColor(Theme.muted).font(.system(size: 13))
            }
        }
        .padding(11)
        .background(Color.white).cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
        .padding(.bottom, 8)
    }
}
