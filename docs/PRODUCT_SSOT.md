# Dynamic Story Wallpaper — 产品唯一真实源档案（Product SSOT）

> **权威状态**：本文档是 `dynamic-story-wallpaper` **最终公开形态（v1.0 Public Release）的唯一真实源（Single Source of Truth）**。  
> 仓库架构、Swift Core 引擎、`dsw` CLI、macOS SwiftUI App、Agent Skill 与对外文档均以本文档为准；任何产品范围或核心契约变更必须先更新本文档。

## 当前范围 · v0.9 开源公测候选

本节定义 v0.9 的交付边界，优先于下文的 v1.0 规划。仓库保持私有，完成本地安装、离线体验、安全复核和发布准备，不创建公开 Release，不涉及 Mac App Store。实际签名、公证、联网付费测试和桌面切换分别按授权和实测记录验收。

- 社区配方只描述创作。共享副本移除文件引用和服务配置。旧版 v1 配方仍能打开，App 与 CLI 的凭据去向由本机可信配置或用户明确选择决定，不能由配方指定。参考图限定在项目内，发送前明确展示接收方和资料类型。
- 以首张有效关键帧的像素尺寸为准。导入、付费生成前和导出时预检，准确指出冲突画面。由用户确认后等比缩放并居中裁切到统一画布，保护原件和历史。光影仍须通过对齐检查，漫画始终独立切幕。
- 在不读密钥、不调用模型的情况下，可用 CLI 预览本次生成的接收方、模型、画幅、画面和本机文件。可将经确认的计划摘要传回 CLI，分镜、接收方、参数或输入图变化时拒绝发送。
- 指定已有一幕返工时以该幕原图作为主编辑输入，包含重画母图。单次修改说明不写回分镜。批量补缺不覆盖已有画面。
- 内置一套连环画和一套光影样片。无需密钥即可在本机创建独立项目副本、审片、修改和导出。示例应标明素材来源及分发条件。
- 提供双语上手文档、MIT 源码许可证、实机演示、自动检查、私有候选 DMG 和可复验的发行步骤。安装包必须区分本机测试签名和 Apple Developer ID 公证版本。v1.0 规划中的通用 HTTP 模板等扩展不属于本轮。

---

## 1. 产品身份与顶层定位

| 维度 | 定版规范 |
| :--- | :--- |
| **仓库名** | `dynamic-story-wallpaper` |
| **macOS App 名称** | `Dynamic Story Wallpaper` |
| **CLI 命令名** | `dsw` |
| **核心引擎库名** | `DynamicStoryCore`（Swift Package，macOS 14+，Swift 6） |
| **开源协议** | MIT License |
| **核心形态** | **三位一体双栖产品**：原生 macOS SwiftUI App + Agent-Native CLI/Skill + 社区可分享的 `project.json` 配方 |
| **运行理念** | **BYOK（自带 API Key）**、纯本地原生 `ImageIO` 封装、导出后无需后台常驻的 macOS 原生 24 小时 `.heic` 动态壁纸 |

### 解决的核心问题
1. 现有开源打包工具（如 Equinox、wallpapper）只解决“把已有图片封成 `.heic`”的最后一公里，缺少从**剧情编排 → 一致性出图 → 对齐与安全区审片 → 单帧返工 → 原生 `.heic` 封装**的端到端工作台。
2. 动态壁纸长期停留在“风景日夜光影”，缺少**有角色与剧情演进的 24 小时连环画动态壁纸**。
3. 在 AI Agent 时代，创作者不仅需要好用的图形界面，还需要能让**自己的 AI Agent 读完仓库就直接自主干活**，并与人类在同一个项目目录里无缝接力。

