# macOS 发行与验收

v0.9 候选版使用 macOS 14 或更高版本。App 版本为 0.9.0（构建号 1），独立 CLI 版本为 0.9.0-beta.1。安装包中的 App 和可选 `dsw` 均面向 Apple 芯片和 Intel Mac。

## 构建本机测试包

构建需要带 macOS 26 SDK 或更新版本的 Xcode，以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。在 Git 仓库根目录执行以下命令。省略 `--with-cli` 时只打包 App。

```bash
./scripts/package-dmg.sh --output-dir "$PWD/output/beta-local" --with-cli
cd output/beta-local
shasum -a 256 -c Dynamic-Story-Wallpaper-0.9.0-macOS-universal-local-test.dmg.sha256
```

脚本从 Git 已跟踪的构建文件和资源读取当前工作区内容，在独立临时目录生成 Xcode 工程并构建 Release 版本。新增源码或资源须先由 Git 跟踪。脚本检查两种架构、代码签名和磁盘映像完整性，再以只读方式挂载映像并复验盘内程序。DMG 自带「应用程序」快捷方式、中英文安装说明，以及源码许可和样例素材说明。打包后只读挂载，逐字节对照两套样片与授权文件。包含 CLI 时还会直接从盘内检查两套配方。不同 Xcode 版本、签名与镜像元数据可能产生不同字节，校验和对应当次产物。

带 `local-test` 的 DMG 使用 ad hoc 签名，供构建所在的 Mac 安装测试。用 Finder 打开 DMG，将 App 拖入「应用程序」，再从「应用程序」打开。若保留已有 App，请在 Finder 中保留两个副本。可选 CLI 位于 DMG 的 `CLI/dsw`，可复制到自己管理的命令目录，运行 `dsw --version` 验证。已有项目无需迁移，使用 App 的内置示例创建独立项目来验收。

## Developer ID 签名和公证

本项目直接分发 DMG。签名时构建脚本会向 Apple 请求安全时间戳，开发者身份可从签名中查看。公证会把完整安装包发送给 Apple。请在获得相应授权后分别执行。

### 首次准备

1. 在 **Xcode → Settings → Apple Accounts** 中选择开发者账号和付费团队，打开 **Manage Certificates**，用加号创建 **Developer ID Application**。已有带私钥的有效身份时直接复用。这个流程无需 Installer 证书。创建权限见 [Apple 的 Developer ID 说明](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)和 [Xcode 证书管理](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates)。
2. 在自己的终端用 `security find-identity -v -p codesigning` 确认签名身份，保留所选条目的完整名称供下方 `SIGNING_IDENTITY` 使用。只看到证书而没有有效身份时，核对登录钥匙串中的配套私钥和证书有效期。
3. 已有公证配置时复用其名称。首次配置可在 [Apple 账户](https://account.apple.com/) 的「登录与安全性」生成 [App 专用密码](https://support.apple.com/en-us/102654)，再运行 `xcrun notarytool store-credentials dsw-notary-v09`，按提示输入开发者账号、专用密码和对应团队 ID。只在本机的隐藏密码提示中输入密码。该命令会向 Apple 验证登录并保存到钥匙串。后续只使用配置名称。参见 [Apple 公证工作流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

### 构建、提交和验收

1. 使用对应签名身份生成待公证包。下面的 `SIGNING_IDENTITY` 与 `NOTARY_PROFILE` 由发行维护者在当前终端设置。

   ```bash
   ./scripts/package-dmg.sh --output-dir "$PWD/output/beta-signed" \
     --with-cli --developer-id "$SIGNING_IDENTITY"
   pending="$PWD/output/beta-signed/Dynamic-Story-Wallpaper-0.9.0-macOS-universal-developer-id-pending.dmg"
   release="$PWD/output/beta-signed/Dynamic-Story-Wallpaper-0.9.0-macOS-universal.dmg"
   ```

2. 在获准上传后，检查包内文件并提交 Apple 公证。记录提交 ID，确认状态为 `Accepted`。等待中断时对同一 ID 使用 `notarytool info` 或 `notarytool wait`，避免重复提交。若被拒绝，用 `xcrun notarytool log` 和提交 ID 查看原因，修正后再决定是否提交新包。

   ```bash
   xcrun notarytool submit "$pending" --keychain-profile "$NOTARY_PROFILE" --wait
   ```

3. 在待公证包的副本上装订公证票据。下列命令在独立子 shell 中运行，任何检查失败都会退出。若输出目录中已存在最终文件，请新建输出目录。

   ```bash
   (
     set -e
     test ! -e "$release"
     test ! -L "$release"
     test ! -e "$release.sha256"
     test ! -L "$release.sha256"
     cp "$pending" "$release"
     xcrun stapler staple "$release"
     xcrun stapler validate "$release"
     codesign --verify --strict --verbose=2 "$release"
     hdiutil verify "$release"
     spctl --assess --type open --context context:primary-signature --verbose=4 "$release"
     cd "$(dirname "$release")"
     name="$(basename "$release")"
     shasum -a 256 "$name" > "$name.sha256"
     shasum -a 256 -c "$name.sha256"
   )
   ```

   参考 [Apple Developer ID](https://developer.apple.com/developer-id/) 和 [Apple 的 macOS 公证指南](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。

## 验收记录

- 记录源码提交、Xcode 版本、App 与 CLI 版本、DMG 的 SHA-256，以及实际试用的 macOS 和处理器架构。分别记录两种真实 Mac 的首启结果。
- 在干净的测试帐户或测试机上，从 Finder 挂载 DMG、拖拽安装并首次打开。检查样例的新项目副本、预览、导出与 `.heic` 检查。将 `.heic` 应用为墙纸后的桌面切换另行记录。若盘内有 CLI，复制后验证 `dsw --version`，并用 `dsw inspect` 回读示例导出。
- 公证版还需使用来自已授权分发路径的下载文件复验 Gatekeeper 首次打开流程。保存 Apple 的 `Accepted` 状态、`stapler validate` 和 Gatekeeper 结果。
- GitHub Actions 运行离线 Swift 测试、CLI 编译和 macOS App 编译，无需签名凭据。GitHub 公测发布另行授权后，再使用经过验收的公证版 DMG 与对应的 SHA-256 文件。
