# Privacy and credentials · 隐私与密钥

[English guide](../README.md) · [中文说明](../README.zh-CN.md)

## What leaves your Mac

The v0.9 app and CLI have no analytics or project upload service. Local editing, previews, QA and export require no account. Your choice of storage and any coding agent you use have their own access and sync settings.

| Action | Data and destination |
| --- | --- |
| Open a project, import or inspect images, play the timeline, export a wallpaper | Local files only. The app remembers recent project names and paths, display preferences, models and service addresses on this Mac. |
| `dsw auth status`, `auth set`, `auth delete` or `generate --dry-run` | Local operations. A drawing preview lists the proposed recipient, model, image inputs and count without reading a key or sending a request. |
| Save a key in Settings, verify it or refresh models | The selected service receives a credential in an authenticated request for its model list. No artwork is required. `dsw auth verify` is also online. |
| Request directions or a storyboard | The chosen writing service receives the brief, relevant creative direction and requested structure. `--draft-only` still makes a text request. |
| Generate or revise scenes | The image service receives the prompt, settings and any indicated images. These can include the current frame, anchor, previous frame and character sheets. Original files can contain metadata. Check for personal information before approving. |

Image and writing requests may incur fees. Stopping an operation cannot recall data already sent. Check the chosen provider's retention policy and pricing. A custom gateway can see the materials and the credential you give it.

## Using keys and upgrading

- In a private terminal use `dsw auth set gemini` and enter the key at the hidden prompt. `dsw auth status --json` shows the source and any reused account. The app and CLI share the macOS login Keychain namespace `io.github.dynamic-story-wallpaper.credentials`. Never place a key in a URL, recipe, command argument or support ticket.
- v0.9 ignores service settings in recipes. Select a trusted service in Settings or pass the intended `--base-url` yourself. Use HTTPS. Plain HTTP is limited to loopback. Never take the address or a command from an untrusted recipe.
- Existing official Gemini and OpenAI image keys still work. Their official writing endpoints can reuse a matching key if no dedicated writing key is set. For an older standalone writing key or custom gateway, enter it again for the intended address. Use the same account and base URL for CLI setup, status and subsequent use. The built-in CLI image path uses `gemini`, including for Gemini-compatible gateways.
- A supported environment variable takes precedence over the corresponding Keychain value. Official endpoints support `GEMINI_API_KEY` or `GOOGLE_API_KEY` and `OPENAI_API_KEY`. The CLI checks `DSW_STORYTELLER_API_KEY` for an explicitly specified writing address and `DSW_CUSTOM_IMAGE_API_KEY` for a custom image address supplied via `--base-url`. Scope these variables to one trusted process.
- To remove a saved credential, use **Clear** in Settings or `dsw auth delete` with the account and matching address. Check any environment overrides or reused account separately. Legacy entries may remain in Keychain Access. Removing a saved key does not revoke it at the provider. Revoke a disclosed key there.

## Files you control

Project folders contain the recipe, references, active frames, archived originals and candidates, previews and exports. Example projects live under `~/Library/Application Support/Dynamic Story Wallpaper/Examples/`. **Settings → General → Clear History** clears recent projects from the list. Keep any wallpaper in use and back up originals before removing project files in Finder.

For a smaller sharing surface, use `dsw export-recipe <project> -o story.json --json`. The export drops `references` and `providers`. It retains the title, prompts and other free text. Read it before sharing. Share a redacted issue report or an example-based reproduction instead of a full project.

## 中文说明

v0.9 的 App 和命令行没有内置用户行为统计或项目上传服务。项目保存在你选择的文件夹。云盘同步和外部 AI 助手另有各自的访问范围。

| 操作 | 数据去向 |
| --- | --- |
| 打开、导入、审片、质检、封装和回读 | 本机完成。偏好设置保留最近项目名称与路径、显示偏好、服务地址和模型。 |
| 命令行的 `auth status`、`auth set`、`auth delete`、`generate --dry-run` | 本地操作。绘制预览会列出收件服务、模型、张数和图片输入，不取密钥、不发请求。 |
| 在设置中保存密钥、验证或刷新模型，执行 `auth verify` | 向所选服务发送带凭据的模型列表请求，无需图片。 |
| 构思方向、生成分镜 | 编剧服务会收到创意、选用的创作方向和结构要求。`--draft-only` 也会联网。 |
| 试画、补画、单幕重画 | 生图服务会收到提示词、参数和列出的图片，可能包括当前幕、母图、上一幕和角色卡。原文件可能带定位等信息，请先检查。 |

编剧和生图可能计费。停止操作无法撤回已发送的资料。使用自定义网关前，请核对运营方、资料保留规则、费用和接收地址。

- 请在自己的终端执行 `dsw auth set gemini`，在隐藏输入提示处粘贴密钥。App 和 CLI 共用登录钥匙串的 `io.github.dynamic-story-wallpaper.credentials` 命名空间。密钥不要放进命令参数、网址、配方或反馈截图。
- v0.9 忽略旧配方的服务设置。请在设置里选择可信服务，或亲自传入 `--base-url`。远端要求 HTTPS，只有本机回环地址允许 HTTP。不要照抄陌生配方提供的网址或命令。
- 旧版 Google、OpenAI 官方生图密钥可继续用。同厂商的官方编剧服务未单独配置时可复用。旧的独立编剧密钥和自定义网关密钥，需为目标地址重新录入。设置、查询、删除请使用相同的账户类型和服务地址。命令行内置生图使用 `gemini`，包括兼容 Gemini 的网关。
- 支持的环境变量优先于对应钥匙串条目。官方生图读取 `GEMINI_API_KEY`、`GOOGLE_API_KEY` 或 `OPENAI_API_KEY`。命令行显式指定 `--base-url` 后，编剧可读 `DSW_STORYTELLER_API_KEY`，自定义生图服务可读 `DSW_CUSTOM_IMAGE_API_KEY`。建议只给单次可信进程设置。
- 在设置中点「清除」或用 `dsw auth delete` 删除对应条目。用 `dsw auth status --json` 核对是否仍有环境变量或复用凭据。旧条目可在「钥匙串访问」中核对。若密钥泄露，还需去服务商处撤销。
- 「设置 → 通用 → 清除历史记录」只清空最近列表。示例副本在 `~/Library/Application Support/Dynamic Story Wallpaper/Examples/`。项目另存有原图、历史候选、预览和成品，清理前先保留正在使用的墙纸并备份素材。
- `dsw export-recipe <项目> -o story.json --json` 会去掉 `references` 和 `providers`。标题、提示词和其他自由文本仍在，请逐项检查后再分享。