### 三条标准使用路径（人机双栖）
- **路径 A — 普通用户（图形化创作）**：从 GitHub Releases 下载 `.dmg` 安装 `Dynamic Story Wallpaper.app`，通过向导或导入自有照片完成编排、审片、返工与 `.heic` 导出。
- **路径 B — Agent 用户（自主端到端作业）**：将本仓库或内置 Skill 交给自己的 AI Agent（Antigravity / Claude Code / Codex / Cursor 等），Agent 读取 `AGENTS.md`、`SKILL.md` 与 JSON Schema，调用 `dsw` CLI（或配合自身生图工具）完成全流程并遵守安全确认闸门。
- **路径 C — 人机接力（核心杀手锏）**：两条路径操作完全相同的本地项目文件夹。Agent 完成 90% 的编剧、出图、质检与初轮返工后，用户直接用 SwiftUI App 打开同一文件夹进行 24 小时滑块审片与最后 10% 的审美微调。

---

## 2. 项目载体与社区分享规范

### 2.1 透明普通文件夹（目录即项目）
不使用不透明的私有文档包，每个项目就是一个标准文件夹——Finder 直接可见、Git 可直接版本管理、Agent 可直接读写、SwiftUI App 直接打开：

```text
<project-dir>/
├── project.json          # 唯一项目配方（符合 schema v1，严禁含任何 API Key）
├── references/           # 可选的自有母图、角色/风格卡，以及本项目的 anchor-frame.txt 母图帧 ID
├── frames/               # 当前生效关键帧（如 k01.png, k02.png ...）
├── history/              # 单帧旧版与原始候选（按帧 ID 分目录，带时间与唯一编号）
├── previews/             # 接触表（contact-sheet.png）、安全区叠加预览、QA 可视化图
└── output/               # 导出的原生 .heic 成品，包含 h24 或 solar 排程
```

### 2.2 社区分享单元
- 最小分享单位为符合 [v1 结构](schemas/project.schema.json) 的 `project.json`。分享文件只包含分镜、设定与排程。App 和 `dsw export-recipe` 移除 `references` 和 `providers`，拒绝覆盖当前配方。标题和提示词原样保留，分享前人工检查私人信息。
- 项目读写使用相对路径。参考图和生效画面需为项目内的普通文件，支持 PNG、JPEG、WebP、HEIC，禁止符号链接、硬链接和向上跳转。帧 ID 使用字母、数字、下划线、短横线，忽略大小写后仍需唯一。每个 ID 只保留一份生效图。预览和壁纸输出使用独立路径，避免覆盖原稿。
- 旧版 `providers` 仅供读取兼容。载入时忽略服务地址，重存时省略地址。其余旧偏好不决定实际请求。`validate` 报告 `LEGACY_PROVIDER_SETTINGS`。凭据和地址迁移见[隐私说明](PRIVACY.md)。

---

## 3. 双渲染管线与核心画质工艺

两条管线均原生支持两种创作起点：
1. **AI 从零生成**：根据 `styleBible` 与选定帧的提示词生成母图（Anchor），可以从任意一幕开始。
2. **自有原图起步**：导入用户自己的照片或画作（存放于 `references/`）作为母图（Anchor）或角色设定卡，直接基于真实画面生成 24 小时动态壁纸。

App 或 CLI 首次保存关键帧时，将项目母图的帧 ID 写入 `references/anchor-frame.txt`。续画、跨进程重开与对齐 QA 均沿用该帧。生图时，用户明确指定且可用的 `references.anchorImage` 优先于项目母图。旧项目、直接复制素材的项目或母图记录已失效的项目，优先使用配方首帧，缺失时采用时间最早的已有帧。该本地记录不随纯净配方分享。

输出画布采用项目母图按 EXIF 方向显示的像素尺寸，单独的风格参考图不决定画布。已有图尺寸不符或不可读时，先替换或在 App 中复核并统一尺寸，再继续绘制和封装。生成新图尺寸不同会在 `history/<帧 ID>/` 保存原始候选，CLI 默认中止，用户可用已有候选在 App 中适配。显式接受适配后等比缩放并居中裁切。替换已有关键帧会另行归档旧图。

