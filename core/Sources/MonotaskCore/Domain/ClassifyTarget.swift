/// 判断归类五选目标（judge.md 归类选择器）。
public enum ClassifyTarget: Equatable, Sendable {
    case toAction
    case toProjectAction(projectID: String)
    case toWaiting
    case toSomeday
    case toTrash
}
