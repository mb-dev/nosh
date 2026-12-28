import NoshCore
import SwiftUI

@main
struct NoshApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environment(model)
                .onOpenURL { url in if let link = PairLink(url) { model.connect(link) } }
        }
    }
}
