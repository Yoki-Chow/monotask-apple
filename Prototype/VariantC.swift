import SwiftUI

/// 变体 C：卡流专精。常驻收集条（连续收集）、全屏逐张过卡、普通/引导双模式、进度指示。
struct VariantC: View {
    let root: ProtoRoot
    var autoJudge = false
    @State private var store = ProtoStore()
    @State private var tab = 2
    @State private var judging = false
    @State private var cardIndex = 0
    @State private var quickTitle = ""

    var body: some View {
        TabView(selection: $tab) {
            actionsTab.tag(0).tabItem { Label("行动", systemImage: "checkmark.circle") }
            placeholder.tag(1).tabItem { Label("项目", systemImage: "folder") }
            collectTab.tag(2).tabItem { Label("收集", systemImage: "tray") }
            placeholder.tag(3).tabItem { Label("沉淀", systemImage: "archive") }
            placeholder.tag(4).tabItem { Label("设置", systemImage: "gearshape") }
        }
        .onAppear { if autoJudge { judging = true } }
        .fullScreenCover(isPresented: $judging) { JudgeDeck(store: store) }
    }

    private var rootVariant: Binding<ProtoVariant> {
        Binding { root.variant } set: { root.variant = $0 }
    }

    // MARK: 收集（常驻输入条 + 进度卡）

    private var collectTab: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().strokeBorder(.blue.opacity(0.15), lineWidth: 10)
                        Text("\(max(store.inbox.count, 0))")
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                    }
                    .frame(width: 110, height: 110)
                    Text("待判断").font(.headline).foregroundStyle(.secondary)
                    Button {
                        judging = true
                    } label: {
                        Label("开始判断", systemImage: "arrow.right")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(store.inbox.isEmpty)
                }
                .padding(24)
                Spacer()
                captureBar
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("收集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { root.switcherMenu(rootVariant) }
        }
    }

    private var captureBar: some View {
        HStack(spacing: 10) {
            TextField("想到什么，先记下来", text: $quickTitle)
                .textFieldStyle(.plain)
                .onSubmit {
                    guard !quickTitle.isEmpty else { return }
                    store.capture(title: quickTitle)
                    quickTitle = ""
                }
            Button {
                guard !quickTitle.isEmpty else { return }
                store.capture(title: quickTitle)
                quickTitle = ""
            } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title2)
            }
            .disabled(quickTitle.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    // MARK: 行动（今天/等待中分段）

    private var actionsTab: some View {
        NavigationStack {
            List {
                section("今天", .action)
                section("等待中", .waiting)
            }
            .navigationTitle("行动")
            .toolbar { root.switcherMenu(rootVariant) }
        }
    }

    @ViewBuilder
    private func section(_ name: String, _ box: ProtoBox) -> some View {
        let rows = store.items(in: box)
        if !rows.isEmpty {
            Section(name) {
                ForEach(rows) { item in
                    HStack(spacing: 12) {
                        Circle().strokeBorder(.blue.opacity(0.5), lineWidth: 1.6).frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                            if !item.note.isEmpty {
                                Text(item.note).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var placeholder: some View {
        NavigationStack { ContentUnavailableView("原型未覆盖", systemImage: "hammer") }
    }
}

// MARK: - 判断卡组（普通 + 引导）

struct JudgeDeck: View {
    let store: ProtoStore
    @Environment(\.dismiss) private var dismiss
    @State private var cardIndex = 0
    @State private var mode = 0
    @State private var lifo = true
    @State private var guideStep = 0

    private var queue: [ProtoItem] { store.inbox }

    var body: some View {
        NavigationStack {
            Group {
                if mode == 0 {
                    normalDeck
                } else {
                    guideDeck
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("判断")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("退出") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Picker("模式", selection: $mode) {
                        Text("普通").tag(0)
                        Text("引导").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 140)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(lifo ? "切 FIFO（最早优先）" : "切 LIFO（最新优先）") { lifo.toggle() }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
            }
        }
    }

    private func advance() { cardIndex += 1 }

    // 普通模式

    @ViewBuilder
    private var normalDeck: some View {
        let q = queue
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            if let item = q[safe: cardIndex] {
                VStack(spacing: 16) {
                    Text("\(cardIndex + 1) / \(q.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    card(item)
                    grid(item)
                    skipRow
                }
                .padding()
            } else {
                ContentUnavailableView("判断完成", systemImage: "checkmark.seal")
            }
        }
    }

    private func card(_ item: ProtoItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title).font(.title3.bold())
            if !item.note.isEmpty {
                Text(item.note).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 18).fill(.background))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
    }

    private func grid(_ item: ProtoItem) -> some View {
        let move: (ProtoBox) -> Void = { box in
            store.classify(item, to: box)
            advance()
        }
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                bigButton("行动", "checkmark", .blue) { move(.action) }
                bigButton("项目", "folder", .purple) { move(.project) }
                bigButton("等待", "clock", .orange) { move(.waiting) }
            }
            HStack(spacing: 10) {
                bigButton("未来可能会", "sparkles", .gray) { move(.someday) }
                bigButton("垃圾箱", "trash", .red) { move(.trash) }
            }
        }
    }

    private func bigButton(_ label: String, _ symbol: String, _ color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(label).font(.footnote.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(.bordered)
        .tint(color)
    }

    private var skipRow: some View {
        HStack {
            Button("撤回") {}
                .foregroundStyle(.secondary)
                .disabled(true)
            Spacer()
            Button("跳过这张") { advance() }
                .foregroundStyle(.secondary)
        }
        .font(.callout)
    }

    // 引导模式（问题链骨架）

    @ViewBuilder
    private var guideDeck: some View {
        let q = queue
        ZStack {
            Color(.systemGroupedBackground).ignoresSafeArea()
            if let item = q[safe: cardIndex] {
                VStack(spacing: 16) {
                    Text("\(cardIndex + 1) / \(q.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                    card(item)
                    guideQuestions(item)
                    skipRow
                }
                .padding()
            } else {
                ContentUnavailableView("判断完成", systemImage: "checkmark.seal")
            }
        }
    }

    @ViewBuilder
    private func guideQuestions(_ item: ProtoItem) -> some View {
        let commit: (ProtoBox) -> Void = { box in
            store.classify(item, to: box)
            guideStep = 0
            advance()
        }
        VStack(spacing: 10) {
            switch guideStep {
            case 0:
                guideQuestion("这是什么？需要采取行动吗？")
                HStack(spacing: 10) {
                    Button("需要") { guideStep = 1 }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    Button("不需要") { guideStep = 2 }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
            case 1:
                guideQuestion("需要多步骤完成吗？")
                HStack(spacing: 10) {
                    Button("需要 · 转为新项目") { commit(.project) }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    Button("单步骤") { guideStep = 3 }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
                Button("返回上一级") { guideStep = 0 }.font(.footnote)
            case 2:
                guideQuestion("需要归入什么？")
                HStack(spacing: 10) {
                    Button("未来可能会") { commit(.someday) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Button("参考资料") { commit(.reference) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Button("垃圾箱") { commit(.trash) }.buttonStyle(.bordered).tint(.red).frame(maxWidth: .infinity)
                }
                Button("返回上一级") { guideStep = 0 }.font(.footnote)
            default:
                guideQuestion("接下来该？")
                HStack(spacing: 10) {
                    Button("立即执行") { guideStep = 4 }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    Button("延迟执行") { guideStep = 5 }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                    Button("指派他人") { commit(.waiting) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
                Button("返回上一级") { guideStep = 0 }.font(.footnote)
            }
        }
    }

    private func guideQuestion(_ text: String) -> some View {
        Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
    }
}
