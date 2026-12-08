import SwiftUI

struct EditNightView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var title: String = ""
    @State private var person: String = ""
    @State private var date: String = ""
    @State private var stops: [StopDraft] = []
    @State private var loading = false

    // Add-a-stop state
    @State private var newName = ""
    @State private var newCat: Category = .dinner
    @StateObject private var searcher = VenueSearcher()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "What was the night?")
                        AppTextField(placeholder: "e.g. Tacos and a long walk", text: $title)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "Who with?")
                        AppTextField(placeholder: "A name or nickname", text: $person)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(label: "When?")
                        DatePicker("", selection: Binding(
                            get: { isoDate(date) ?? Date() },
                            set: { date = isoString($0) }
                        ), displayedComponents: .date)
                        .labelsHidden()
                    }

                    // Existing stops, on the timeline
                    if !stops.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.spaceSM) {
                            FieldLabel(label: "Stops")
                            Text("Set each stop's time with − / +, or drag the time to scrub. Star the highlight.")
                                .font(.system(size: 11.5)).foregroundColor(Theme.textSecondary)
                            TimelineSection(stops: $stops)
                        }
                    }

                    // Add another stop
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        FieldLabel(label: "Add a stop")

                        // Category picker
                        WrapHStack(spacing: 6) {
                            ForEach(Category.allCases) { cm in
                                let on = newCat == cm
                                Button(action: { newCat = cm }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: cm.icon).font(.system(size: 12))
                                        Text(cm.label).font(.system(size: 12.5, weight: .semibold))
                                    }
                                    .foregroundColor(on ? Theme.onAccent : Theme.textSecondary)
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(on ? Theme.accent : Theme.surface)
                                    .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                                    .clipShape(Capsule())
                                }
                            }
                        }

                        // Search field
                        HStack(spacing: Theme.spaceSM) {
                            ZStack(alignment: .trailing) {
                                TextField("Search a place…", text: $newName)
                                    .font(.system(size: 15))
                                    .padding(Theme.spaceMD).padding(.trailing, searcher.isSearching ? 24 : 0)
                                    .background(Theme.surface).cornerRadius(Theme.radiusMD)
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                                    .onChange(of: newName) { _, q in searcher.update(query: q) }
                                if searcher.isSearching {
                                    ProgressView().scaleEffect(0.7).padding(.trailing, 10)
                                }
                            }
                            Button(action: addTypedStop) {
                                Image(systemName: "plus").foregroundColor(Theme.background)
                                    .frame(width: 46, height: 46).background(Theme.text).cornerRadius(Theme.radiusMD)
                            }
                        }

                        // Search results
                        if !searcher.results.isEmpty {
                            VStack(spacing: 0) {
                                ForEach(Array(searcher.results.enumerated()), id: \.offset) { _, r in
                                    Button(action: { pickSuggestion(r) }) {
                                        HStack(spacing: 10) {
                                            Image(systemName: r.category.icon).foregroundColor(Theme.accent)
                                                .frame(width: 28, height: 28).background(Theme.accentWash).cornerRadius(Theme.radiusSM)
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 6) {
                                                    Text(r.name).font(.system(size: 14, weight: .semibold))
                                                        .foregroundColor(Theme.text).lineLimit(1)
                                                    if let tag = r.tag {
                                                        Text(tag).font(.system(size: 11, weight: .semibold))
                                                            .foregroundColor(Theme.accent)
                                                    }
                                                }
                                                PlaceMeta(area: r.area, price: r.price)
                                            }
                                            Spacer()
                                            Image(systemName: "plus").foregroundColor(Theme.textSecondary)
                                        }
                                        .padding(.horizontal, Theme.spaceMD).padding(.vertical, 10)
                                    }
                                    .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
                                }
                            }
                            .background(Theme.surface).cornerRadius(Theme.radiusMD)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
                        }
                    }

                    PrimaryButton(title: loading ? "Saving…" : "Save changes",
                                  disabled: loading || stops.contains(where: { $0.pending })) {
                        save()
                    }
                    .padding(.top, Theme.spaceXS)
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(Theme.textSecondary)
                }
            }
        }
        .onAppear { populate() }
    }

    private func populate() {
        guard let ev = model.db.evenings[eveningId] else { return }
        title = ev.title
        person = ev.person
        date = ev.date
        stops = ev.stopIds.compactMap { sid -> StopDraft? in
            guard let v = model.db.items[sid] else { return nil }
            return StopDraft(tmpId: sid, name: v.name, category: v.category,
                             highlight: model.db.highlights.contains(sid),
                             subtype: v.subtype, area: v.area, price: v.price,
                             timeMinutes: v.timeMinutes ?? 20 * 60)
        }
    }

    // MARK: Add stop

    private func addTypedStop() {
        let nm = newName.trimmingCharacters(in: .whitespaces)
        guard !nm.isEmpty else { return }
        let tmpId = IDGen.next()
        stops.append(StopDraft(tmpId: tmpId, name: nm, category: newCat, highlight: false, pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            let r = await classifyVenue(nm)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].category = r.category
                stops[idx].subtype = r.tag
                stops[idx].area = r.area
                stops[idx].price = r.price
                stops[idx].pending = false
            }
        }
    }

    private func pickSuggestion(_ r: PlaceResult) {
        let tmpId = IDGen.next()
        stops.append(StopDraft(tmpId: tmpId, name: r.name, category: r.category, highlight: false,
                               subtype: r.tag, area: r.area, price: r.price, pending: true))
        newName = ""; searcher.update(query: "")
        Task {
            let full = await searcher.resolve(r)
            if let idx = stops.firstIndex(where: { $0.tmpId == tmpId }) {
                stops[idx].category = full.category
                stops[idx].subtype = full.tag
                stops[idx].area = full.area
                stops[idx].price = full.price
                stops[idx].pending = false
            }
        }
    }

    private func save() {
        loading = true
        model.updateNight(eveningId: eveningId, title: title, person: person,
                          date: date, stops: stops)
        loading = false
        isPresented = false
    }
}
