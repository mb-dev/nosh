import NoshCore
import SwiftUI
import VisionKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("lookupServer") private var lookupServer = ""
    @State private var address = ""
    @State private var token = ""
    @State private var problem: String?
    @State private var scans = false

    private var isChanged: Bool { address != (model.server?.url.absoluteString ?? "") || token != (model.server?.token ?? "") }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://mac.tailnet.ts.net:8798", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Token", text: $token)
                        .textContentType(.oneTimeCode)          // or iOS offers to save it as a password
                    if DataScannerViewController.isSupported {
                        Button("Scan the pairing code", systemImage: "qrcode.viewfinder") { scans = true }
                    }
                    if isChanged {
                        Button(model.server == nil ? "Connect" : "Save", action: connect).disabled(address.isEmpty || token.isEmpty)
                    }
                } header: {
                    Text("Your Mac")
                } footer: {
                    Text(problem ?? "Both are kept in this phone's Keychain. The phone reaches your Mac over Tailscale.")
                }
                if model.server != nil {
                    Section("Sync") {
                        status
                        Button("Sync now", systemImage: "arrow.triangle.2.circlepath") { model.vault.sync() }
                        Button("Disconnect", role: .destructive) { model.disconnect(); address = ""; token = "" }
                    }
                }
                Section {
                    TextField(OpenStreetMap.publicServer, text: $lookupServer)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text("Address lookup server")
                } footer: {
                    Text("Used only for restaurants outside the bundled Bay Area list. It is sent the restaurant's name and the rough area.")
                }
                Section("Credits") {
                    Link("Restaurant details: Overture Maps Foundation", destination: URL(string: "https://docs.overturemaps.org/attribution/")!)
                    Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    NavigationLink("Licenses") {
                        ScrollView {
                            // In pieces: one text this long is too tall to draw.
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(Array(Self.notices.enumerated()), id: \.offset) { Text($1).font(.footnote).textSelection(.enabled) }
                            }
                            .padding()
                        }
                        .navigationTitle("Licenses")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $scans) { CodeScanner { read($0) }.ignoresSafeArea() }
        }
        .onChange(of: model.server, initial: true) { showServer() }
        // The code or the link can be pasted into either field too.
        .onChange(of: address) { read(address) }
        .onChange(of: token) { read(token) }
    }

    private func showServer() {
        address = model.server?.url.absoluteString ?? ""
        token = model.server?.token ?? ""
    }

    private static let notices = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }?
        .components(separatedBy: "\n\n").filter { !$0.hasPrefix("```") } ?? []

    @ViewBuilder private var status: some View {
        let pending = model.vault.pendingChanges
        switch model.vault.syncState {
        case .failed(let error):
            Label(error.message, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
        case .syncing where model.vault.lastSync == nil:
            Label("Syncing…", systemImage: "icloud")
        default:
            LabeledContent("Last synced", value: model.vault.lastSync?.formatted(date: .abbreviated, time: .standard) ?? "Never")
        }
        LabeledContent("Places", value: "\(model.vault.places.count)")
        LabeledContent("Waiting to sync", value: "\(pending)")
    }

    private func read(_ code: String) {
        if let link = PairLink(code) {
            scans = false
            showServer()
            model.connect(link)
            return
        }
        guard let settings = ServerSettings(pairingCode: code) else { return }
        scans = false
        address = settings.url.absoluteString
        token = settings.token
        connect()
    }

    private func connect() {
        guard let settings = ServerSettings(address: address, token: token) else {
            problem = "Enter the https:// address your Mac has on Tailscale."
            return
        }
        problem = nil
        address = settings.url.absoluteString
        token = settings.token
        model.connect(settings)
    }
}

/// Reads the pairing link's code, or the one on Restauranteer's own Settings page.
private struct CodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) { try? scanner.startScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in items {
                if let text = code.payloadStringValue, PairLink(text) != nil || ServerSettings(pairingCode: text) != nil {
                    scanner.stopScanning()
                    found(text)
                    return
                }
            }
        }
    }
}
