# App Store Connect metadata

## Screenshots — replacement for the 2.3.3 review issue

Use `screenshots/<zh-Hans|en>/<size>/01–03.png`. The three images show the actual Mac app: **Client**, **Forwarding Rules**, and **General**. They use illustrative configuration values, not personal credentials or fabricated UI. The native captures are in `captures/`; `screenshots.html` adds only the background and explanatory text.

Rebuild with `./AppStore/capture.sh`. The isolated Debug App Store build has a separate bundle identifier and never starts notification capture, storage, delivery or analytics. Screenshot code is excluded from Release builds. Output sizes: 2880×1800, 2560×1600, 1440×900 and 1280×800.

In App Store Connect, replace the old screenshots for **both languages**, including any old images under **View All Sizes in Media Manager**. The obsolete fourth and fifth images have been removed locally. These files have not been uploaded automatically.

## App information

| Field | Value |
|---|---|
| Primary category | Utilities |
| Secondary category | Productivity |
| Copyright | © 2026 CT106 |
| Support URL | https://github.com/chentao1006/NotiForward/issues |
| Marketing URL | https://notiforward.ct106.com/ |
| Privacy policy URL | https://notiforward.ct106.com/privacy.html |

## 简体中文（zh-Hans）

**名称**
知会 - Mac 通知转发

**副标题**
多种客户端，应用与关键词筛选

**推广文本**
把选定的 Mac 通知转发到 Bark、Telegram、ntfy 等多种客户端。每个客户端独立配置和测试，也可通过 Webhook 接入自己的系统。

**关键词**
通知转发,推送,Bark,Telegram,ntfy,Webhook,菜单栏,通知中心,过滤,关键词,效率,提醒

**描述**
知会是一款 macOS 菜单栏应用，让你把选定的 Mac 通知发送到常用的客户端和服务。

支持多种客户端
• Bark、Telegram、ntfy、Gotify、PushDeer、PushPlus、Server酱、Pushover 和 Webhook
• 在统一列表中添加客户端，点击进入独立配置
• 公共接口预填，每个客户端可单独发送测试通知
• Webhook 支持 HTTP 方法、JSON 请求头和请求体，可引用标题与正文变量

只转发需要的通知
• 按应用和关键词筛选，规则在 Mac 本机执行
• 同一已识别服务的通知不会再发回该服务，其他客户端照常接收
• 异常重复或高频通知触发 5 分钟临时暂停，之后自动恢复

设置与隐私
• 只读取你授权的通知中心文件夹，不需要完全磁盘访问权限
• 转发内容发送到所配置的服务或接口，接收效果取决于对应服务
• 无需知会账号；匿名使用统计不包含通知内容或客户端凭据
• 支持简体中文、繁體中文、English、日本語、한국어、Deutsch、Français、Español、Italiano、Português

开始使用：添加客户端并测试，授权读取通知中心文件夹，再选择应用与关键词规则。
需要 macOS 12 或更新版本。第三方服务可能要求账号、自建服务器或付费订阅。
隐私政策：https://notiforward.ct106.com/privacy.html

**此版本的新内容**
新增多客户端配置与独立测试、自定义 Webhook、同服务过滤，以及异常通知的 5 分钟临时暂停保护。

## English (en)

**Name**
NotiForward: Mac Notifications

**Subtitle**
Multiple clients, local rules

**Promotional text**
Send selected Mac notifications to Bark, Telegram, ntfy and more. Configure and test each client independently, or connect your own system with a webhook.

**Keywords**
notifications,push,Bark,Telegram,ntfy,webhook,menu bar,filter,keywords,alerts,forward

**Description**
NotiForward is a macOS menu bar app that sends selected Mac notifications to your preferred clients and services.

Multiple receiving clients
• Bark, Telegram, ntfy, Gotify, PushDeer, PushPlus, Server Chan, Pushover and Webhook
• Add clients to one list and open each to configure it independently
• Prefilled public endpoints and a test notification button for each client
• Custom webhook HTTP methods, JSON headers and bodies, with title and body variables

Forward what matters
• Filter by app and keyword, with rules evaluated locally on your Mac
• Notifications are not sent back to the same recognized service; other clients still receive them
• Unusual repetition or volume pauses forwarding for five minutes before automatically resuming

Setup and privacy
• Reads only the Notification Center folder you authorize; no Full Disk Access needed
• Sends matching content to your configured services, which determine delivery and presentation
• No NotiForward account required; anonymous usage analytics exclude notification content and credentials
• Available in English, Simplified Chinese, Traditional Chinese, Japanese, Korean, German, French, Spanish, Italian and Brazilian Portuguese

To start, add and test a client, grant access to the Notification Center folder, then choose app and keyword rules.
Requires macOS 12 or later. Third-party services may require an account, a self-hosted server or a paid subscription.
Privacy policy: https://notiforward.ct106.com/privacy.html

**What's New**
Multiple receiving clients with individual tests, customizable webhooks, same-service filtering and a five-minute temporary pause for unusual notification activity.

## Suggested review response

We have replaced the previous promotional mockups with screenshots of the actual macOS app interface, showing client configuration, forwarding rules and general settings. The captures use illustrative configuration values. We have also updated the descriptions to reflect the supported receiving services. Please review the replacement screenshots in both localizations and all applicable media sizes.

Use this response only after the replacement images and metadata have been uploaded.