指定单幕重画时优先编辑当前幕原图，母图本身亦然。根据参考策略追加可用的母图、上一幕和角色参考，避免重复输入同一原图。仅在本次请求使用的修改要求不写回分镜。普通补画默认保留已有关键帧。

### 3.1 光影线（`mode: "lighting"`）
- **适用场景**：固定机位风景、室内窗景、桌面/静物的晨昼暮夜连续光影演变。
- **生成策略**：仅生成少量关键帧（通常 `4 ~ 8` 帧），在 **Linear RGB 线性光空间**进行多线程插值，补足至目标帧数（如 `24` 或 `48` 帧）；夜间平台期复用同一纯夜帧以显著控制 `.heic` 体积。
- **时间轴一致性**：预览和封装共用同一采样算法。排程优先保留关键帧原时刻，其余名额用于补帧。开启夜间静止、静止起点有对应关键帧且区间内没有其他关键帧时，保持该帧到恢复时刻，再向下一幕过渡。若夜间另有关键帧，则保留其变化。午夜续接上一幕，静态封面不改变动态播放顺序。太阳模式下的预览时刻用于编排，实际切换由系统决定。
- **智能分级对齐 QA（核心工艺）**：
  基于边缘梯度位移搜索与结构一致性检测，对比每张关键帧与母图（Anchor）的偏移量：
  - **通过（`offset ≤ 1px`）**：直接进入线性光补帧。
  - **自动微调对齐（`1px < offset ≤ 6px`，纯刚体平移且边缘结构一致）**：引擎可执行原分辨率平移微调，仅以边缘像素补齐露出的窄边带，在 QA 报告中明示记录修正量（允许通过配置或 CLI 参数关闭自动纠偏）。
  - **拦截返工（`offset > 6px` 或检测到结构变形/内容漂移）**：标红报错并阻止盲目补帧，引导用户或 Agent 触发单帧重绘，减少插值重影。边缘检查评估结构相似性，即使整体偏移为零，波浪、阴影或反光变化也可能触发拦截。

### 3.2 漫画线（`mode: "comic"`）
- **适用场景**：有角色移动、动作变化、情节推进的 24 小时连环画故事。
- **生成策略**：按分镜表生成独立关键幕（通常 `12 ~ 24` 帧）。
- **铁律**：**严格禁止像素线性混叠（零插值）**，避免移动角色产生半透明重影，直接按 24 小时时间表切幕。
- **一致性控制**：
  - `styleBible.characterGuide` 和 `styleBible.sceneGuide` 是可选文字设定，普通提示词在母图、批量绘制与返工时复用。已有 `promptOverride` 的帧沿用自定义提示词。
  - `styleBible` 统一画风、`lockedElements` 锁定固定场景元素、`safeAreaRule` 约束构图留白。
  - 每帧独立选择参考策略：`anchor`（仅参考母图，防止构图逐帧漂移）或 `anchor+prev`（同时参考母图与上一帧，保障道具与动作连续）。
  - 通过接触表预览图（Contact Sheet）结合安全区线进行全局连贯性复核。

---

## 4. 输出规格与 macOS 集成边界（精简标准版）

| 规格项 | 定版决策 |
| :--- | :--- |
| **默认画布比例** | `16:9`（同时在预览与审片工作台内置 `16:10` MacBook 内置屏裁切参考线） |
| **色彩空间** | 统一 `sRGB`（Linear RGB 补帧过程做 sRGB ↔ Linear Light LUT 精确转换，保证跨设备与原型一致） |
| **安全区参考线** | 顶部 macOS 菜单栏（含刘海区）、底部 Dock、右侧常见桌面图标区、`16:10` 裁切边界 |
| **驱动方式** | **双协议原生支持**：`apple_desktop:h24`（按 24 小时固定时间）与 `apple_desktop:solar`（随本地真实日出日落自动切换），均含浅/深色静态外观映射，实际桌面由系统接管 |
| **动态壁纸协议** | macOS 原生 `ImageIO` 编码 `.heic` + `apple_desktop:h24`（时间表 `ti`）或 `apple_desktop:solar`（太阳轨迹 `si`）XMP 二进制 Plist 元数据（均含 `ap.l` / `ap.d` 浅深色静态外观映射） |
| **导出与应用方式** | **仅导出 `.heic` 并在 Finder 中高亮显示**，配合清晰的「系统设置 → 墙纸」手动应用指引；**不调用**系统壁纸修改 API，避免 macOS 额外权限弹窗与移动/删除工作目录导致的壁纸失效问题 |

