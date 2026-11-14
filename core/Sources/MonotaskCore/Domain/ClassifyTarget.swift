/// 判断归类目标（judge.md 归类选择器 + 引导模式终点），唯一合法入口形态。
public enum ClassifyTarget: Equatable, Sendable {
    /// 延迟执行选了日期 = 带日程行动（schema.md：日程是 action 的投影，不是 kind）。
    case toAction(scheduledAt: Int? = nil)
    /// 选「项目 → 已有」：条目定义为行动（kind = action）并挂为 parentID 项目的子行动。
    case toProjectAction(projectID: String, scheduledAt: Int? = nil)
    case toWaiting
    case toSomeday
    /// 引导 Q1b「参考资料」：判断是 kind = reference 的唯一到达路径（judge.md）。
    case toReference
    /// 「项目 → 新建」/ 引导多步骤：卡片本身转为项目容器（id/title 不变，标题即项目名），
    /// 不是把卡片挂到新项目下当子行动（judge.md Gotchas）。
    case toNewProject
    case toTrash
}
