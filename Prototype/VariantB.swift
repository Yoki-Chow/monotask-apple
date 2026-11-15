import SwiftUI

/// 变体 B：OmniFocus 4 风。透视列表、密行、swipe 操作、表单页归类。
struct VariantB: View {
    let root: ProtoRoot
    var autoJudge = false
    @State private var store = ProtoStore()
    @State private var path = NavigationPath()
    @State private var showCaptureForm = false
    @State private var classifyTarget: ProtoItem?
    @State private var showJudgeHint = false

    @State private var formTitle = ""
    @State private var formNote = ""
    @State private var formBox: ProtoBox = .action

    private var rootVariant: Binding<ProtoVariant> {
        Binding { root.variant } set: { root.variant = $0 }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if autoJudge {
                    inboxList
                } else {
                    perspectivesList
                }
            }
            .navigationTitle("monotask")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { root.switcherMenu(rootVariant) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCaptureForm = true
                    } label: { Image(systemName: "square.and.pencil") }
                }
            }
        }
        .sheet(isPresented: $showCaptureForm) { captureForm }
        .sheet(item: $classifyTarget) { item in classifyForm(item) }
    }

    private var perspectivesList: some View {
        List {
            Section("透视") {
                perspective("收件箱", "tray", count: store.inbox.count, tint: .blue) {
                    inboxList
                }
                perspective("今天", "sun.max", count: store.items(in: .action).count, tint: .orange) {
                    boxList(.action)
                }
                perspective("等待", "clock", count: store.items(in: .waiting).count, tint: .brown) {
                    boxList(.waiting)
                }
                perspective("未来可能会", "sparkles", count: store.items(in: .someday).count, tint: .gray) {
                    boxList(.someday)
                }
            }
        }
    }

    private func perspective(_ name: String, _ symbol: String, count: Int, tint: Color,
                             @ViewBuilder content: () -> some View) -> some View {
        NavigationLink {
            content()
        } label: {
            HStack {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 26)
                Text(name)
                Spacer()
                Text("\(count)").foregroundStyle(.secondary).font(.callout)
            }
        }
    }

    // MARK: 收件箱（判断主面）

    @ViewBuilder
    private var inboxList: some View {
        List {
            if !store.inbox.isEmpty {
                Section {
                    Button {
                        showJudgeHint = true
                    } label: {
                        Label("逐张过卡模式（原型未提供，本变体走列表内操作）", systemImage: "info.circle")
                            .font(.footnote)
                    }
                    .foregroundStyle(.secondary)
                }
                Section("收件箱 · \(store.inbox.count)") {
                    ForEach(store.inbox) { item in
                        row(item)
                            .swipeActions(edge: .trailing) {
                                Button("归类") { classifyTarget = item }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .leading) {
                                Button("完成") { store.classify(item, to: .done) }
                                .tint(.blue)
                            }
                    }
                }
            } else {
                ContentUnavailableView("收件箱为空", systemImage: "tray")
            }
        }
        .navigationTitle("收件箱")
        .alert("本变体的判断 = 列表内滑动 + 详情表单", isPresented: $showJudgeHint) {
            Button("知道了") {}
        } message: {
            Text("右滑归类、左滑完成，或点条目进编辑表单。")
        }
    }

    private func boxList(_ box: ProtoBox) -> some View {
        List {
            Section(box.label) {
                ForEach(store.items(in: box)) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: ProtoItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(for: item.box))
                .foregroundStyle(item.box.tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.callout)
                if !item.note.isEmpty {
                    Text(item.note).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 1)
    }

    private func icon(for box: ProtoBox) -> String {
        switch box {
        case .inbox: "tray"
        case .action: "circle"
        case .project: "folder"
        case .waiting: "clock"
        case .someday: "sparkles"
        case .reference: "books.vertical"
        case .trash: "trash"
        case .done: "checkmark.circle.fill"
        }
    }

    // MARK: 表单

    private var captureForm: some View {
        NavigationStack {
            Form {
                Section("新建") {
                    TextField("标题", text: $formTitle)
                    TextField("备注", text: $formNote, axis: .vertical)
                }
                Section("归属") {
                    Picker("类型", selection: $formBox) {
                        ForEach([ProtoBox.action, .project, .waiting, .someday], id: \.self) {
                            Text($0.label).tag($0)
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .navigationTitle("收集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showCaptureForm = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        store.capture(title: formTitle, note: formNote)
                        if formBox != .inbox { store.classify(store.items.last!, to: formBox) }
                        formTitle = ""
                        formNote = ""
                        showCaptureForm = false
                    }
                    .disabled(formTitle.isEmpty)
                }
            }
        }
    }

    private func classifyForm(_ item: ProtoItem) -> some View {
        ClassifyForm(item: item) { box in
            store.classify(item, to: box)
            classifyTarget = nil
        }
    }
}

private struct ClassifyForm: View {
    let item: ProtoItem
    let onConfirm: (ProtoBox) -> Void
    @State private var selection: ProtoBox = .action
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("条目") {
                    Text(item.title).font(.callout)
                    if !item.note.isEmpty { Text(item.note).font(.footnote).foregroundStyle(.secondary) }
                }
                Section("归类为") {
                    Picker("类型", selection: $selection) {
                        ForEach([ProtoBox.action, .project, .waiting, .someday, .trash], id: \.self) {
                            Text($0.label).tag($0)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("归类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") { onConfirm(selection) }
                }
            }
        }
    }
}

struct ProtoPerspective: Hashable {
    let name: String
    let symbol: String
    let count: Int
    let tint: Color
}
