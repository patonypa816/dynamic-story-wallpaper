# dynamic-story-wallpaper

一款 **BYOK（自带 API Key）** 的开源轻量 macOS 原生动态壁纸工作台（SwiftUI + Swift Package Core），支持：

- **光影线（Lighting Mode）**：少量关键帧 + Linear RGB 线性光自动补帧，零重影平滑过渡。
- **漫画线（Comic Mode）**：剧情编排 + 一致性分镜出图，独立切幕实现 24 小时连环画体验。
- **审片与返工**：macOS 菜单栏/Dock 安全区叠加参考、24 小时滑块预览、单帧局部重绘与对齐质检。
- **原生零耗电封装**：直接导出带 `apple_desktop:h24` 元数据的 macOS 原生 `.heic` 动态壁纸。

## 当前目录结构

- [Package.swift](Package.swift) — Swift Package 清单（macOS 14+，包含 `DynamicStoryCore` 与 `dsw` CLI）
- `Sources/DynamicStoryCore/` — 核心引擎模块（Recipe、BYOK Providers、QA、双管线渲染、原生 HEIC 封装）
- `Sources/DynamicStoryCLI/` — 命令行入口（`dsw`）
- `Tests/DynamicStoryCoreTests/` — 核心引擎单元测试
- [docs/PRODUCT_SSOT.md](docs/PRODUCT_SSOT.md) — **产品唯一真实源档案（SSOT）**：最终公开形态的权威规范与验收标准
- [docs/MVP_ARCHITECTURE.md](docs/MVP_ARCHITECTURE.md) — 早期 MVP 架构构思与技术图谱（参考文档）
- [prototype/build_wallpaper.swift](prototype/build_wallpaper.swift) — 已实测验证的 5K Linear RGB 补帧与 `apple_desktop:h24` 原生 `.heic` 封装原型

## 快速验证

```bash
swift build
swift test
swift run dsw --version
```
