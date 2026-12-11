# macOS 叙事与光影动态壁纸工作台 — MVP 架构与实施蓝图

> [!NOTE]
> **文档状态**：本文档为早期 MVP 构思草案（保留作架构演进参考）。最终公开形态的权威规范请以唯一真实源档案 [PRODUCT_SSOT.md](PRODUCT_SSOT.md) 为准。

> 定位：一款 **BYOK（自带 API Key）** 的开源轻量 macOS 原生应用与核心引擎。让创作者和普通用户只需接入自己的大语言模型与生图/编辑模型 API，就能通过「剧情编排 → 一致性出图 → 审片返工 → 原生 `.heic` 封装」制作零后台、零耗电的 24 小时动态壁纸。

---

## 1. 产品定位与 MVP 边界

### 解决什么问题
- 现有开源工具（如 `Equinox`、`wallpapper`）只解决了“把已有图片打包成 `.heic`”的最后一公里；
- 社区动态壁纸 95% 停留在风景日夜光影，缺少**有情节演进的 24 小时连环画壁纸**与**从剧本到 5K 原生 `.heic` 的端到端工作流**。

### MVP 要做 vs. 暂不做

| 范围 | MVP（v0.1）包含 | 明确暂缓（v0.2+） |
| :--- | :--- | :--- |
| **两条渲染线** | **光影线**（4~8 关键帧 + Linear RGB 补帧至 24/48 帧）<br>**漫画线**（12~24 独立分镜帧，不做像素混叠） | 视频模型抽帧、实时动态视频桌面 |
| **驱动协议** | 原生 `apple_desktop:h24`（24 小时作息自定义）+ 浅/深色静态外观映射 | `solar` 太阳高度角计算器、实时天气/日程联动后台守护进程 |
| **模型接入** | BYOK：OpenAI 兼容 LLM（编剧） + 2~3 个主流生图/编辑 API（画师） + 可选高清化接口 | 自建云端代理/计费系统、内嵌几十 MB 本地模型权重 |
| **审片工作台** | 24h 时间轴快进预览、安全区遮罩（菜单栏/Dock/图标）、单帧重绘、光影线对齐检测 | 多图层 PS 式局部涂抹重绘（Inpainting 画笔） |
| **分发形态** | 原生 macOS SwiftUI App + 共享底层 Swift Package / CLI | Windows/Linux 图形客户端（未来可顺手加 `.ddw` 导出） |

---

## 2. 总体模块化架构

采用 **核心引擎与 UI 分离** 的 Swift Package 结构：极客可直接跑 CLI 复现社区配方，普通用户直接双击 `.app` 使用，且完全复用 macOS 原生 `ImageIO` / `CoreGraphics`，零第三方运行时依赖，安装包仅数 MB。

```mermaid
flowchart TB
    subgraph UI["macOS 原生 App (SwiftUI)"]
        W1["配方与作息设置<br/>(光影线 / 漫画线)"]
        W2["分镜表编辑器<br/>(LLM 自动生成 / 手动微调)"]
        W3["审片工作台<br/>(24h 滑块 / 安全区遮罩 / 单帧返工)"]
        W4["导出与一键应用<br/>(HEIC 导出 / Finder 定位)"]
    end

    subgraph Core["DynamicStoryCore (Swift Package)"]
        C1["Recipe Schema<br/>(project.json 读写与校验)"]
        C2["BYOK Provider Layer<br/>(Storyteller / ImageEditor / Upscaler)"]
        C3["QA Engine<br/>(像素对齐检测 / 尺寸与色域校验)"]
        C4["Dual Pipeline<br/>(Linear RGB 补帧 / 独立切幕)"]
        C5["Native HEIC Packer<br/>(ImageIO + apple_desktop:h24)"]
    end

    subgraph Storage["本地安全与存储"]
        S1["macOS Keychain<br/>(API Keys，绝不落明文配置)"]
        S2["项目工作区目录<br/>(project.json + frames/ + output.heic)"]
    end

    UI --> Core
    CLI["CLI 入口 (可选脚本化)"] --> Core
    C2 -.读取凭据.-> S1
    C1 <--> S2
    C5 --> S2
```

---

## 3. 核心设计细化

### 3.1 社区可分享的配方规范（`project.json`）
用户无需分发几十 MB 的成品壁纸，在 GitHub 上只需分享几 KB 的 `project.json`（不含 API Key），别人填入自己的 Key 就能复现或二创：

```json
{
  "schemaVersion": 1,
  "title": "窗边小猫的 24 小时",
  "mode": "comic",
  "schedule": {
    "nightRange": { "start": "20:00", "end": "08:00" },
    "targetFrameCount": 24,
    "lightAppearanceFrame": "13:30",
    "darkAppearanceFrame": "20:00"
  },
  "canvas": {
    "aspectRatio": "16:9",
    "safeAreaPreset": "macos-standard",
    "anchorStrategy": "anchor_and_previous"
  },
  "styleBible": {
    "artStyle": "温暖日系水彩插画，细腻纸张纹理",
    "lockedElements": ["木质窗框位置固定", "室内机位与透视固定", "橘猫外貌特征固定"],
    "safeAreaRule": "主体角色与核心道具位于画面中央偏下 60% 安全区域，顶部 10% 与底部 12% 留白以避开菜单栏和 Dock"
  },
  "keyframes": [
    { "id": "k01", "time": "08:00", "light": "清晨斜射暖光", "action": "橘猫在窗台伸懒腰打哈欠", "reference": "anchor" },
    { "id": "k02", "time": "10:00", "light": "明亮上午阳光", "action": "橘猫趴在阳光里舔毛", "reference": "anchor+prev" }
  ]
}
```

