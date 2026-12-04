# 参与开发

先读 README、AGENTS.md、功能差异和液态玻璃指南。构建需要 macOS 27 SDK。克隆后运行 `./scripts/bootstrap-rust.sh`、`./scripts/build.sh` 和 `./scripts/verify.sh`。GUI 验收需要已登录的图形会话。开发时用单独的 `EVERYTHING_PROFILE` 和测试目录，名称与路径样本可以使用 `Tests/make_fixture.py` 生成。

提交问题时请附版本、芯片、系统版本、触发步骤、期望结果和实际结果。外观问题请附应用窗口的浅色或深色截图，打码个人文件名和路径。性能问题请写明索引规模、工作负载、窗口尺寸与刷新率。协议或语法差异请附最小的合成 EFU 及可重复的查询。

每个拉取请求说明改动的入口和实际运行过的验证。保留已有的上游版权声明。引入新依赖时同步 Cargo.lock 和第三方声明。向公共仓库提交的素材需要有允许公开再分发的来源。使用系统字体的干净构建和本机使用已授权字体的构建都需要能够搜索和操作文件。

## 维护者发行

1. 从最终跟踪的源码提交运行 `./scripts/verify.sh`。用 `./scripts/package.sh` 生成本机定制 DMG。
2. 运行 `./scripts/public-release.sh`。公开应用、DMG、源码压缩包和 SHA256SUMS 位于 build/release。公开包采用同一套搜索界面和橙色图标。字体由系统或本机已安装的 Smartisan Compact CNS 提供。
3. 在已确认归属的 GitHub 仓库发布与 Info.plist 一致的版本标签。使用已审核的公开源码归档建立首个公开提交，把 DMG、源码和校验文件上传为 Release 附件。面向用户的发行说明在 docs/RELEASE.md。
4. 从 GitHub 下载附件，执行 `shasum -a 256 -c SHA256SUMS`、`hdiutil verify`，只读挂载并验证 `codesign --verify --deep --strict Everything.app`。确认仓库公开性、默认分支、标签和 Release 页面。
5. 发布者拥有 Developer ID 和 notarytool 凭据时，可在打包前使用该身份签名并提交公证，把公证票据装订到实际分发包。当前脚本生成 ad-hoc 签名的开发发行。

源代码按仓库 LICENSE 的 MIT 条款分发。依赖的完整声明随应用一起交付。

首次发布到已确认的空仓库可运行 `python3 scripts/publish-github.py OWNER/REPOSITORY`。脚本核对账号、公开性、已有引用及每个附件的 SHA-256，待附件齐备后公开草稿。已有独立历史的仓库需要从其当前分支按常规 Git 流程合并。公开打包命令可在离线状态准备带版本标签的干净 Git 检出，位于 build/github。发布成功后该检出包含可继续使用的 origin。
