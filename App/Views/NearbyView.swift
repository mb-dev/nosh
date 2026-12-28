import MapKit
import NoshCore
import SwiftUI

struct Candidate: Identifiable {
    let id = UUID()
    var listing: Listing?          // nil when added by hand
    var typed: String
}

/// What's around: saved places first, then others to save. Typing searches by name.
struct NearbyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var area: AppleSearch.Area?          // nil means where I am
    @State private var listings: [Listing] = []
    @State private var loaded: Query?
    @State private var problem: String?
    @State private var showsMap = false
    @State private var picksArea = false
    @State private var saving: Candidate?
    @State private var path: [PlaceRoute] = []

    private struct Query: Equatable { var text: String; var center: Coordinate? }

    private var text: String { model.findText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var center: Coordinate? {
        area.map { Coordinate(latitude: $0.region.center.latitude, longitude: $0.region.center.longitude) } ?? model.location.current
    }
    private var query: Query { Query(text: text, center: center) }

    /// Saved places within a walk or short ride, nearest first; by name when searching.
    private var saved: [Place] {
        let known = model.vault.places.filter { text.isEmpty || $0.matches(text) }
        guard let center else { return text.isEmpty ? [] : known }
        let away = known.compactMap { place in model.spot(place).map { (place, Match.distance($0, center)) } }
        return away.filter { !text.isEmpty || $0.1 < 1600 }.sorted { $0.1 < $1.1 }.map(\.0)
            + (text.isEmpty ? [] : known.filter { model.spot($0) == nil })
    }

    var body: some View {
        @Bindable var model = model
        let saved = saved
        let others = listings.filter { model.saved($0) == nil }
        NavigationStack(path: $path) {
            Group {
                if showsMap, let center {
                    NearbyMap(center: center, saved: saved, others: others, open: open) { saving = Candidate(listing: $0, typed: text) } add: { add($0) }
                } else {
                    list(saved, others)
                }
            }
            .navigationTitle(area?.name ?? "Nearby")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $model.findText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Restaurant name")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Choose an area", systemImage: area == nil ? "location.fill" : "mappin.and.ellipse") { picksArea = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if center != nil {
                        Button(showsMap ? "List" : "Map", systemImage: showsMap ? "list.bullet" : "map") { showsMap.toggle() }
                    }
                }
            }
            .navigationDestination(for: PlaceRoute.self) { PlaceView(route: $0) }
            .sheet(isPresented: $picksArea) { AreaPicker(area: $area) }
            .sheet(item: $saving) { SaveView(candidate: $0) }
        }
        .task(id: query) { await load() }
        .task(id: model.vault.places.count) { await model.locateSavedPlaces() }
    }

    private func open(_ place: Place) { path.append(PlaceRoute(path: place.path)) }

    private func distance(_ spot: Coordinate?) -> String? {
        guard let spot, let center else { return nil }
        return Measurement(value: Match.distance(spot, center), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    private func list(_ saved: [Place], _ others: [Listing]) -> some View {
        List {
            if !saved.isEmpty {
                Section("Your places") {
                    ForEach(saved) { place in
                        NavigationLink(value: PlaceRoute(path: place.path)) {
                            PlaceRow(place: place, noteLines: 4, distance: distance(model.spot(place)))
                        }
                    }
                }
            }
            if !others.isEmpty {
                Section(text.isEmpty ? "Around here" : "Restaurants") {
                    ForEach(others) { listing in
                        ListingRow(listing: listing, distance: distance(listing.coordinate)) { saving = Candidate(listing: listing, typed: text) } add: { add(listing) }
                    }
                }
            }
            if !text.isEmpty {
                Section {
                    Button("Add “\(text)” yourself", systemImage: "plus") { saving = Candidate(listing: nil, typed: text) }
                } footer: {
                    if let problem { Text(problem) }
                }
            }
        }
        .refreshable {
            model.location.start()
            loaded = nil
            await load()
        }
        .overlay {
            if text.isEmpty, center == nil {
                ContentUnavailableView {
                    Label(model.location.isDenied ? "Location is off" : "Finding where you are…", systemImage: "location")
                } description: {
                    if model.location.isDenied { Text("Choose an area to see what's there, or search by name.") }
                } actions: {
                    Button("Choose an area") { picksArea = true }.buttonStyle(.borderedProminent)
                }
            } else if text.isEmpty, saved.isEmpty, others.isEmpty {
                if loaded == query {
                    ContentUnavailableView("Nothing within a short walk", systemImage: "fork.knife", description: Text("Search by name, or choose another area."))
                } else {
                    ProgressView()
                }
            }
        }
    }

    /// Saves in one tap when there are details that may be stored, and asks for
    /// the name otherwise.
    private func add(_ listing: Listing) {
        Task {
            var found = listing.details
            if found == nil { found = await model.lookUp(listing.name, at: listing.coordinate).sure }
            guard var found else { saving = Candidate(listing: listing, typed: text); return }
            found.appleID = listing.appleID
            model.vault.add(found)
        }
    }

    private func load() async {
        let query = query
        guard query != loaded else { return }
        guard !query.text.isEmpty else {
            guard let center = query.center else { listings = []; return }
            let found = await model.nearby(center)
            if !Task.isCancelled { (listings, loaded, problem) = (found, query, nil) }
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        do {
            let region = area?.region ?? (query.center ?? model.middleOfSavedPlaces).map { AppleSearch.around($0) }
            let found = try await AppleSearch.restaurants(query.text, in: region)
            guard !Task.isCancelled else { return }
            (listings, problem) = (found.map { Listing($0) }, found.isEmpty ? "Apple Maps has no restaurant by that name here." : nil)
        } catch {
            guard !Task.isCancelled else { return }
            (listings, problem) = ([], "Search needs a connection. You can still add the place by name.")
        }
        loaded = query
    }
}

/// Tap to write a note while saving, or the plus to just save.
private struct ListingRow: View {
    let listing: Listing
    let distance: String?
    let open: () -> Void
    let add: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(listing.name).font(.headline)
                    if let address = listing.address { Text(address).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                    let detail = [distance, listing.kind].compactMap { $0 }.joined(separator: " · ")
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            Button("Save \(listing.name)", systemImage: "plus.circle", action: add)
                .labelStyle(.iconOnly).font(.title2).foregroundStyle(.tint).frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
    }
}

private struct NearbyMap: View {
    @Environment(AppModel.self) private var model
    let center: Coordinate
    let saved: [Place]
    let others: [Listing]
    let open: (Place) -> Void
    let write: (Listing) -> Void
    let add: (Listing) -> Void
    @State private var camera = MapCameraPosition.automatic
    @State private var selected: String?

    var body: some View {
        Map(position: $camera, selection: $selected) {
            UserAnnotation()
            ForEach(others) { listing in
                if let spot = listing.coordinate {
                    Annotation(listing.name, coordinate: spot.map) {
                        let isSelected = listing.id == selected
                        Circle().fill(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.gray))
                            .stroke(.white, lineWidth: 2)
                            .frame(width: isSelected ? 22 : 14, height: isSelected ? 22 : 14)
                            .frame(width: 30, height: 30)
                            .contentShape(.circle)
                    }
                    .tag(listing.id)
                }
            }
            ForEach(saved) { place in
                if let spot = model.spot(place) { Marker(place.name, systemImage: place.icon, coordinate: spot.map).tint(place.tint).tag(place.path) }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass() }
        .onChange(of: center, initial: true) { camera = .region(AppleSearch.around(center, meters: 600)) }
        .overlay(alignment: .bottom) {
            let place = saved.first { $0.path == selected }, listing = others.first { $0.id == selected }
            if place != nil || listing != nil {
                Group {
                    if let place {
                        Button { open(place) } label: { PlaceRow(place: place, noteLines: 3).contentShape(.rect) }.buttonStyle(.plain)
                    } else if let listing {
                        ListingRow(listing: listing, distance: nil) { write(listing) } add: { add(listing) }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .padding()
            }
        }
    }
}

private struct AreaPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var area: AppleSearch.Area?
    @State private var text = ""
    @State private var results: [AppleSearch.Area] = []

    var body: some View {
        NavigationStack {
            List {
                Button("Near me", systemImage: "location.fill") { area = nil; dismiss() }
                ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                    Button(result.name, systemImage: "mappin.and.ellipse") { area = result; dismiss() }
                }
            }
            .navigationTitle("Search in")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "City or neighborhood")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .task(id: text) {
            guard !text.isEmpty else { results = []; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = (try? await AppleSearch.areas(text)) ?? []
            if !Task.isCancelled { results = found }
        }
    }
}

/// Saves a restaurant. Only the name is needed.
struct SaveView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let candidate: Candidate
    @State private var name = ""
    @State private var area = ""
    @State private var notes = ""
    @State private var status: PlaceStatus?
    @State private var details: PlaceDetails?
    @State private var isLooking = true
    @FocusState private var isWriting: Bool

    private var apple: Coordinate? { candidate.listing?.coordinate }
    private var searchName: String { candidate.listing?.name ?? candidate.typed }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Area", text: $area)
                } footer: {
                    if let details, let address = details.address {
                        Text("\(address)\n\(details.source?.credit ?? "")")
                    } else if isLooking {
                        Text("Looking up the address…")
                    } else {
                        Text("No address found to save. You can drop a pin later.")
                    }
                }
                Section { TextField("Write a note…", text: $notes, axis: .vertical).lineLimit(3...8).focused($isWriting) }
                Section { StatusPicker(status: status) { status = $0 }.listRowInsets(.init()).listRowBackground(Color.clear) }
            }
            .navigationTitle(candidate.listing?.name ?? "New place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isWriting = candidate.listing != nil }
        .task { await lookUp() }
    }

    private func lookUp() async {
        // Apple's name for the place is shown above but not saved, so start
        // from what was typed when that is the same name.
        if candidate.listing == nil || Match.sameName(candidate.typed, searchName) { name = candidate.typed }
        let typed = name
        var found = candidate.listing?.details
        if found == nil { found = await model.lookUp(searchName, at: apple).sure }
        isLooking = false
        guard let found, !Task.isCancelled else { return }
        details = found
        if name == typed { name = found.name }
        if area.isEmpty { area = found.area ?? "" }
    }

    private func save() {
        var saved = details ?? PlaceDetails(name: name)
        saved.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        saved.area = area
        saved.appleID = candidate.listing?.appleID
        let path = model.vault.add(saved, status: status, notes: notes)
        if details == nil, isLooking {
            let model = model, searchName = searchName, apple = apple
            Task {
                if let found = await model.lookUp(searchName, at: apple).sure, let place = model.vault.place(at: path) {
                    model.vault.edit(place) { $0.locate(found) }
                }
            }
        }
        dismiss()
    }
}

extension PlaceSource {
    var credit: String {
        switch self {
        case .overture: "Address from Overture Maps"
        case .openStreetMap: "Address © OpenStreetMap contributors"
        }
    }
}