### 3.2 双管线渲染规则
- **光影线（`mode: "lighting"`）**
  - 仅调用生图 API 生成少量关键帧（如 `4 ~ 8` 帧，例如晨/昼/暮/夜）。
  - 自动执行**边缘位移对齐检测**（复用实测有效的边缘梯度搜索）：若某帧相对母图偏移超过阈值（如 `> 2px`），在审片台标红警告，防止补帧重影。
  - 在 **Linear RGB 线性光空间**做平滑插值，补足至目标帧数（如 24 或 48 帧），夜间平台期复用同一纯夜帧以节省体积。
- **漫画线（`mode: "comic"`）**
  - 按分镜表生成独立关键幕（如 `12 ~ 24` 帧）。
  - **禁止像素线性混合**（避免移动角色出现半透明重影），直接按时间表切幕。
  - 支持每帧选择参考策略：`anchor`（以母图锁构图防漂移）或 `anchor+prev`（同时参考母图和上一幕，让剧情道具连续）。

### 3.3 BYOK 模型适配层（低耦合，方便社区提 PR）
全部通过轻量 Protocol 抽象，API Key 统一存放在 **macOS Keychain**，仅在请求时注入 Header：

1. **`StorytellerProvider`（编剧，可选）**
   - 默认支持标准 **OpenAI Chat Completions 兼容协议**（填 `Base URL + API Key + Model` 即可兼容 OpenAI / Gemini OpenAI 端点 / DeepSeek / 阿里云百炼 / 火山方舟 / 本地 Ollama）。
   - 负责把用户的简短想法 + 作息时间输出为严格符合 `project.json` Schema 的分镜表。
2. **`ImageEditProvider`（画师，核心）**
   - 核心能力：`generateAnchor(prompt, size)` + `editFrame(anchorImage, prevImage?, prompt, size)`。
   - 第一批内置推荐适配器：
     - **Gemini Image API**（天然支持多图参考 + 高一致性编辑 + 2K/4K 高清输出）
     - **OpenAI Images / Edit 兼容协议**
     - **通用 HTTP JSON 模板（Custom Webhook / ComfyUI）**，供进阶用户零代码接入任意自有接口。
3. **`UpscalerProvider`（高清化，可选后处理）**
   - 默认 `none`：直接使用生图 API 原生最高分辨率直出，保持零额外成本与绝对零构图漂移。
   - 可选接入：外部纯超分 API（如 Replicate / Fal）或用户本机已有 CLI 工具路径（如 `realesrgan-ncnn-vulkan`）。

### 3.4 审片与返工工作台（核心差异化体验）
- **安全区实时叠加层**：可一键切换透明参考线，标注 macOS 顶部菜单栏（含刘海区）、底部 Dock、右侧桌面图标常见占位，以及 `16:10` MacBook 内置屏裁切边界。
- **24 小时时间轴拖动条**：支持鼠标拖动或自动快进播放（例如 6 秒走完 24 小时），同步显示当前模拟时钟（如 `18:30`），直观检查节奏与连贯性。
- **单帧局部返工**：点击任意一帧可直接修改该帧提示词、切换参考图（仅母图 / 母图+上一帧）并单独重绘，保留历史候选版本方便对比回退。

---

## 4. 分阶段实施路线

### Phase 1 — Core 引擎 + 跑通首批样板（最快出成果）
1. 初始化独立 Swift Package 仓库（含 `DynamicStoryCore` 与 `CLI`）。
2. 将我们已验证的 **Linear RGB 补帧 + 边缘对齐检测 + 原生 `apple_desktop:h24` 封装** 沉淀为 `Core` 模块（自带单元测试）。
3. 实现 `project.json` 配方解析 + 1 个编剧适配器（OpenAI 兼容）+ 1 个画师适配器（优先对接你当前常用的生图 API）。
4. 端到端跑通 **1 套光影线样板 + 1 套漫画线样板**（真 4K/5K 原生 `.heic`），亲自上机验证效果。

### Phase 2 — 原生 SwiftUI 审片与生成工作台（MVP 发布版）
1. 搭建轻量 macOS SwiftUI 应用：配置页（Keychain 存 Key）、分镜编排页、审片工作台（安全区遮罩 + 24h 滑块 + 单帧重绘）、一键导出 `.heic`。
2. 补齐第二个主流画师适配器 + 通用自定义 HTTP 模板，方便开源社区接入其他模型。

### Phase 3 — 开源发布打磨
1. 补齐中英文 `README`、演示 GIF、2~3 份内置开源配方模板（光影线 + 漫画线各至少 1 份）。
2. 打包签名的 `.dmg` Release，发布至 GitHub。

---

## 5. 开工前需要你拍板的 3 个小问题
1. **新项目存放位置与名字**：这个软件仓库不要放在 `Desktop/Servers`（运维目录）下，你习惯放在哪里（例如 `~/Projects/` 或 `~/Desktop/`）？有没有心仪的开源项目名（英文代号，如 `DayReel` / `ChronoCanvas` / `StoryWall` 等，或先用临时名）？
2. **第一批优先对接的生图 API**：Phase 1 先打通你手头现在就能实测的生图/编辑 API（例如 Gemini、OpenAI、火山即梦、阿里云百炼还是其他）？
3. **推进节奏**：先按 **Phase 1（搭好仓库结构 + Core 引擎 + 跑通第一套连环画样板）** 快速验证，还是直接把 **Phase 1 + Phase 2 的 SwiftUI 骨架** 一次搭起来？
