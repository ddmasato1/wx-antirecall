# 更新日志

版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)：主版本.次版本.修订号。安装包装载体见 [Releases](../../releases)。

## v1.4.0（2026-12-03）

**主题：一键锁死微信强制自动更新。** 微信内置 Sparkle 更新器会无视 `SUEnableAutomaticChecks` / `SUAutomaticallyUpdate` 偏好，每次启动强制检查、预下载并通过特权 Installer XPC 静默安装最新版，直接抹掉防撤回补丁。本版从网络、落盘、安装三个环节物理拦截。

### 新增
- **「更新封锁」页（GUI）**：三层独立锁的一键加锁 / 解除，逐项状态明细（App 包锁 / 更新缓存锁 / hosts 域名封锁）、整体状态胶囊（三层全锁 / 部分 / 未封锁），解锁带二次确认防误触，特权操作走管理员授权。
- **三层封锁机制**：
  - hosts 域名封锁：`support.weixin.qq.com`（探测/配置下发）与 `dldir1.qq.com` / `dldir1v6.qq.com`（下载 CDN）指向 `127.0.0.1`，探测与下载直接失败；写入带 `AntiRecall` 标记的独立区块。
  - Sparkle 下载缓存锁：缓存目录加 immutable 标志，更新包无法落盘；目录缺失时自动创建并归还真实用户属主。
  - App 包整体锁：微信 App 递归加 `uchg` immutable 标志，连删除替换都被拒绝。
- **CLI 子命令 `lock` / `unlock` / `lockstatus`**：支持 `--app`、`--domains`（自定义封锁域名）、`--no-hosts`、`--json`。解锁只移除本工具的 hosts 标记区块，绝不碰用户自建条目。
- **路径自适应**：微信 App 路径复用目标选择、不写死 `/Applications`；Sparkle 缓存目录按所选 App 的 bundle id 运行时推导（`~/Library/Caches/<bundleID>/org.sparkle-project.Sparkle`），适配不同主机、非标准安装路径与多开分身。
- 新增 11 项单元测试：hosts 标记区块解析、幂等加锁、路径推导。

### 改进
- 项目标识与 Swift target 从上游解耦为独立命名（`wx-antirecall` / `AntiRecallCLI` / `AntiRecallGUI`），文档与 CI 同步。
- README 补齐「更新封锁」页界面预览截图。

### 已知事项
- 封锁 `dldir1v6.qq.com` 会同时影响走同一 CDN 的表情商店、插件下载；不影响聊天、收发消息、朋友圈等核心功能。
- `lock` / `unlock` 需管理员权限（修改 `/etc/hosts` 与文件 immutable 标志）。
- 更新或重装微信前，必须先解除封锁（GUI 或 `unlock`），否则带 immutable 标志的 App 包无法被替换或删除。
- `CloneTests.testReplaceAtomicallyWithoutResidualBundlesAndRemoveGuardsNonClones` 在干净 main 上同样失败，为预存环境问题，与本版改动无关。

## v1.3.0（2026-11-27）

**主题：微信多开分身 + 界面紧凑化。**

### 新增
- 「微信多开」标签页：一键生成独立 Bundle ID 的微信分身（`微信 2`、`微信 3`…），中英文 `InfoPlist.strings` 原生名称改写，剥离 `weixin://` URL Scheme，创建/同步重建时可一并写入防撤回补丁。
- 全站界面紧凑化重构：统一卡片间距与紧凑操作栏，操作防误触二次确认，新增更新与清理指引。

## v1.0.0（2026-11-27）

首个版本。

- 纯字节防撤回补丁（静默保留 / 显示撤回提示双模式），支持微信构建 270390 / 270416 / 270601。
- 独立微信多开的早期实现、原生 SwiftUI 界面、离线补丁表与 dry-run 预检 + 备份 + 重签名校验链路。
- 参考项目：[fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall)。
