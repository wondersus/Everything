# 参与开发

第一次接手可按[开发指南](docs/AGENT_GUIDE.md)走完构建、隔离试验和实窗验收。使用 AI 协作时，把可复现的需求和指南里的起步提示词交给 Agent，并从[仓库级说明](AGENTS.md)进入相关源码。构建需要 macOS 27.x SDK。GUI 验收需要已登录的图形会话。

提交问题时请附版本、芯片、系统版本、触发步骤、期望结果和实际结果。外观问题请附应用窗口的浅色或深色截图，打码个人文件名和路径。性能问题请写明索引规模、工作负载、窗口尺寸与刷新率。协议或语法差异请附最小的合成 EFU 及可重复的查询。

每个拉取请求说明改动的入口和实际运行过的验证。保留已有的上游版权声明。引入新依赖时同步 Cargo.lock 和第三方声明。向公共仓库提交的素材需要有允许公开再分发的来源。使用系统字体的干净构建和本机使用已授权字体的构建都需要能够搜索和操作文件。

## 维护开发资料

[开发手册](docs/handbook/README.md) 用合成文件解释实际调用链。修复入口变动时更新 [任务路线](docs/handbook/routes.json)，把小型示例、回归和说明一起提交。执行 `python3 Tests/handbook.py` 核对链接和样本，已构建的 Mac 可加 `--wx build/Everything.app/Contents/MacOS/wx` 执行真实搜索。修改独立官网时同时运行 `python3 scripts/prepare-site.py --check`，打包见 [站点说明](site/README.md)。

## 维护者发行

1. 从最终跟踪的源码提交运行 `./scripts/verify.sh`。用 `./scripts/package.sh` 生成本机定制 DMG。
2. 更新 Info.plist、README 和 docs/RELEASE.md，提交后运行 `./scripts/public-release.sh`。DMG、源码归档和校验文件存放在 `build/release/<版本>/`。对同一提交重复运行会从已有 DMG 复验应用并保留附件哈希。
3. 运行 `python3 scripts/publish-github.py --prepare-only`，复核源码与公开标签逐字节一致，并从只读挂载的 DMG 验证签名和资源。公开历史由可分发源码快照组成，每个版本一个标签。历史开发工作区包含本机字体输入，发布工具从 `build/github/` 下的独立仓库推送。
4. 用仓库所有者的 GitHub CLI 登录运行 `python3 scripts/publish-github.py wondersus/Everything`。脚本可以建立公开仓库，原子推送默认分支与版本标签，上传安装包、源码和 SHA256SUMS。GitHub 的三个附件摘要一致后才公开草稿。脚本再下载三个附件，校验每个文件，挂载下载的安装盘核对签名、图标、版本及随包资料。发布中断后可重跑同一命令。
5. 发布者拥有 Developer ID 和 notarytool 凭据时，可在打包前使用该身份签名并提交公证，把公证票据装订到实际分发包。当前脚本生成 ad-hoc 签名的开发发行。

源代码按仓库 LICENSE 的 MIT 条款分发。依赖的完整声明随应用一起交付。

发布要求默认分支可以快进，并保留已有远端标签。遇到远端独立改动时，先审阅并合并其变更。公开版识别系统已安装的 Smartisan Compact CNS，也支持系统字体。所有随附图片与许可文件的位置见[资源索引](docs/RESOURCES.md)。

### 两次发行之间更新 GitHub 首页

在开发仓库提交 README 与展示素材。从 GitHub 当前默认分支单独克隆公开仓库，把审阅过的文件同步到该克隆并正常提交、推送。保留当前版本号、版本标签和 Release 附件。生成发行盘的 `build/github/<版本>-<提交>/` 用于校验已发源码；公开页面的日常编辑使用单独克隆。

两端可用 `git rev-parse 'HEAD^{tree}'` 对照整份已提交文件。下一版发行会快进公开分支并保留页面更新历史，版本标签仍对应校验过的源码树。若有未纳入开发树的远端改动，先将其合入开发仓库再发布。需要重新制作旧发行盘时，在相应标签下构建。

GitHub Pages 从 `main` 的 `/docs` 部署。每次切换推荐下载版本，同步更新中英文 README 和 `docs/index.html` 的 DMG 链接与版本。用手机宽度和桌面宽度分别打开线上导览，切换中英文和浅深外观，播放实机演示，再点下载检查文件名。展示素材及其采集方式见[资源索引](docs/RESOURCES.md)。
