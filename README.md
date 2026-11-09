# Apple 侧（占位）

monotask 的 Apple 生态客户端（Swift + SwiftUI，见仓库 [README](../../README.md) 技术栈与 [DECISIONS.md](../../DECISIONS.md)）未来的 Xcode 工程落位于此目录。

**给 agent 的提示**：

- 本目录只放 Apple 侧（iOS / macOS）实现，Xcode 工程开工时在此创建。
- Flutter（Windows / Android）工程在 [../flutter/](../flutter/)，两边互不相干：不要把 Flutter 的依赖、构建产物或临时文件放进本目录。
- 端间共享的数据模型与状态机以 [../../contracts/schema.md](../../contracts/schema.md) 为共同权威，Apple 侧实现（GRDB 等）须对照该契约，不要在此另立副本文档。
- 不要删除本占位文件；工程落地后可将其内容并入工程自身说明。