---

## 5. Agent-Native 交互面设计

为了让任意外部用户的 AI Agent 读到仓库就能独立、可靠、低成本地完成动态壁纸制作，仓库公开形态必须内置以下 4 个标准组件：

### 5.1 仓库内置 Agent 资产
1. `AGENTS.md`（仓库根目录）：面向所有外部 Agent 的第一入口，说明仓库结构、两条管线边界、核心铁律、命令速查与二次开发约定。
2. `skills/dynamic-story-wallpaper/SKILL.md`（标准跨生态 Agent Skill）：可直接安装到任意支持 Skill 的 Agent 中，固化完整制作 SOP、一致性提示词规范、安全区要求与自动 QA 返工闭环。
3. `docs/schemas/project.schema.json`：标准 JSON Schema（Draft 2020-12），让 Agent 撰写 `project.json` 时零字段幻觉。
4. `dsw` CLI：非交互、机器优先的执行引擎。

### 5.2 `dsw` CLI 机器优先契约
- 命令支持 `--json`，脚本必须同时核对进程退出码和 JSON。`auth set` 默认在终端隐藏输入密钥，支持 `--from-stdin`。`qa` 可在成功产出报告时以非零状态提醒修复。遇到失败不自动重试付费请求。
- 核心子命令集
  - `dsw init <dir> --mode <lighting|comic>` 初始化普通文件夹与模板。
  - `dsw validate <dir|project.json> --json` 检查配方并报告已有帧数。缺图不代表配方无效。`FRAME_SIZE_MISMATCH`、`UNREADABLE_FRAME` 为需先解决的图片告警。分享配方的目标帧数上限为 96，旧光影项目超出会提示体积风险。
  - `dsw auth <set|status|verify|delete> [account] [--base-url <url>]` 管理凭据。`status` 只显示来源和状态，`verify` 联网核对模型列表。限流或响应结构不明时 `allValid` 为假，返回 `AUTH_VERIFICATION_INCOMPLETE` 和分项结果。
  - `dsw storyboard <project-dir> --idea "<idea>" [--frames <N>] [--draft-only] [--json]` 可先用 `--draft-only --json` 查看 `data.draft` 与校验结果，不写入项目。省略 `--draft-only` 沿用原有写入行为。两者都会请求文字模型。
  - `dsw generate <project-dir> [--anchor-only | --frame <id> | --regenerate-all] [--json]` 默认仅补缺帧，兼容 `--skip-existing`。已有项目母图时 `--anchor-only` 跳过。指定 `--frame` 可绘制或重画单帧，整批重画需显式使用 `--regenerate-all`。替换的旧图自动归档至 `history/`。
  - `dsw generate <dir> --frame <id> --instruction "<修改要求>"` 只适用于已有图的单幕编辑。`--fit-canvas` 只允许适配新返回的图。
  - 给本次 `generate` 的完整参数附加 `--dry-run --json`，离线读取 `data.origin`、`model`、`frameIDs`、`plannedCount`、`requestedSize`、`fitCanvas`、`imageKinds`、`inputFiles` 与 `planID`。确认后用 `--expect-plan <planID>` 替换 `--dry-run`。计划或输入改变时报 `PLAN_CHANGED` 或预检错误，重新评估。为保留旧脚本行为，直接省略两项仍可发送付费请求。
  - `dsw export-recipe <dir> -o <story.json> --json` 另存可分享配方。
  - `dsw qa <project-dir> [--auto-align] [--json]`：执行分辨率检查、光影线边缘梯度位移检测与可选微平移对齐，输出逐帧 QA 报告。仅当退出码为 0 且 `data.passed` 为真时进入封装。未通过时仍可得到 `ok: true` 和退出码 2。
  - `dsw preview <project-dir> --contact-sheet [--safe-area] [--json]`：生成带时间戳与安全区参考线的网格总览图，供多模态 Agent 单次读图完成全局视觉审片。
  - `dsw pack <project-dir> [-o <path.heic>] [--json]`：执行光影线补帧或漫画线切幕封装。光影线始终执行对齐检查，`--skip-qa` 仅对漫画线生效。先在目标目录写临时文件，回读核对尺寸、帧数、静态封面和完整的 `h24` 或 `solar` 排程，再原子替换目标 `.heic`。
  - `dsw inspect <file.heic> [--json]`：读取文件内的 `apple_desktop:h24` 或 `apple_desktop:solar` 排程与帧信息，检查已有标签的条目与索引。静态图可以没有动态标签。文件检查和实际桌面切换应分别验收。

