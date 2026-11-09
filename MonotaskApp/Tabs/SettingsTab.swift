import SwiftUI

struct SettingsTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "设置",
                systemImage: "gearshape",
                description: Text("deviceId: \(model.deviceId)")
            )
            .navigationTitle("设置")
        }
    }
}
