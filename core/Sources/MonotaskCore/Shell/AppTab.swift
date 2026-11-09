public enum AppTab: String, CaseIterable, Sendable, Identifiable {
    case actions, projects, collect, boxes, settings

    public var id: String { rawValue }

    public static let defaultSelection: AppTab = .collect
}