### 5.3 双通道出图支持
- **内置出图通道**：`dsw generate` 使用 Gemini 兼容接口，服务由可信的本机配置或明确的命令参数指定，每个阶段分别预演并确认接收方、模型、素材、数量与费用范围。
- **BYO-Images 外部出图通道**：若用户的 Agent 自带其他生图工具、MCP 或本地 ComfyUI，Agent 可直接将生成好的关键帧按命名约定写入 `frames/`，然后只调用 `dsw qa → dsw preview → dsw pack` 完成质检、对齐、补帧与封装。

### 5.4 Skill 强制两段式人机确认闸门（防止烧额度与跑偏）
`SKILL.md` 明确规定外部 Agent 替用户制作壁纸时必须遵守以下检查点：
1. **闸门一（分镜确认）**：先和用户对齐主题、模式（光影/漫画）、作息与 `project.json` 分镜表，**确认后再开始生图**。
2. **闸门二（母图试拍确认）**：先仅生成/确认 **1 张母图（Anchor）** 并叠加安全区参考线展示给用户；**用户确认画风、主体比例与安全区无遮挡后**，才批量生成剩余关键帧。
3. **自动质检与返工闭环**：批量出图后，Agent 自动执行 `dsw qa` 与 `dsw preview --contact-sheet --safe-area` 进行数据与视觉双自查；对偏移超标或画面崩坏的单帧，仅重绘对应单帧并对比确认。
4. **交付边界**：封装 `.heic` 并通过 `dsw inspect` 自检后，给出文件路径与 Finder 定位方式，指导用户在系统设置中应用。

> **关于 MCP Server 的明确取舍**：公开 v1.0 **不内置独立 MCP Server**。`CLI (--json) + AGENTS.md + SKILL.md + JSON Schema` 无需配置即可覆盖绝大多数具备终端能力的 Agent，且零双接口维护成本。未来若出现纯无终端 MCP 客户端强需求，再在 `DynamicStoryCore` 之上薄封装。

---

## 6. BYOK 模型生态与密钥安全模型

### 6.1 三层低耦合 Protocol 抽象
1. **`StorytellerProvider`（编剧，可选）**
   - 内置标准 **OpenAI Chat Completions 兼容协议**（配置 `Base URL + API Key + Model` 即可兼容 OpenAI、Gemini OpenAI 端点、DeepSeek、阿里云百炼、火山方舟及本地 Ollama）。
   - 输入用户想法与作息，输出严格通过 Schema 校验的 `project.json` 草案。
