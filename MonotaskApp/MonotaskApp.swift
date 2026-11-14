import SwiftUI

@main
struct MonotaskApp: App {
    @State private var model: AppModel

    init() {
        do {
            model = try AppModel.live()
        } catch {
            fatalError("本地建库失败，monotask 无法继续：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}
