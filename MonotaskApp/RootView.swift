import SwiftUI
import MonotaskCore

extension AppTab {
    var label: String {
        switch self {
        case .actions: "行动"
        case .projects: "项目"
        case .collect: "收集"
        case .boxes: "沉淀"
        case .settings: "设置"
        }
    }

    var symbolName: String {
        switch self {
        case .actions: "checkmark.circle"
        case .projects: "folder"
        case .collect: "tray"
        case .boxes: "archive"
        case .settings: "gearshape"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: AppTab = .defaultSelection
    @State private var inboxCount = 0

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases) { tab in
                page(for: tab)
                    .tabItem { Label(tab.label, systemImage: tab.symbolName) }
                    .tag(tab)
                    .badge(tab == .collect && inboxCount > 0 ? inboxCount : 0)
            }
        }
        .task {
            do {
                for try await items in model.database.watchInbox() {
                    inboxCount = items.count
                }
            } catch {
                inboxCount = 0
            }
        }
    }

    @ViewBuilder
    private func page(for tab: AppTab) -> some View {
        switch tab {
        case .actions: ActionsTab()
        case .projects: ProjectsTab()
        case .collect: CollectTab()
        case .boxes: BoxesTab()
        case .settings: SettingsTab()
        }
    }
}
