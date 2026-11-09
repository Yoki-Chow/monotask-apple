/// 判断归类五选目标（judge.md 归类选择器）。
public enum ClassifyTarget: Equatable, Sendable {
    case toAction
    /// 条目变为 action 并挂为 projectID 的子行动。
    case toProjectAction(projectID: String)
    case toWaiting
    case toSomeday
    case toTrash
}
