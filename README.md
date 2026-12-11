# dynamic-story-wallpaper

一款 **BYOK（自带 API Key）** 的开源轻量 macOS 原生动态壁纸工作台（SwiftUI + Swift Package Core），支持：

- **光影线（Lighting Mode）**：少量关键帧 + Linear RGB 线性光自动补帧，零重影平滑过渡。
- **漫画线（Comic Mode）**：剧情编排 + 一致性分镜出图，独立切幕实现 24 小时连环画体验。
- **审片与返工**：macOS 菜单栏/Dock 安全区叠加参考、24 小时滑块预览、单帧局部重绘与对齐质检。
- **原生零耗电封装**：直接导出带 `apple_desktop:h24` 元数据的 macOS 原生 `.heic` 动态壁纸。

## 当前目录结构

- [Package.swift](Package.swift) — Swift Package 清单（macOS 14+，Swift 6，零第三方依赖，含 `DynamicStoryCore` 与 `dsw` CLI）
- `Sources/DynamicStoryCore/` — 核心引擎模块（Recipe、透明目录状态机、Linear RGB 补帧、分级对齐 QA、接触表安全区渲染、原生 `apple_desktop:h24` HEIC 封装与解析、共享 Login Keychain、Gemini 双模式 REST & OpenAI 兼容编剧）
- `Sources/DynamicStoryCLI/` — 机器优先的命令行工具 `dsw`（全命令支持 `--json`）
- `Tests/DynamicStoryCoreTests/` — Swift Testing 单元测试套件（离线无副作用）
- `App/` — macOS 原生 SwiftUI 审片与创作工作台（通过 `xcodegen` 与 [App/project.yml](App/project.yml) 生成 `.xcodeproj`）
- [AGENTS.md](AGENTS.md) — 面向外部 AI Agent 的读仓总入口
- [skills/dynamic-story-wallpaper/SKILL.md](skills/dynamic-story-wallpaper/SKILL.md) — 跨生态可安装 Agent Workflow Skill（含两段式确认与 BYO-Images 通道）
- [docs/schemas/project.schema.json](docs/schemas/project.schema.json) — `project.json` Recipe v1 标准 JSON Schema
- [docs/PRODUCT_SSOT.md](docs/PRODUCT_SSOT.md) — **产品唯一真实源档案（SSOT）**：最终公开形态的权威规范与验收标准
- [docs/MVP_ARCHITECTURE.md](docs/MVP_ARCHITECTURE.md) — 早期 MVP 架构构思与技术图谱（参考文档）
- [prototype/build_wallpaper.swift](prototype/build_wallpaper.swift) — 已实测验证的 5K Linear RGB 补帧与 `apple_desktop:h24` 原生 `.heic` 封装原型

## 快速验证

```bash
# 1. 构建并运行核心库单元测试与 CLI
swift build
swift test
swift run dsw --help

# 2. 生成并编译 macOS SwiftUI App（需要 Homebrew 安装 xcodegen）
./scripts/generate-app-project.sh
xcodebuild -project App/DynamicStoryWallpaper.xcodeproj -scheme DynamicStoryWallpaper -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```
