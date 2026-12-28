import MapKit
import NoshCore
import SwiftUI

struct PlaceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let route: PlaceRoute

    var body: some View {
        if let place = model.vault.place(at: route.path) {
            PlacePage(place: place, writes: route.writes)
        } else {
            ContentUnavailableView("This place was removed", systemImage: "trash")
        }
    }
}

private struct PlacePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    let place: Place
    let writes: Bool

    @State private var draft = ""
    /// What the draft was started from, so a sync meanwhile is merged.
    @State private var seen: Place?
    @FocusState private var isWriting: Bool
    @State private var visit: VisitDraft?
    @State private var asksToRemove = false

    var body: some View {
        List {
            if !place.isEditable {
                Label("The top of this file can't be read, so it can't be changed here. Fix it on your Mac.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
            }
            Section("Notes") {
                TextField("Write a note…", text: $draft, axis: .vertical)
                    .lineLimit(4...)
                    .focused($isWriting)
            }
            Section {
                VStack(spacing: 6) {
                    StatusPicker(status: place.status) { status in model.vault.edit(place) { $0.setStatus(status) } }
                    StarPicker(rating: place.rating) { rating in model.vault.edit(place) { $0.setRating(rating.map(Double.init)) } }
                }
                .frame(maxWidth: .infinity)
            }
            visits
            location
        }
        .disabled(!place.isEditable)
        .navigationTitle(place.name)
        .navigationBarTitleDisplayMode(.large)
        .navigationSubtitle(place.summary)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isWriting {
                    Button("Done") { isWriting = false }.bold()
                } else {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Remove", systemImage: "trash", role: .destructive) { asksToRemove = true }
                    }
                }
            }
        }
        .confirmationDialog("Remove \(place.name)?", isPresented: $asksToRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { model.vault.remove(place); dismiss() }
        } message: {
            Text("Its notes and visits are deleted here and on your Mac.")
        }
        .sheet(item: $visit) { VisitView(place: place, draft: $0) }
        .onAppear {
            if seen == nil { draft = place.notes; seen = place }
            if writes { isWriting = true }
        }
        .onChange(of: place) { if !isWriting { draft = place.notes; seen = place } }
        .onChange(of: isWriting) { if !isWriting { saveNote(); draft = model.vault.place(at: place.path)?.notes ?? draft } }
        .onChange(of: scenePhase) { if scenePhase != .active { saveNote() } }
        .onDisappear { saveNote() }
        .task(id: draft) {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled, isWriting { saveNote() }
        }
    }

    private func saveNote() {
        guard let base = seen, model.vault.place(at: place.path) != nil,
              draft.trimmingCharacters(in: .whitespacesAndNewlines) != base.notes else { return }
        seen = model.vault.edit(base) { $0.setNotes(draft) }
    }

    private var visits: some View {
        Section("Visits") {
            ForEach(Array(place.visits.enumerated()).sorted { $0.element.date > $1.element.date }, id: \.offset) { index, item in
                Button { visit = VisitDraft(visit: item, index: index) } label: { VisitRow(visit: item) }.buttonStyle(.plain)
            }
            Button("Add a visit", systemImage: "plus") { visit = VisitDraft(visit: Visit(date: VisitDate.text(.now)), index: nil) }
        }
    }

    private var location: some View {
        Section {
            if let coordinate = place.coordinate {
                Map(initialPosition: .region(AppleSearch.around(coordinate, meters: 700)), interactionModes: []) {
                    Marker(place.name, systemImage: place.icon, coordinate: coordinate.map).tint(place.tint)
                }
                .id(coordinate)
                .frame(height: 150)
                .listRowInsets(.init())
            }
            if let address = place.address { Text(address).textSelection(.enabled) }
            Button("Open in Apple Maps", systemImage: "map") { openURL(MapLink.apple(place)) }
            Button("Open in Google Maps", systemImage: "arrow.up.forward.app") { openURL(MapLink.google(place)) }
            NavigationLink { LocateView(path: place.path) } label: {
                Label(place.coordinate == nil ? "Find the address" : "Change the location", systemImage: "mappin.and.ellipse")
            }
            if let phone = place.phone, let url = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") {
                Button(phone, systemImage: "phone") { openURL(url) }
            }
            if let website = place.website, let url = URL(string: website), ["http", "https"].contains(url.scheme) {
                Button(url.host() ?? website, systemImage: "safari") { openURL(url) }
            }
        } header: {
            Text("Where")
        } footer: {
            if let credit = place.source?.credit { Text(credit) }
        }
    }
}

enum MapLink {
    private static func query(_ place: Place) -> String {
        [place.name, place.address ?? place.area].compactMap { $0 }.joined(separator: ", ")
    }

    static func apple(_ place: Place) -> URL {
        if let id = place.appleID { return URL(string: "https://maps.apple.com/place")!.appending(queryItems: [.init(name: "place-id", value: id)]) }
        return URL(string: "https://maps.apple.com/")!.appending(queryItems: [.init(name: "q", value: query(place))])
    }

    /// Opens the Google Maps app when it's installed, the browser otherwise.
    static func google(_ place: Place) -> URL {
        URL(string: "https://www.google.com/maps/search/")!.appending(queryItems: [.init(name: "api", value: "1"), .init(name: "query", value: query(place))])
    }
}

