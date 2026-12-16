# 动态叙事壁纸

[English](README.md) · macOS 14 及以上 · Apple 芯片和 Intel · [MIT](LICENSE)

把自己的照片或插画做成会随时间变化的 Mac 桌面。可以让八幕橘猫故事按时切换，也可以把晨、昼、暮、夜四幅画补成 24 帧光影变化。导出原生 `.heic` 并在系统里设为墙纸后，就能退出应用。

![橘猫从早晨伸懒腰到月下入睡，时间轴同步推进](docs/media/preview.gif)

*演示录自应用内的加速预览。实际桌面切换由 macOS 控制。*

## 先试用 v0.9 候选版

当前仓库保持私有，尚无公开下载。文件名带 `local-test` 的 DMG 使用临时签名，仅供构建所在的 Mac 测试。正式分发需要单独签名和公证，见[发行说明](docs/DISTRIBUTION.md)。

| 使用 Mac 应用 | 交给你的 AI 助手 |
| --- | --- |
| [从源码构建](#从源码构建)或打开本机测试版。点「橘猫窗边的一天」，按 **⌥⌘P** 播放，再按 **⌘E** 导出。全程无需密钥。 | 让助手读取[工作流程](skills/dynamic-story-wallpaper/SKILL.md)。可以直接说「复制五行示例到新文件夹，本地质检，导出跟随日出日落的 HEIC 并回读检查。保留原图，不改我的桌面。」 |

点击示例会在 `~/Library/Application Support/Dynamic Story Wallpaper/Examples/` 创建独立副本。按 **⇧⌘R** 可在访达中查看，再点同一示例会创建新副本。

| 示例 | 原料 | 切换方式 |
| --- | --- | --- |
| [橘猫窗边的一天](templates/window-cat) | 8 幕插画，2560 × 1440 | 分时切幕，画面之间不叠化 |
| [五行晨昼暮夜](templates/five-elements) | 4 幅对齐的画，2560 × 1440 | 在线性光空间补到 24 帧，随日出日落变化 |

## 用自己的图片制作

1. 在主页点「用自己的图片新建」。人物、动物、动作有变化时选「连环画」。固定机位、只改变环境光时选「光影渐变」。选好模式后，指定一个新文件夹。
2. 将图片拖到各幕，调整时间和浅色、深色封面。第一张保存的画面确定画布。尺寸不同时，先看等比缩放和居中裁切的预览，再决定是否导入。已有项目可在「导出」页统一尺寸，原版本留在 `history/`。
3. 拖动时间轴，按 **⇧⌘G** 开关桌面安全区。用「审片」对照上一幕或母图，检查构图和角色。海浪、云影和强反光也可能让光影质检不通过。自动校准只适合小幅整体平移。
4. 点「导出壁纸」。文件验证通过后，点「在访达中查看」，将成品放在长期保留的位置。打开 **系统设置 → 墙纸**，添加这份 `.heic`，如有选项请选择「动态」。应用不会自行改动桌面。

文件回读核对的是图像帧数、尺寸、排程和封面索引。实际切换请在桌面上另行确认。太阳模式中的时间用于编排和预览，实际切换时刻取决于系统。

## 在终端离线试用

在仓库根目录执行下面的命令。它会把中文连环画复制到新目录，所有结果留在该副本中。

```bash
(
  set -e
  swift build
  dsw="$PWD/.build/debug/dsw"
  project="$(mktemp -d "$HOME/DSW-Example.XXXXXXXX")"
  cp templates/window-cat/project.json "$project/project.json"
  cp -R templates/window-cat/frames "$project/frames"
  "$dsw" validate "$project" --json
  "$dsw" qa "$project" --json
  "$dsw" preview "$project" --contact-sheet --safe-area --json
  "$dsw" pack "$project" -o "$project/output/window-cat.heic" --json
  "$dsw" inspect "$project/output/window-cat.heic" --json
)
```

后文中的 `dsw` 如果尚未安装到命令搜索路径，请在仓库根目录用 `./.build/debug/dsw` 代替。

`validate` 报告配方是否有效、已有帧数和图片尺寸等告警。缺图时它仍可能通过。`qa` 在成功生成报告但画面未过关时返回退出码 2。只有退出码为 0 且 `data.passed` 为真时才继续封装。按时钟切换的壁纸可能多出一个午夜排程项，用于延续上一幕。

## 可选的 AI 创作

在「设置」里分别选择编剧与生图服务。编剧兼容 OpenAI Chat Completions 协议，应用内绘制支持 Gemini 和 OpenAI 兼容图片接口。命令行内置绘制使用 Gemini，也能直接装入已有图片。

- 输入一句创意，可先看三个文字方向，也可直接生成分镜。调整后先试画一幕，检查构图和留白，确认母图后再补缺。
- 重画已有一幕时，以该幕原图为第一张编辑输入，可附加一次性修改要求。旧版留在历史里，分镜文字保持原样。
- 确认前核对接收方、模型、尺寸和图片清单。服务商可能对输入、输出分别收费。应用内估算依据自己填写的单价，取消任务也无法撤回已发出的请求。
- 在刚才的副本中，用 `dsw generate <项目目录> --frame k04 --dry-run --json` 离线预演单张重画。真正要画时，核对并确认计划，保留其他选项，将 `--dry-run` 换成 `--expect-plan <planID>` 再执行。输入改变会被拦截。若省略这两个参数，可能直接发出付费请求。详见[工作流程](skills/dynamic-story-wallpaper/SKILL.md)。

## 隐私、升级与分享

打开、修改、预览、质检和导出本地项目均可离线完成。应用里保存密钥时会联网验证。也可以在本人终端使用 `dsw auth set gemini` 写入钥匙串，`dsw auth status --json` 只看本机配置。不要把密钥放进项目、聊天、日志或反馈截图。

v0.9 忽略旧配方中的服务地址。旧版独立编剧密钥和自定义网关密钥需要按地址重新保存。Google 与 OpenAI 官方编剧接口可复用同厂商的官方生图密钥。详见[隐私与密钥迁移](docs/PRIVACY.md)。

分享文字配方可用 `dsw export-recipe <项目目录> -o story.json --json`。导出会去掉图片路径和服务配置。分镜及自定义提示词仍会保留，分享前请检查私人信息。项目文件夹还包含历史图片和原始素材，请谨慎分享。

## 从源码构建

Swift 核心与命令行需要 Swift 6，未引入第三方 Swift 软件包。构建应用需要含 macOS 26 SDK 或更新版本的 Xcode，以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。运行应用的系统要求仍为 macOS 14 及以上。

```bash
swift build
swift test
./scripts/check-samples.sh
./scripts/generate-app-project.sh
open App/DynamicStoryWallpaper.xcodeproj
```

在 Xcode 中选择 **My Mac**，运行 **DynamicStoryWallpaper**。样片检查使用 `jq`。要从 Git 工作副本打包，在仓库根目录执行 `./scripts/package-dmg.sh --output-dir "$PWD/output/beta-local" --with-cli`，请选择未使用的输出目录。盘内命令行工具位于 `CLI/dsw`。

## 反馈与许可

反馈时请提供 macOS 版本、芯片、应用或命令行版本、使用的示例以及最短复现步骤。桌面切换问题请注明切换方式和系统是否选择了「动态」。请勿附上私人项目、带签名的链接或密钥。

[参与贡献](CONTRIBUTING.md) · [产品规范](docs/PRODUCT_SSOT.md) · [配方格式](docs/schemas/project.schema.json) · [MIT 许可证](LICENSE) · [示例授权](templates/NOTICE.md)
