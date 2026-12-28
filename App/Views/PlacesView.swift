import MapKit
import NoshCore
import SwiftUI

struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var filter: PlaceStatus?
    @State private var showsMap = false
    @State private var showsSettings = false
    @State private var path: [PlaceRoute] = []

    private var places: [Place] {
        model.vault.places.filter { (filter == nil || $0.status == filter) && (search.isEmpty || $0.matches(search)) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if model.vault.places.isEmpty {
                    empty
                } else if showsMap {
                    SavedMap(places: places) { path.append(PlaceRoute(path: $0)) }
                } else {
                    list
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !model.vault.places.isEmpty {
                    Picker("Show", selection: $filter) {
                        Text("All").tag(PlaceStatus?.none)
                        ForEach(PlaceStatus.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name, area, cuisine or note")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: hasProblem ? "exclamationmark.icloud" : "gearshape") { showsSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(showsMap ? "List" : "Map", systemImage: showsMap ? "list.bullet" : "map") { showsMap.toggle() }
                }
            }
            .navigationDestination(for: PlaceRoute.self) { PlaceView(route: $0) }
            .sheet(isPresented: $showsSettings) { SettingsView() }
        }
    }

    private var hasProblem: Bool {
        if case .failed(let error) = model.vault.syncState, case .unreachable = error { return false }
        if case .failed = model.vault.syncState { return true }
        return false
    }

    private var list: some View {
        List {
            ForEach(places) { place in
                NavigationLink(value: PlaceRoute(path: place.path)) { PlaceRow(place: place) }
                    .swipeActions(edge: .leading) {
                        Button("Note", systemImage: "square.and.pencil") { path.append(PlaceRoute(path: place.path, writes: true)) }.tint(.accentColor)
                    }
            }
        }
        .listStyle(.plain)
        .refreshable { await model.vault.syncAndWait() }
        .overlay {
            if places.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("Nothing here yet", systemImage: filter?.icon ?? "fork.knife")
                } else {
                    ContentUnavailableView {
                        Label("No saved place matches", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Find “\(search)”") { model.findText = search; model.tab = .nearby }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No restaurants yet", systemImage: "fork.knife")
        } description: {
            Text("Find one to save, or connect your Mac to bring in the ones you have.")
        } actions: {
            Button("Find a restaurant") { model.tab = .nearby }.buttonStyle(.borderedProminent)
            if model.server == nil { Button("Connect your Mac") { showsSettings = true } }
        }
    }
}

struct PlaceRoute: Hashable {
    var path: String
    var writes = false
}

struct PlaceRow: View {
    let place: Place
    var noteLines = 1
    var distance: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: place.icon).foregroundStyle(place.tint).frame(width: 22)
                .accessibilityLabel(place.status?.label ?? "Saved")
            VStack(alignment: .leading, spacing: 2) {
                Text(place.name).font(.headline)
                if !place.summary.isEmpty { Text(place.summary).font(.subheadline).foregroundStyle(.secondary) }
                if !place.notes.isEmpty {
                    Text(place.notes.replacing(/\s*\n+\s*/, with: " ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(noteLines)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                if let rating = place.rating { RatingLabel(rating: rating) }
                if let distance { Text(distance).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 4)
    }
}

struct SavedMap: View {
    @Environment(AppModel.self) private var model
    let places: [Place]
    let open: (String) -> Void
    @State private var camera = MapCameraPosition.automatic
    @State private var selected: String?
    @State private var showsMissing = false

    var body: some View {
        let missing = places.filter { model.spot($0) == nil }
        Map(position: $camera, selection: $selected) {
            UserAnnotation()
            ForEach(places) { place in
                if let spot = model.spot(place) {
                    Marker(place.name, systemImage: place.icon, coordinate: spot.map).tint(place.tint).tag(place.path)
                }
            }
        }
        .mapControls { MapUserLocationButton(); MapCompass() }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if !missing.isEmpty, selected == nil {
                    Button("\(missing.count) not on the map", systemImage: "mappin.slash") { showsMissing = true }
                        .buttonStyle(.glass)
                }
                if let place = places.first(where: { $0.path == selected }) {
                    Button { open(place.path) } label: {
                        HStack {
                            PlaceRow(place: place)
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular, in: .rect(cornerRadius: 22))
                }
            }
            .padding()
        }
        .onAppear {
            if places.allSatisfy({ model.spot($0) == nil }), let here = model.location.current { camera = .region(AppleSearch.around(here)) }
        }
        .sheet(isPresented: $showsMissing) { MissingPlaces(places: missing) }
        .task(id: places.map(\.path)) { await model.locateSavedPlaces() }
    }
}

/// Places a person or bot added by name only.
private struct MissingPlaces: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let places: [Place]
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(places) { place in
                        NavigationLink { LocateView(path: place.path) } label: { PlaceRow(place: place) }
                    }
                } footer: {
                    Text("Find All fills in the ones with a clear match. Tap any other to choose.")
                }
            }
            .navigationTitle("Not on the map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking { ProgressView() } else { Button("Find All") { Task { await findAll() } } }
                }
            }
        }
        .onChange(of: places.isEmpty) { if places.isEmpty { dismiss() } }
    }

    private func findAll() async {
        isWorking = true
        for place in places {
            if let sure = await model.lookUp(place.name).sure { model.vault.edit(place) { $0.locate(sure) } }
        }
        isWorking = false
    }
}
