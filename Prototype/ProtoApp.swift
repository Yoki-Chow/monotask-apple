import SwiftUI

enum ProtoVariant: String, CaseIterable {
    case a = "A"
    case b = "B"
    case c = "C"

    var label: String {
        switch self {
        case .a: "A · Things 轻"
        case .b: "B · OmniFocus 密"
        case .c: "C · 卡流专精"
        }
    }
}

@main
struct MonotaskPrototype: App {
    @State private var variant: ProtoVariant
    @State private var openJudgeOnLaunch: Bool

    init() {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-protoVariant"), i + 1 < args.count,
           let v = ProtoVariant(rawValue: args[i + 1].uppercased()) {
            variant = v
        } else {
            variant = .a
        }
        openJudgeOnLaunch = args.contains("-protoScreen") && args.contains("judge")
    }

    var body: some Scene {
        WindowGroup {
            ProtoRoot(variant: $variant, openJudgeOnLaunch: openJudgeOnLaunch)
        }
    }
}

struct ProtoRoot: View {
    @Binding var variant: ProtoVariant
    let openJudgeOnLaunch: Bool

    var body: some View {
        switch variant {
        case .a: VariantA(root: self, autoJudge: openJudgeOnLaunch)
        case .b: VariantB(root: self, autoJudge: openJudgeOnLaunch)
        case .c: VariantC(root: self, autoJudge: openJudgeOnLaunch)
        }
    }

    func switcherMenu(_ binding: Binding<ProtoVariant>) -> some View {
        Menu {
            ForEach(ProtoVariant.allCases, id: \.self) { v in
                Button(v.label) { binding.wrappedValue = v }
            }
        } label: {
            Image(systemName: "square.2.layers.3d")
        }
    }
}