private struct VisitRow: View {
    let visit: Visit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(VisitDate.label(visit.date)).font(.headline)
                if let meal = visit.meal { Text(meal).foregroundStyle(.secondary) }
                Spacer()
                if let rating = visit.overallRating { RatingLabel(rating: rating) }
            }
            ForEach(Array(visit.dishes.enumerated()), id: \.offset) { _, dish in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading) {
                        Text(dish.name)
                        if let note = dish.note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if let rating = dish.rating { RatingLabel(rating: Double(rating)) }
                }
                .font(.subheadline)
            }
            if let notes = visit.notes { Text(notes).font(.subheadline).foregroundStyle(.secondary) }
        }
        .contentShape(.rect)
    }
}

enum VisitDate {
    private static func formatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
    static func text(_ date: Date) -> String { formatter().string(from: date) }
    static func date(_ text: String) -> Date? { formatter().date(from: text) }
    static func label(_ text: String) -> String { date(text)?.formatted(date: .abbreviated, time: .omitted) ?? text }
}

struct VisitDraft: Identifiable {
    let id = UUID()
    var visit: Visit
    var index: Int?          // nil for a new visit
}

private struct VisitView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var place: Place          // as it was when the sheet opened
    @State private var visit: Visit
    @State private var date: Date
    @State private var dishes: [Item]
    @FocusState private var focused: UUID?
    private let index: Int?

    private struct Item: Identifiable { let id = UUID(); var dish: Dish }

    init(place: Place, draft: VisitDraft) {
        _place = State(initialValue: place)
        _visit = State(initialValue: draft.visit)
        _date = State(initialValue: VisitDate.date(draft.visit.date) ?? .now)
        _dishes = State(initialValue: draft.visit.dishes.map { Item(dish: $0) })
        index = draft.index
    }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                Section("Dishes") {
                    ForEach($dishes) { $item in
                        VStack(alignment: .leading, spacing: 0) {
                            TextField("Dish", text: $item.dish.name).focused($focused, equals: item.id)
                            TextField("Comment", text: Binding($item.dish.note, default: "")).font(.subheadline)
                            StarPicker(rating: item.dish.rating.map(Double.init), size: .body) { item.dish.rating = $0 }
                        }
                    }
                    .onDelete { dishes.remove(atOffsets: $0) }
                    Button("Add a dish", systemImage: "plus") {
                        let item = Item(dish: Dish(name: ""))
                        dishes.append(item)
                        focused = item.id
                    }
                }
                Section("Notes") {
                    TextField("How was it?", text: Binding($visit.notes, default: ""), axis: .vertical).lineLimit(3...)
                }
                if let index {
                    Button("Delete this visit", role: .destructive) {
                        model.vault.edit(place) { $0.removeVisit(at: index) }
                        dismiss()
                    }
                }
            }
            .navigationTitle(index == nil ? "New visit" : "Visit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
    }

    private func save() {
        // Keep a heading that isn't a date, such as "Last summer", unless changed.
        if VisitDate.date(visit.date) != nil || !Calendar.current.isDateInToday(date) { visit.date = VisitDate.text(date) }
        visit.dishes = dishes.map(\.dish).filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty || $0.rating != nil }
        model.vault.edit(place) { file in
            if let index { file.replaceVisit(at: index, with: visit) } else { file.addVisit(visit) }
        }
        dismiss()
    }
}

private extension Binding where Value == String {
    @MainActor init(_ source: Binding<String?>, default value: String) {
        self.init(get: { source.wrappedValue ?? value }, set: { source.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}

/// Puts a place on the map: pick a listing, or drop a pin.
struct LocateView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var options: [PlaceDetails]?

    var body: some View {
        List {
            Section {
                if let options {
                    ForEach(options, id: \.self) { option in
                        Button { choose { $0.locate(option, replacing: true) } } label: {
                            VStack(alignment: .leading) {
                                Text(option.name).font(.headline)
                                Text(option.address ?? option.area ?? "").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if options.isEmpty { Text("No listing found.").foregroundStyle(.secondary) }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                NavigationLink { PinView(start: model.vault.place(at: path), drop: { spot in choose { $0.pin(spot) } }) } label: {
                    Label("Drop a pin", systemImage: "mappin")
                }
            } footer: {
                Text("Overture Maps · © OpenStreetMap contributors")
            }
        }
        .navigationTitle(model.vault.place(at: path)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard options == nil, let place = model.vault.place(at: path) else { return }
            options = await model.lookUp(place.name).options
        }
    }

    private func choose(_ change: (inout PlaceFile) -> Void) {
        if let place = model.vault.place(at: path) { model.vault.edit(place, change) }
        dismiss()
    }
}

private struct PinView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let start: Place?
    let drop: (Coordinate) -> Void
    @State private var camera = MapCameraPosition.automatic
    @State private var center: Coordinate?

    var body: some View {
        Map(position: $camera) { UserAnnotation() }
            .onMapCameraChange(frequency: .continuous) { center = Coordinate(latitude: $0.region.center.latitude, longitude: $0.region.center.longitude) }
            .overlay {
                Image(systemName: "mappin").font(.largeTitle).foregroundStyle(.tint).offset(y: -16)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .safeAreaInset(edge: .bottom) {
                Button { if let center { drop(center); dismiss() } } label: { Text("Put the pin here").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).padding()
            }
            .navigationTitle("Drop a pin")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                var spot = start?.coordinate
                if spot == nil, let id = start?.appleID { spot = await AppleSearch.location(of: id) }
                if let known = spot { camera = .region(AppleSearch.around(known, meters: 600)) }
                else if let near = model.location.current ?? model.middleOfSavedPlaces { camera = .region(AppleSearch.around(near)) }
            }
    }
}
