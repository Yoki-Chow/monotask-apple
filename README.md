# Apple 侧（占位）

monotask 的 Apple 生态客户端（Swift + SwiftUI，见仓库 [README](../../README.md) 技术栈与 [DECISIONS.md](../../DECISIONS.md)）未来的 Xcode 工程落位于此目录。

**给 agent 的提示**：

- 本目录只放 Apple 侧（iOS / macOS）实现，Xcode 工程开工时在此创建。
- Flutter（Windows / Android）工程在 [../flutter/](../flutter/)，两边互不相干：不要把 Flutter 的依赖、构建产物或临时文件放进本目录。
- 端间共享的数据模型与状态机以 [../../contracts/schema.md](../../contracts/schema.md) 为共同权威，Apple 侧实现（GRDB 等）须对照该契约，不要在此另立副本文档。
- 不要删除本占位文件；工程落地后可将其内容并入工程自身说明。

## 构建与验证（Mac）

Windows 开发机只维护 `project.yml` 与 `MonotaskApp/` 下的纯文本源码；`Monotask.xcodeproj/`、`Support/Info.plist` 等全部由 xcodegen 生成、不入库，Mac 端按下述步骤重建。

### 前置

- Xcode 27 及以上（含 iOS 27 SDK），并已选中 Command Line Tools：`sudo xcode-select -s /Applications/Xcode.app`。
- XcodeGen：`brew install xcodegen`。

### 命令序列

在 `app/apple/` 目录下执行：

```sh
xcodegen generate
```

期望输出包含 `Created project`（生成 `Monotask.xcodeproj`）。

```sh
swift test --package-path core
```

期望全部测试通过。首次运行需联网拉取 GRDB；`core/Package.resolved` 生成后纳入版本管理（它不在忽略清单内）。

```sh
xcodebuild -project Monotask.xcodeproj -scheme Monotask -destination 'generic/platform=iOS Simulator' build
```

期望输出 `BUILD SUCCEEDED`。

### 手动验收

用 Xcode 打开 `Monotask.xcodeproj`，选任一 iOS 模拟器 Cmd+R 运行：

1. 底部五个 Tab 依次为：行动、项目、收集、沉淀、设置。
2. 启动后默认落在「收集」。
3. 「设置」页展示一行 `deviceId: <设备ID>`。

拆分冒烟：本行由 PR chore/1-pipeline-smoke 加入，验证 git-flow 与必需检查。
