import SwiftUI
import LoreCore

struct AddFlowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @Binding var isPresented: Bool
    @Binding var didLogNight: Bool
    @State private var flow: FlowState
    /// Lore accounts tagged on this night and its stops; staged as the night commits.
    @State private var tags: TagDraft

    /// `start` picks up a held night at the ranking step; nil starts a new night.
    init(model: AppModel, auth: AuthModel, isPresented: Binding<Bool>, didLogNight: Binding<Bool>,
         start: AddFlowStart? = nil) {
        _model = ObservedObject(wrappedValue: model)
        _auth = ObservedObject(wrappedValue: auth)
        _isPresented = isPresented
        _didLogNight = didLogNight
        _flow = State(initialValue: start?.flow ?? FlowState())
        _tags = State(initialValue: start?.tags ?? TagDraft())
    }

    var body: some View {
        VStack {
            switch flow.phase {
            case "details":
                DetailsStepView(flow: $flow, tags: $tags, auth: auth, onClose: {
                    // Backed all the way out: a night held earlier in this flow goes too.
                    if let id = flow.heldNightId { model.discardHeld(id: id) }
                    isPresented = false
                })
            case "stops":
                StopsStepView(flow: $flow, tags: $tags)
            case "rank":
                // Ranking needs the user's other nights. Until they've loaded, the night is kept
                // on the phone, and ranking starts here the moment they arrive.
                if model.historyState.isLoaded {
                    RankStepView(flow: $flow, tags: tags, model: model)
                } else {
                    HeldNightStepView(onBack: { flow.phase = "stops" }, onClose: { isPresented = false })
                        .onAppear { flow.heldNightId = model.holdNight(flow, tags: tags) }
                }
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
        .background(Theme.background)
        .interactiveDismissDisabled()
    }
}

/// The ranking step while the user's other nights haven't loaded (offline, or a slow load).
/// The night is already kept on the phone; closing keeps it, and Lore opens it for ranking
/// once the nights are in.
struct HeldNightStepView: View {
    let onBack: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How did it stack up?", sub: "Your other nights are still loading.",
                       onBack: onBack, onClose: onClose)
            HStack(alignment: .top, spacing: 10) {
                ProgressView()
                Text("This night is saved on this phone. You'll rank it as soon as your nights load.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}

// MARK: - Step 1: Details

struct DetailsStepView: View {
    @Binding var flow: FlowState
    @Binding var tags: TagDraft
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
                NightTagsField(tagged: $tags.night)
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
    @Binding var tags: TagDraft
    @State private var name = ""
    @State private var cat: Category = .dinner
    @State private var subtype: String? = nil
    @StateObject private var searcher = VenueSearcher()
    /// A failed bookmark save from a suggestion row. Shown here because the row
    /// is gone once the suggestions clear (picking one, tapping +).
    @State private var bookmarkError: String? = nil
    /// A stop's picked photos are still loading. Ranking reads them once, at the end.
    @State private var photosLoading = false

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
                                Image(systemName: cm.icon).font(Theme.caption)
                                Text(cm.label).font(Theme.caption).fontWeight(.semibold)
                            }
                            .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .background(on ? Theme.accent : Theme.surface)
                            .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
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
                                Text(t).font(Theme.caption).fontWeight(.semibold)
                                    .foregroundColor(on ? Theme.accent : Theme.textSecondary)
                                    .padding(.horizontal, 11).padding(.vertical, 6)
                                    .background(on ? Theme.accentWash : Theme.surface)
                                    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, style: StrokeStyle(lineWidth: 1, dash: on ? [] : [3])))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.bottom, Theme.spaceMD)
                }

                HStack(spacing: Theme.spaceSM) {
                    ZStack(alignment: .trailing) {
                        TextField("Search a place…", text: $name)
                            .font(Theme.body)
                            .padding(Theme.spaceMD).padding(.trailing, searcher.isSearching ? 24 : 0)
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                            .onChange(of: name) { _, newVal in searcher.update(query: newVal) }
                        if searcher.isSearching {
                            ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                        }
                    }
                    Button(action: addStop) {
                        Image(systemName: "plus").foregroundColor(Theme.background)
                            .frame(width: 46, height: 46).background(Theme.text).cornerRadius(Theme.radiusMD)
                    }
                    .accessibilityLabel("Add stop")
                }
                .padding(.bottom, Theme.spaceSM)

                if !searcher.results.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                            HStack(spacing: 0) {
                                Button(action: { pickSuggestion(r) }) {
                                    HStack(spacing: 10) {
                                        Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                            .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(r.name).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text).lineLimit(1)
                                                if let tag = r.tag { Text(tag).font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent) }
                                            }
                                            PlaceMeta(area: r.area, price: r.price)
                                        }
                                        Spacer()
                                        Image(systemName: "plus").foregroundColor(Theme.textSecondary)
                                    }
                                    .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 10)
                                }
                                // Save for later: adds the venue to the want-to-try list,
                                // not to tonight's stops. Resolves it first for coordinates.
                                SaveToListButton(key: r.name, onFailure: { bookmarkError = $0 }) {
                                    let full = await searcher.resolve(r)
                                    return .place(full, name: r.name)
                                }
                                .padding(.trailing, 8)
                            }
                            .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                        }
                    }
                    .background(Theme.surface).cornerRadius(Theme.radiusMD)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                    .padding(.bottom, Theme.spaceSM)
                } else if searcher.hasError {
                    Text("Couldn't reach search. Type the name and hit +.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .padding(.bottom, Theme.spaceSM)
                }

                Text("Search returns real venues with their area, price, and type — auto-tagged. No star ratings: your ranking is the only verdict. Or type a name and we'll tag it.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.bottom, 14)

                if flow.stops.isEmpty {
                    VStack(spacing: Theme.spaceSM) {
                        Image(systemName: "mappin").font(Theme.display).foregroundColor(Theme.border)
                        Text("No stops yet. Add where the night took you.")
                    }
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 40)
                }
                if !flow.stops.isEmpty {
                    Text("Set each stop's time with − / +, or drag the time to scrub. They reorder onto the timeline.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .padding(.bottom, 8)
                    // Photos are added per stop on each card (up to 6), not for the night as a whole.
                    TimelineSection(stops: $flow.stops, stopTags: $tags.stops)
                }

                PrimaryButton(title: "Rank this night →",
                              disabled: flow.stops.isEmpty || flow.stops.contains(where: { $0.pending })
                                  || photosLoading) {
                    flow.phase = "rank"
                }
                .padding(.top, 14)
            }
        }
        .onPreferenceChange(PhotosLoadingKey.self) { photosLoading = $0 }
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
        let chosen = cat
        let provisional = cat == .activity ? subtype : nil
        flow.stops.append(StopDraft(tmpId: tmpId, name: nm, category: cat, highlight: false, subtype: provisional, pending: true, timeMinutes: defaultStopTime(flow.stops.count)))
        name = ""; subtype = nil; searcher.update(query: "")
        Task {
            // The stop is already on the night. Search only fills in the details, and the
            // picked category stays when it can't.
            let r = await classifyVenue(nm)
            if let idx = flow.stops.firstIndex(where: { $0.tmpId == tmpId }) {
                flow.stops[idx].apply(r, chosen: chosen, chosenSubtype: provisional, typed: true)
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        let chosen = cat
        let provisional = cat == .activity ? subtype : nil
        flow.stops.append(StopDraft(tmpId: tmpId, name: r.name, category: cat, highlight: false,
                                     subtype: provisional, pending: true,
                                     timeMinutes: defaultStopTime(flow.stops.count)))
        name = ""; searcher.update(query: ""); subtype = nil
        Task {
            let full = await searcher.resolve(r)
            if let idx = flow.stops.firstIndex(where: { $0.tmpId == tmpId }) {
                flow.stops[idx].apply(full, chosen: chosen, chosenSubtype: provisional, typed: false)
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
            Text("\(index + 1)").font(Theme.caption).bold().foregroundColor(Theme.accent)
                .frame(width: 22, height: 22).background(Theme.accentWash).clipShape(Circle())
            Image(systemName: stop.category.icon).foregroundColor(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(stop.name).font(Theme.body).foregroundColor(Theme.text)
                    if stop.pending {
                        HStack(spacing: 5) {
                            ProgressView().scaleEffect(0.5)
                            Text("tagging…").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                    } else if let st = stop.subtype {
                        Text("· \(st)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                }
                if !stop.pending && (stop.area != nil || stop.price != nil) {
                    PlaceMeta(area: stop.area, price: stop.price, compact: true)
                }
            }
            Spacer()
            Button(action: { stop.highlight.toggle() }) {
                Image(systemName: stop.highlight ? "star.fill" : "star")
                    .foregroundColor(stop.highlight ? Theme.accent : Theme.border)
            }
            .accessibilityLabel(stop.highlight ? "Remove highlight from \(stop.name)" : "Highlight \(stop.name)")
            Button(action: onRemove) {
                Image(systemName: "xmark").foregroundColor(Theme.textSecondary).font(Theme.caption)
            }
            .accessibilityLabel("Remove \(stop.name)")
        }
        .padding(11)
        .background(Theme.surface).cornerRadius(Theme.radiusMD)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
        .padding(.bottom, Theme.spaceSM)
    }
}
