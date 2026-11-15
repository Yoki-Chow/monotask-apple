import SwiftUI

/// 变体 A：Things 3 风。白底、大标题、圆形勾选、悬浮 + 快速收集、底部胶囊五选卡。
struct VariantA: View {
    let root: ProtoRoot
    var autoJudge = false
    @State private var store = ProtoStore()
    @State private var showCapture = false
    @State private var judging = false
    @State private var cardIndex = 0

    var body: some View {
        TabView {
            actionsTab.tabItem { Label("行动", systemImage: "checkmark.circle") }
            collectTab.tabItem { Label("收集", systemImage: "tray") }
            placeholder("项目", "folder").tabItem { Label("项目", systemImage: "folder") }
            placeholder("沉淀", "archive").tabItem { Label("沉淀", systemImage: "archive") }
            placeholder("设置", "gearshape").tabItem { Label("设置", systemImage: "gearshape") }
        }
        .onAppear { if autoJudge { judging = true } }
        .sheet(isPresented: $showCapture) { captureSheet }
        .fullScreenCover(isPresented: $judging) { judgeDeck }
    }

    // MARK: 行动

    @ViewBuilder
    private var actionsTab: some View {
        NavigationStack {
            List {
                section("今天", Array(store.items(in: .action).prefix(1)))
                section("稍后", Array(store.items(in: .action).dropFirst(1)))
            }
            .navigationTitle("行动")
            .toolbar { root.switcherMenu(rootVariant) }
        }
    }

    @ViewBuilder
    private func section(_ name: String, _ rows: [ProtoItem]) -> some View {
        if !rows.isEmpty {
            Section(name) {
                ForEach(rows) { item in
                    HStack(spacing: 14) {
                        Circle().strokeBorder(.quaternary, lineWidth: 1.6).frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body)
                            if !item.note.isEmpty {
                                Text(item.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: 收集

    @ViewBuilder
    private var collectTab: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        judging = true
                    } label: {
                        Label("开始判断（\(store.inbox.count)）", systemImage: "arrow.right.circle.fill")
                            .frame(maxWidth: .infinity)
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.inbox.isEmpty)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
                Section("收件箱") {
                    ForEach(store.inbox) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.body)
                            if !item.note.isEmpty {
                                Text(item.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("收集")
            .toolbar { root.switcherMenu(rootVariant) }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    showCapture = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(.blue))
                        .shadow(radius: 4, y: 2)
                }
                .padding(24)
            }
        }
    }

    private var rootVariant: Binding<ProtoVariant> {
        Binding { root.variant } set: { root.variant = $0 }
    }

    private var captureSheet: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $captureTitle)
                TextField("描述", text: $captureNote, axis: .vertical)
            }
            .navigationTitle("快速收集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showCapture = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("提交") {
                        store.capture(title: captureTitle, note: captureNote)
                        captureTitle = ""
                        captureNote = ""
                        showCapture = false
                    }
                    .disabled(captureTitle.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    @State private var captureTitle = ""
    @State private var captureNote = ""

    // MARK: 判断卡组

    @ViewBuilder
    private var judgeDeck: some View {
        let queue = store.inbox
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground).ignoresSafeArea()
                if let item = queue[safe: cardIndex] {
                    VStack {
                        Spacer()
                        card(item)
                        Spacer()
                        classifier(item)
                    }
                    .padding()
                } else {
                    ContentUnavailableView("判断完成", systemImage: "checkmark.seal")
                }
            }
            .navigationTitle("判断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("跳过") { cardIndex = min(cardIndex + 1, max(queue.count - 1, 0)) }
                        .disabled(queue.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("撤回") {}.disabled(true)
                }
            }
        }
    }

    private func card(_ item: ProtoItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.title2.bold())
            if !item.note.isEmpty {
                Text(item.note).font(.body).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 20).fill(.background).shadow(color: .black.opacity(0.08), radius: 12, y: 4))
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func classifier(_ item: ProtoItem) -> some View {
        let move: (ProtoBox) -> Void = { box in
            store.classify(item, to: box)
            cardIndex = 0
        }
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                pill("行动", systemImage: "checkmark", color: .blue) { move(.action) }
                pill("项目", systemImage: "folder", color: .purple) { move(.project) }
            }
            HStack(spacing: 10) {
                pill("等待", systemImage: "clock", color: .orange) { move(.waiting) }
                pill("未来可能会", systemImage: "sparkles", color: .gray) { move(.someday) }
            }
            pill("垃圾箱", systemImage: "trash", color: .red) { move(.trash) }
        }
    }

    private func pill(_ label: String, systemImage: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .fontWeight(.medium)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }

    private func placeholder(_ name: String, _ symbol: String) -> some View {
        NavigationStack {
            ContentUnavailableView(name, systemImage: symbol)
        }
    }
}

extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
