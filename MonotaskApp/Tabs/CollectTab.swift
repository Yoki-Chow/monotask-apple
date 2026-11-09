import SwiftUI

struct CollectTab: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "收集箱是空的",
                systemImage: "tray",
                description: Text("这里用于快速记下想到的事，收集录入将在后续版本提供。")
            )
            .navigationTitle("收集")
        }
    }
}