2. **`ImageEditProvider`（画师，核心）**
   - 统一能力：`generateAnchor(prompt, referenceImages?, size)` 与 `editFrame(anchorImage, previousImage?, prompt, size)`。
   - v1.0 计划提供 3 类适配器：
     - **Gemini Image API**（v0.9 App 和 CLI 支持多图参考及编辑）；
     - **OpenAI Images / Edit 兼容协议**（v0.9 由 App 提供）；
     - **通用 HTTP JSON 模板（Custom Webhook / ComfyUI）**（规划中），支持进阶用户零代码接入自有端点。
   - 其他厂商原生协议通过 **BYO-Images** 通道或社区 PR 扩展。
3. **`UpscalerProvider`（高清化，可选后处理）**
   - 默认 `none`（原生分辨率直出，零额外成本、零构图漂移）；预留协议支持外接超分 API 或本机 CLI（如 `realesrgan-ncnn-vulkan`）。

### 6.2 本机凭据与发送范围
- App 与 CLI 使用登录钥匙串的 `io.github.dynamic-story-wallpaper.credentials` 命名空间。仅官方 Google 和 OpenAI 生图保留旧账户，编剧和自定义服务按规范化地址绑定，官方编剧缺独立密钥时可复用同厂商官方生图密钥。第三方网关不回退到厂商密钥。远端要求 HTTPS，明文 HTTP 限回环地址。
- 官方凭据支持 `GEMINI_API_KEY`、`GOOGLE_API_KEY`、`OPENAI_API_KEY`。CLI 显式指定 `--base-url` 时，编剧可读 `DSW_STORYTELLER_API_KEY`，自定义生图地址可读 `DSW_CUSTOM_IMAGE_API_KEY`。环境变量优先于对应的钥匙串值。App 保存新密钥后验证刚保存的值，并区分实际优先生效的环境变量。
- 开启项目、导入、质检、预演、封装与回读无需联网。App 保存密钥、验证或刷新模型时请求模型列表。编剧发送创意和选定方向，生图发送该幕提示词、设置及已审查图片。图片内容若在确认后变化，停止相应请求。服务限流、凭据错误与无法确认须区分，模型列表响应本身不能证明绘制权限。
- 禁止把密钥写入配方、日志、请求网址、测试资料或仓库。反馈错误时保留可排查类别，去掉服务返回的敏感内容。使用者自行在 App 或终端输入凭据。资料范围、钥匙串迁移和清理见 [PRIVACY.md](PRIVACY.md)。

---

## 7. macOS 原生 SwiftUI App 功能规格

`Dynamic Story Wallpaper.app`（通过 `xcodegen` 管理 `.xcodeproj`，直接依赖本地 `DynamicStoryCore`）采用 **Apple 原生单舞台工作台（Single-Canvas Studio）** 信息架构，面向非技术用户提供自然通俗的中英双语交互（默认跟随系统语言，支持即时热切换）与 macOS 26/27 原生 Liquid Glass 质感：

### 7.1 AI 创作向导

- 在欢迎页、文件菜单或工作台选择「AI 创作」。输入一句创意，选择光影或漫画、幕数与切换方式。编剧模型一次给出三个文字方向，用户可以调整剧情、画风、角色和场景，也可直接请求分镜。两次编剧操作均需主动点击，可能产生文字模型费用。
- 全天分镜先作为草稿展示。可以编辑标题、时间、光线、动作与统一设定，选择任意一幕试画。取消不会改写项目。已有画面的项目将新方案另存，空项目需确认才应用草稿。角色和场景文字随配方保存，参考图仅保存在本机项目下，生图时会发给所选服务。
- 确认分镜与试画是两个操作。试画、补齐和单帧重画前显示本次画面、模型、尺寸与数量。未指定有效单价或货币代码时标明费用未知，输入每张参考单价和货币代码后按本次张数估算，实际费用以服务商为准。确认母图后才能批量补缺，未确认、取消或修改计划均不会自动触发生图。
- 画面补齐后自动执行只检查、不改图的 QA。漫画检查分辨率，光影另检查对齐。审片时可把当前幕与上一幕或母图并排查看，用户决定是否单帧返工。本次修改要求只附加在该次单帧请求中，不写入配方。角色与场景的一致性由用户目视确认。

