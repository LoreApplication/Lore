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

                    if !stops.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            FieldLabel(label: "Stops")
                            Text("Tap ★ to mark the highlight. Tap ✕ to remove a stop.")
                                .font(.system(size: 11.5)).foregroundColor(Theme.muted)
                            ForEach(Array(stops.enumerated()), id: \.element.id) { i, s in
                                StopRowEditing(index: i, stop: $stops[i], onRemove: {
                                    stops.removeAll { $0.tmpId == s.tmpId }
                                })
                            }
                        }
                    }

                    PrimaryButton(title: loading ? "Saving…" : "Save changes", disabled: loading) {
                        save()
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle("Edit night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(Theme.muted)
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
                             subtype: v.subtype, area: v.area, price: v.price)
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
