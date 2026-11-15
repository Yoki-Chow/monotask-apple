import SwiftUI

enum ProtoBox: String, CaseIterable, Sendable {
    case inbox, action, project, waiting, someday, reference, trash, done

    var label: String {
        switch self {
        case .inbox: "收件箱"
        case .action: "行动"
        case .project: "项目"
        case .waiting: "等待"
        case .someday: "未来可能会"
        case .reference: "参考资料"
        case .trash: "垃圾箱"
        case .done: "已完成"
        }
    }

    var tint: Color {
        switch self {
        case .inbox: .blue
        case .action: .blue
        case .project: .purple
        case .waiting: .orange
        case .someday: .gray
        case .reference: .teal
        case .trash: .red
        case .done: .green
        }
    }
}

struct ProtoItem: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var note: String = ""
    var box: ProtoBox = .inbox
    var tags: [String] = []
    var createdAt: Int
}

@Observable
final class ProtoStore {
    var items: [ProtoItem] = ProtoStore.seed()
    var lifo = true

    static func seed() -> [ProtoItem] {
        [
            ProtoItem(title: "整理书房书架", note: "顺便淘汰一批旧书", createdAt: 3),
            ProtoItem(title: "预约牙医复诊", note: "上次洗牙医生说半年复查", createdAt: 2),
            ProtoItem(title: "写周报", note: "", createdAt: 1),
        ]
    }

    var inbox: [ProtoItem] {
        let pending = items.filter { $0.box == .inbox }
        return lifo ? pending.sorted { $0.createdAt > $1.createdAt }
                    : pending.sorted { $0.createdAt < $1.createdAt }
    }

    func items(in box: ProtoBox) -> [ProtoItem] {
        items.filter { $0.box == box }
    }

    func capture(title: String, note: String = "") {
        items.append(ProtoItem(title: title, note: note, createdAt: (items.map(\.createdAt).max() ?? 0) + 1))
    }

    func classify(_ item: ProtoItem, to box: ProtoBox, asProject: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        if box == .project && asProject {
            items[idx].box = .project
        } else {
            items[idx].box = box == .project ? .action : box
        }
    }

    func skip() {}
}