### 7.2 原生工作台

1. **左侧画面列表（幻灯片式缩略图栏）**
   - 紧凑展示一天中的每一幕缩略图、时间点或太阳阶段、浅/深色静态封面标记、状态指示点与简短标题；支持点击或键盘上下键切换、触控板左右滑动快捷操作（左滑删除/重画，右滑设为浅/深色封面）、拖入本地照片替换单帧、快速新增与「生成剩余画面（仅补齐未生成帧，绝不重画已有底图）」入口，小窗口优先保留选择、预览与导出操作。
2. **中央唯一 16:9 主画布舞台**
   - 始终聚焦作品本身：画面尚未生成时，画布原地给出清晰的新手第一步引导（试画第一张底图或直接拖入自有照片）；后台 AI 批量绘制时采用非阻塞流光微光与悬浮液态玻璃进度胶囊（支持随时停止），绝不遮挡已画好的画面，用户可自由切换浏览已完成帧，每画完一幕实时刷新缩略图与主画布。支持将本地图片直接拖拽到画布替换当前画面。
   - 舞台上方无遮挡工具条：显示当前时刻或实时插值比例、一键开关桌面安全区与 `16:10` 裁切辅助线、一键运行画面对齐检查与自动校准，绝不遮挡壁纸顶部的刘海与菜单栏预览区。
   - 底部悬浮液态玻璃大气天色时间轴：带关键帧锚点标记与 24 小时/太阳轨迹微刻度，拖拽时跟随指针更新预览（光影模式实时平滑过渡预览，漫画模式严格零混叠硬切），并支持上一幕/下一幕步进与可调速全天循环播放。
3. **右侧上下文检查器（原生 `.inspector`，可一键折叠）**
   - **「这一张」页签**：调整当前帧的时间/太阳阶段、查看分辨率、光线与画面描述、对齐状态解读、保持一致的参考方式、单帧重绘/本地替换，以及历史候选版本缩略图一键回退与左滑删除（编辑自动防抖落盘）。
   - **「整套壁纸」页签**：切换变化方式（平滑光影渐变 / 定时切换画面）、驱动方式（按 24 小时 / 随日出日落）、过渡细腻度、浅/深色静态封面、起始底图与角色参考图导入、画风与角色场景设定、AI 创作入口。
4. **顶部工具栏、导出中心与原生 macOS 设置窗口**
   - 顶部工具栏按 macOS 26/27 Liquid Glass 规范分组（AI 创作/审片 · 刷新/打开 · 主操作导出 · 偏好设置/详情栏），不放置独立语言按钮；原生 macOS `Settings` 窗口（`⌘,`）顶部页签拆分为**「通用」**、**「编剧模型」**与**「生图模型」**三块——编剧支持 Gemini / OpenAI / DeepSeek / 阿里云百炼 / 火山方舟 / 其他（任意 OpenAI 兼容 API），生图支持 Gemini / OpenAI Images / 其他（任意 OpenAI Images 兼容网关），密钥独立保存于本机 macOS 钥匙串，保存同时自动验证连通性并实时拉取该 API 下的全部可用模型填充为原生下拉选项（支持随时刷新或手动输入兜底），配备眼睛显隐切换与红色清除。
   - 导出窗口内置实时封装进度提示、自检摘要、「在访达中查看」「打开墙纸设置」快捷入口与一键导出纯净 `project.json` 社区配方；欢迎页支持最近项目快开与项目文件夹拖入打开。

---

## 8. 最终公开形态验收清单（v1.0 Public Launch Checklist）

以下为 v1.0 正式公开目标。v0.9 候选版提供私有验证材料和[发行步骤](DISTRIBUTION.md)，仅在另行授权后才可公开。

