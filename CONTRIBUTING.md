# Contributing · 参与贡献

## Report a problem

Try to reproduce it with a fresh copy of [a bundled example](templates/). Include the app build or `dsw --version`, macOS version, CPU, language and the steps, expected behavior and actual result. For wallpaper changes, include the schedule, time zone and whether you tested the in-app preview, inspected the file or observed the desktop. For provider errors, include only the service type, model and redacted error code.

Use a private maintainer contact for suspected security issues. If none is available, request a private channel without posting sensitive details. Omit credentials, signed URLs, private project folders, Keychain screenshots and personal paths. See [privacy and key removal](docs/PRIVACY.md).

## Prepare a change

1. Start a focused branch from `main`. Keep shared behavior in `DynamicStoryCore` and preserve Swift 6 concurrency checks. The package uses Apple frameworks only.
2. Test offline with the commands below. Use generated fixtures and mock transports for provider tests. Keep real credentials and personal artwork out of fixtures and commits.
3. Include a regression test for a failure the existing suite misses. For user-facing changes, describe the steps you tested and note any untested hardware or services. Check English and Simplified Chinese.
4. Keep the [product specification](docs/PRODUCT_SSOT.md), [schema](docs/schemas/project.schema.json) and [agent workflow](skills/dynamic-story-wallpaper/SKILL.md) in sync with changes to the contract. Include redistribution rights and credit for any artwork. Review the [MIT license](LICENSE) and [sample notices](templates/NOTICE.md).

Use a Mac with Swift 6, Xcode with the macOS 26 SDK or later, XcodeGen and `jq`. Run from the repository root.

```bash
swift build
swift test
./scripts/check-samples.sh
./scripts/generate-app-project.sh
xcodebuild -project App/DynamicStoryWallpaper.xcodeproj -scheme DynamicStoryWallpaper \
  -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

The sample checks work on temporary copies. Signing and notarization are separate [distribution steps](docs/DISTRIBUTION.md).

## 中文说明

反馈问题时，优先用内置示例的新副本复现。请写明软件版本、macOS 版本、处理器、语言、操作步骤、预期和实际结果。壁纸切换问题请注明时间或太阳模式、时区，以及观察到问题的是应用内预览、导出文件还是实际桌面。反馈模型错误时，只提供服务类型、模型和脱敏错误码。

安全问题请私下联系维护者。如果没有私密渠道，先询问联系方式。不要公开密钥、签名网址、私人项目、钥匙串截图或个人路径。详见[隐私与密钥](docs/PRIVACY.md)。

从 `main` 新建分支，一次处理一个问题。共用逻辑放进 `DynamicStoryCore`，保持 Swift 6 并发检查和零外部 Swift 依赖。运行上面的离线检查，使用模拟网络响应。现有测试漏掉具体问题时补充回归测试。界面改动请核对中英文，写清已验证的步骤和未覆盖的设备或服务。变更配方或命令契约时同步产品说明、结构定义和助手工作流程。新增素材请说明来源和再分发许可。
