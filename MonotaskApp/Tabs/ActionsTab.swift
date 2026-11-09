import SwiftUI

struct ActionsTab: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "暂无行动",
                systemImage: "checkmark.circle",
                description: Text("从收集箱判断归类后，原子行动会出现在这里。")
            )
            .navigationTitle("行动")
        }
    }
}
