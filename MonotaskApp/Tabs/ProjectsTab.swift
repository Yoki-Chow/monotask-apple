import SwiftUI

struct ProjectsTab: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "暂无项目",
                systemImage: "folder",
                description: Text("从收集箱判断归类出的项目会出现在这里。")
            )
            .navigationTitle("项目")
        }
    }
}