- [ ] **代码与测试**：`DynamicStoryCore`、`dsw` CLI 与 SwiftUI App 均可独立干净构建；核心单元测试（Recipe Schema、Linear RGB 补帧、边缘对齐 QA、原生 `h24` 封装与解析）全部通过；通过 1 套真 5K/4K 光影线样板与 1 套漫画线样板实测。
- [ ] **Agent-Native 完整度**：仓库包含最新且与代码一致的 `AGENTS.md`、`skills/dynamic-story-wallpaper/SKILL.md`、`docs/schemas/project.schema.json`，并实测外部 Agent 仅凭读仓即可跑通完整流程（含两段式确认与 BYO-Images 通道）。
- [ ] **开源文档与展示**：
  - MIT `LICENSE`；
  - 中英双语文档：`README.md`（英文主页）+ `README.zh-CN.md`（中文完整版），首页并列「下载 macOS App」与「交给你的 Agent」两条 30 秒上手入口；
  - 演示 GIF（展示 24h 审片滑块与成品动态壁纸效果）；
  - 至少 **2 套官方内置配方模板**（`templates/` 下光影线 1 套 + 漫画线 1 套，纯净无密钥）。
- [ ] **发布打包**：GitHub Releases 提供 `.dmg` 安装包（包含 `Dynamic Story Wallpaper.app` 与 CLI 安装指引）以及源码构建说明。
- [ ] **安全审计**：全仓历史扫描确认零 API Key、零个人隐私路径与大体积临时产物泄漏。

---

## 9. 明确暂缓项（v1.0 Non-Goals）

以下能力明确不纳入 v1.0 公开范围，防止产品蔓延与维护失控：
- 实时天气/日程联动后台守护进程；
- 直接调用系统 API 静默修改用户 macOS 桌面壁纸；
- 多显示器按各自比例分别重构导出多份壁纸；
- PS 式画笔涂抹局部重绘（Inpainting Canvas）；
- 内置几十 MB 本地 AI 模型权重或自建云端代理/计费后端；
- 独立 MCP Server；
- Windows / Linux 图形客户端（未来若需跨平台，仅考虑在 CLI 侧增补 `.ddw` 等格式导出）。

---

## 10. 实施里程碑映射

1. **里程碑 A — Core 引擎 + Agent-Native CLI & Skill（首批 Gemini 打通）**
   - `DynamicStoryCore`：Recipe 模型与校验、Linear RGB 补帧、边缘梯度对齐 QA（含智能分级微调）、原生 `apple_desktop:h24` 封装与解析、Keychain 存储、Gemini Image API 适配器、OpenAI 兼容编剧适配器。
   - `dsw` CLI：完整非交互 `--json` 子命令（含 `preview --contact-sheet --safe-area` 与 BYO-Images 通道）。
   - Agent 资产：初版 `AGENTS.md`、`skills/dynamic-story-wallpaper/SKILL.md`、`docs/schemas/project.schema.json`。
   - 回归验收：复用已有 5K 素材验证光影线，并跑通 1 套 Gemini 实测样板。
2. **里程碑 B — macOS SwiftUI App 骨架与核心审片台**
   - 使用 `xcodegen` 建立 `Dynamic Story Wallpaper` macOS App 工程并接入 `DynamicStoryCore`。
   - 落地透明项目目录读写、Keychain 配置面板、分镜表编辑器、24h 滑块 + 安全区遮罩审片台、单帧返工历史切换与 `.heic` 导出。
3. **里程碑 C — 生态补齐与公开开源打磨（v1.0 Release）**
   - 补齐 OpenAI Images/Edit 与 Custom HTTP JSON 模板画师适配器。
   - 补齐 MIT `LICENSE`、官方双线配方模板、中英双语 `README`、演示 GIF 与 GitHub Releases `.dmg`，完成安全审计后将仓库转为 Public。
