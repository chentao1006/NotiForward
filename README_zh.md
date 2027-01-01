# 知会 NotiForward

[English](README.md) · [官网](https://notiforward.ct106.com) · [隐私政策](https://notiforward.ct106.com/privacy.html)

知会是一款 macOS 菜单栏应用，把选定的 Mac 通知转发到多个客户端或服务。每个客户端独立配置和测试，应用与关键词规则在本机执行。

## 支持的客户端

- <img src="assets/clients/Bark.png" width="24" height="24" alt=""> Bark
- <img src="assets/clients/Telegram.png" width="24" height="24" alt=""> Telegram
- <img src="assets/clients/Ntfy.png" width="24" height="24" alt=""> ntfy
- <img src="assets/clients/Gotify.png" width="24" height="24" alt=""> Gotify
- <img src="assets/clients/PushDeer.png" width="24" height="24" alt=""> PushDeer
- <img src="assets/clients/PushPlus.png" width="24" height="24" alt=""> PushPlus
- <img src="assets/clients/ServerChan.png" width="24" height="24" alt=""> Server酱 / Server Chan³
- <img src="assets/clients/Pushover.png" width="24" height="24" alt=""> Pushover
- <img src="assets/clients/Webhook.svg" width="24" height="24" alt=""> Webhook

内置公共接口已预填；Gotify 和自定义 Webhook 需要填写自己的地址。Webhook 支持自定义 HTTP 方法、JSON 请求头和请求体，以及 `{{title}}`、`{{body}}` 变量。

## 安装

- **推荐从 Mac App Store 下载**：与其他版本功能相同。

  <a href="https://apps.apple.com/app/id6826877013"><img src="assets/app-store/download-on-app-store-zh.svg" height="40" alt="从 App Store 下载知会"></a>

- **其他方式**：从 [Releases](https://github.com/chentao1006/NotiForward/releases/latest) 下载已公证的 DMG，或用 Homebrew：
  ```sh
  brew install --cask chentao1006/tap/notiforward
  ```

需要 macOS 12 或更高版本。

## 使用

1. 打开「设置 → 客户端」，点击「添加客户端」并选择服务，添加后会自动打开配置。
2. 填写该服务的凭据和必要参数，在客户端详情中单独发送测试通知，再保存。
3. 在「通用 → 状态」中授权读取通知中心文件夹。
4. 在「转发规则」中选择应用和关键词；可继续添加多个客户端，同时接收匹配的通知。

来源与接收渠道属于同一服务时跳过该渠道，其他渠道照常接收。检测到短时间重复或异常通知量时，转发暂时暂停 5 分钟后自动恢复。

## 工作方式

1. **读取**：通过内核文件事件监听通知中心数据库（`~/Library/Group Containers/group.com.apple.usernoted`），只在数据库变化时读取新记录，没有新通知时完全休眠；另有 60 秒一次的兜底检查，防止漏掉事件。读取权限来自用户在系统面板中授权的这一个文件夹（安全范围书签），不需要「完全磁盘访问权限」。
2. **规则**：应用和关键词规则在本机执行，不符合规则的通知不会离开 Mac。最近捕获到的来源标识会保存在本机，便于把不在 App 列表中的进程加入规则。
3. **发送**：通过规则的通知进入 SQLite 队列，再发给各个已配置的客户端。消息以来源应用、标题和正文为基础，实际展示形式由接收服务决定。Webhook 可自定义 JSON 字段。
4. **重试**：某台设备发送失败时，只为该设备保留任务并按指数退避重试，不会让已成功的设备重复收到。重试间隔最长 1 分钟；超过 6 小时的通知直接丢弃，暂停期间到达的通知会被跳过。

通知中心本身会在显示通知几秒后才把它写入数据库，所以推送通常比 Mac 上显示晚约 3–5 秒。

## 开发

```sh
./test.sh               # 本地化检查、单元测试、App Store 版编译检查，然后 Release 构建，安装到 /Applications 并启动
./test.sh --no-install  # 只做检查和测试
```

每条通知的规则判定、每次发送和读取事件都会写入系统日志。zsh 中 `log` 是内置命令，需写全路径：

```sh
/usr/bin/log stream --info --predicate 'subsystem == "com.ct106.notiforward"'
```

界面支持英语、简体中文、繁體中文、日本語、한국어、Deutsch、Français、Español、Italiano、Português (Brasil)，在设置中切换语言后立即生效。新增界面文字请用 `L("…")`；`scripts/localization.py check` 会检查每种语言是否都已翻译。

## 发布

```sh
./release.sh 1.1.0                  # 发布到 GitHub 和 Homebrew；归档商店版并打开 Organizer
./release.sh 1.1.0 --app-store      # 同时把 App Store 版上传到 App Store Connect
./release.sh 1.1.0 --no-publish     # 只构建两个版本，不发布到 GitHub
```

直接下载版的发布流程：

1. 修改 `project.yml` 中的版本号并跑测试。
2. 归档，用 Developer ID 导出，公证 App。
3. 打包 DMG，公证并装订，再用 `stapler` 和 Gatekeeper 校验。
4. 提交代码、打 tag、创建 GitHub Release，并通过 `release-to-brew.sh` 更新 `chentao1006/tap` 中的 cask。
5. 将 Mac App Store 版归档至 Xcode 的标准归档目录，并打开 Organizer。

几点说明：

- 公证需要设置 `APPLE_ID` 和 `APPLE_PASSWORD`（App 专用密码）。上传失败会自动重试；公证结果不是 `Accepted` 时会中止发布。
- 未公证的 DMG 不会被发布，设置 `ALLOW_UNNOTARIZED=1` 可强制发布。
- 设置 `SKIP_HOMEBREW_RELEASE=1` 可跳过 cask 更新。
- `--app-store` 使用 Xcode 中登录的 Apple ID 上传，上传后需在 App Store Connect 中提交审核。

首次提交 App Store 前，需在 App Store Connect 中完成以下设置（审核备注见英文 README）：

- 将隐私政策网址设为 `https://notiforward.ct106.com/privacy.html`；
- 填写 App 隐私：「其他用户内容」用于「App 功能」；「产品交互」「粗略位置」（仅国家）和「用户 ID」（按 App、UTC 日期划分的假名标识）用于「分析」。不关联账户、不用于追踪，国家及每日假名标识由 AppStats 在服务器端推导。

## 隐私

- 没有账号、广告或跨 App 追踪。更新后的版本通过 Aptabase SDK 将不含内容的产品交互事件及标准技术信息经 HTTPS 发送至开发者自建的 AppStats 服务 `appstats.ct106.cc`；旧版本仍使用 Aptabase。统计涵盖功能使用、设置操作及通用成功或失败结果；后台转发结果按类别每日最多记录一次。不包含通知内容、客户端凭据、App Bundle ID、规则关键词、接收地址或原始错误。AppStats 接收 Cloudflare 根据网络连接推断的大致国家代码，并在服务端对连接 IP、当前 App、UTC 日期及请求的用户代理（若无用户代理则使用粗粒度操作系统与语言地区信息）进行带密钥哈希，以估算每日用户数。该假名标识仅限同一个 App、同一个 UTC 日期，不是永久设备 ID。SDK 会话标识也会按 App 和日期哈希。AppStats 的事件数据库不保存原始 IP 或用户代理字符串。国家估算和每日假名标识仅用于汇总使用统计，不使用 GPS 定位、不用于识别账户或跨 App 追踪。
- 规则在本机执行，只有通过规则的通知会被发送。
- 转发内容会发送到各客户端配置的服务或接口，并由对应服务继续投递；支持自建的服务可使用自己的服务器。
- Bark 通过内置图标服务自动使用真实的 Mac 本地图标。用户只需开启“显示应用图标”，无需配置存储地址或令牌。仅上传并公开渲染后的图标，不上传通知内容、应用名称或 Bundle ID；关闭开关即停止图标上传。[服务实现](cloudflare/icon-host/README.md)。
- 设置、各客户端凭据、最近通知来源的名称与标识，以及待发送队列保存在应用的沙盒容器中；最近来源不包含通知标题或正文。

完整内容见[隐私政策](https://notiforward.ct106.com/privacy.html)。
