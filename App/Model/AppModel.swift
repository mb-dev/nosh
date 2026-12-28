import Network
import NoshCore
import SwiftUI
import UIKit

@MainActor @Observable
final class AppModel {
    enum Tab { case nearby, places }

    let vault = Vault(folder: .applicationSupportDirectory.appending(path: "Vault"))
    let location = LocationProvider()
    var tab = Tab.nearby
    var findText = ""
    private(set) var server: ServerSettings?

    private let bundled = PlaceIndex(url: Bundle.main.url(forResource: "places", withExtension: "tsv")!)
    private let openStreetMap = OpenStreetMap()
    private let network = NWPathMonitor()

    init() {
        server = ServerKeychain.load()
        vault.connect(server.map(HTTPSyncServer.init))
        network.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.vault.sync() }
        }
        network.start(queue: .main)
    }

    func connect(_ settings: ServerSettings) {
        server = settings
        ServerKeychain.save(settings)
        vault.connect(HTTPSyncServer(settings: settings))
    }

    private(set) var isConnecting = false
    private var connecting: Task<Void, Never>?

    /// Connects from a pairing link. What was connected before stays until the
    /// new connection is known to work.
    func connect(_ link: PairLink) {
        connecting?.cancel()
        isConnecting = true
        connecting = Task {
            var problem: SyncError?
            do {
                let settings = try await link.exchange()
                guard vault.belongs(to: try await HTTPSyncServer(settings: settings).vaultID()) else { throw SyncError.differentVault }
                guard !Task.isCancelled else { return }
                connect(settings)
                tab = .places
            } catch {
                problem = error as? SyncError ?? .unreachable(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            isConnecting = false
            if let problem { show(problem, for: link) }
        }
    }

    /// Shown by UIKit so that it also appears over an open sheet.
    private func show(_ problem: SyncError, for link: PairLink) {
        var message = problem.message
        if case .unreachable = problem {
            message = "Can't reach your Mac. Check that Tailscale is on, on this iPhone and on the Mac, and that the Mac is awake."
        }
        let alert = UIAlertController(title: "Couldn't connect", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        if case .unreachable = problem {
            let again = UIAlertAction(title: "Try Again", style: .default) { [weak self] _ in self?.connect(link) }
            alert.addAction(again)
            alert.preferredAction = again
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.compactMap(\.keyWindow).first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        top?.present(alert, animated: true)
    }

    func disconnect() {
        server = nil
        ServerKeychain.save(nil)
        vault.disconnect()
    }

    /// Gives edits made just before leaving the app time to reach the Mac.
    func finishSyncInBackground() {
        guard vault.pendingChanges > 0, server != nil else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackgroundTask() }
        Task {
            await vault.syncAndWait()
            endBackgroundTask()
        }
    }

    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    private func endBackgroundTask() {
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: Where things are

    /// Apple's own location for places saved without one. For this session only.
    private var live: [String: Coordinate] = [:]

    func spot(_ place: Place) -> Coordinate? { place.coordinate ?? place.appleID.flatMap { live[$0] } }

    func locateSavedPlaces() async {
        for id in vault.places.filter({ $0.coordinate == nil }).compactMap(\.appleID) where live[id] == nil {
            live[id] = await AppleSearch.location(of: id)
        }
    }

    /// The saved place this listing is, if any.
    func saved(_ listing: Listing) -> Place? {
        vault.places.first { place in
            if let id = place.appleID, listing.appleIDs.contains(id) { return true }
            guard Match.sameName(place.name, listing.name), let spot = spot(place), let other = listing.coordinate else { return false }
            return Match.distance(spot, other) < 300
        }
    }

    /// Restaurants around a point, nearest first. Falls back to the bundled
    /// list, which works without a connection.
    func nearby(_ center: Coordinate) async -> [Listing] {
        if let found = try? await AppleSearch.nearby(center), !found.isEmpty { return found.map { Listing($0) } }
        return await bundled.nearby(center, within: 800).map { Listing($0) }
    }

    // MARK: Address lookup

    struct Lookup { var sure: PlaceDetails?; var options: [PlaceDetails] }

    /// Address and location for a restaurant, from data that may be saved: the
    /// bundled places first, then OpenStreetMap. `spot` only helps to match.
    func lookUp(_ name: String, at spot: Coordinate? = nil) async -> Lookup {
        let center = spot ?? location.current ?? middleOfSavedPlaces
        let near = await bundled.search(name, near: center)
        if let sure = Match.sure(name, at: spot, near: center, in: near) { return Lookup(sure: sure, options: near) }
        guard let center else { return Lookup(sure: nil, options: near) }
        let server = UserDefaults.standard.string(forKey: "lookupServer").flatMap { $0.isEmpty ? nil : $0 } ?? OpenStreetMap.publicServer
        let mapped = (try? await openStreetMap.search(name, near: center, server: server)) ?? []
        return Lookup(sure: Match.sure(name, at: spot, near: center, in: mapped), options: near + mapped)
    }

    var middleOfSavedPlaces: Coordinate? {
        let known = vault.places.compactMap(\.coordinate)
        guard !known.isEmpty else { return nil }
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        return Coordinate(latitude: middle(known.map(\.latitude)), longitude: middle(known.map(\.longitude)))
    }
}
