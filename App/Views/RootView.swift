import NoshCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            Tab("Nearby", systemImage: "location", value: .nearby) { NearbyView() }
            Tab("Places", systemImage: "fork.knife", value: .places) { PlacesView() }
        }
        .overlay {
            if model.isConnecting {
                Label { Text("Connecting to your Mac…") } icon: { ProgressView() }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    .glassEffect()
            }
        }
        // Edits made on the Mac show up while the app is open.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            model.location.start()
            while !Task.isCancelled {
                model.vault.sync()
                try? await Task.sleep(for: .seconds(20))
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { model.finishSyncInBackground() }
        }
    }
}

extension PlaceStatus {
    var icon: String { self == .wantToTry ? "bookmark.fill" : "checkmark.circle.fill" }
    var color: Color { self == .wantToTry ? .orange : .green }
}

extension Place {
    var icon: String { status?.icon ?? "fork.knife" }
    var tint: Color { status?.color ?? .accentColor }
    var summary: String {
        ([cuisine.joined(separator: ", "), area ?? ""] + [priceLevel.map { String(repeating: "$", count: $0) } ?? ""])
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct RatingLabel: View {
    let rating: Double
    var body: some View {
        Label(rating.formatted(), systemImage: "star.fill")
            .labelStyle(TightLabel())
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityElement()
            .accessibilityLabel("Rated \(rating.formatted()) out of 5")
    }

    private struct TightLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) { configuration.icon.foregroundStyle(.yellow).imageScale(.small); configuration.title }
        }
    }
}

/// Tap a star to rate, tap it again to clear.
struct StarPicker: View {
    let rating: Double?
    var size: Font = .title2
    let set: (Int?) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { star in
                let value = rating ?? 0
                Button { set(Int(value.rounded(.up)) == star ? nil : star) } label: {
                    Image(systemName: value >= Double(star) ? "star.fill" : value > Double(star - 1) ? "star.leadinghalf.filled" : "star")
                        .font(size)
                        .foregroundStyle(value > Double(star - 1) ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
                        .frame(minWidth: 36, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(star) \(star == 1 ? "star" : "stars")")
                .accessibilityAddTraits(value.rounded(.up) == Double(star) ? .isSelected : [])
            }
        }
    }
}

/// Want to try and Been there, either or neither.
struct StatusPicker: View {
    let status: PlaceStatus?
    let set: (PlaceStatus?) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(PlaceStatus.allCases, id: \.self) { option in
                let isOn = status == option
                Button { set(isOn ? nil : option) } label: {
                    Label(option.label, systemImage: isOn ? option.icon : option == .wantToTry ? "bookmark" : "checkmark.circle")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isOn ? AnyShapeStyle(option.color) : AnyShapeStyle(.primary))
                        .background(isOn ? AnyShapeStyle(option.color.opacity(0.16)) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: status)
    }
}
