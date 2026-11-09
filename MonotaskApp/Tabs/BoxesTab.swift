import SwiftUI

struct BoxesTab: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "暂无沉淀",
                systemImage: "archive",
                description: Text("未来可能会、等待中与参考资料会出现在这里。")
            )
            .navigationTitle("沉淀")
        }
    }
}
