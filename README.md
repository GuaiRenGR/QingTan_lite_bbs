<p align="center">
  <img src="hjyz_bbs/icon.png" width="128" height="128" alt="轻坛应用图标">
</p>

<h1 align="center">轻坛 · QingTan</h1>

<p align="center">轻量、现代、跨平台的社区论坛，包含 Flutter 客户端、原生 Android 客户端与 PHP 服务端。</p>

<p align="center">
    <a href="README_en.md">English</a>
    ·
    <a href="PRD.md">产品文档</a>
    ·
    <a href="changes.md">更新日志</a>
  </p>

<p align="center">
    <img src="https://img.shields.io/badge/Platform-Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20HarmonyOS%20%7C%20Android%20%7C%20iOS%20%7C%20Web-2ea44f" alt="支持平台">
    <img src="https://img.shields.io/badge/Flutter-stable-02569B?logo=flutter&logoColor=white" alt="Flutter stable">
    <img src="https://img.shields.io/badge/Dart-%5E3.11.1-0175C2?logo=dart&logoColor=white" alt="Dart 3.11.1 或更高版本">
    <img src="https://img.shields.io/badge/PHP-7.4%2B-777BB4?logo=php&logoColor=white" alt="PHP 7.4 或更高版本">
  </p>
<p align="center">
    <img src="https://img.shields.io/badge/Version-1.2.7%2B33-00A98F" alt="版本 1.2.7+33">
    <a href="https://github.com/GuaiRenGR/QingTan_lite_bbs/actions/workflows/main.yml"><img src="https://github.com/GuaiRenGR/QingTan_lite_bbs/actions/workflows/main.yml/badge.svg" alt="构建状态"></a>
    <a href="https://github.com/GuaiRenGR/QingTan_lite_bbs/releases"><img src="https://img.shields.io/github/v/release/GuaiRenGR/QingTan_lite_bbs?display_name=tag&sort=semver" alt="最新版本"></a>
    <a href="https://github.com/GuaiRenGR/QingTan_lite_bbs/stargazers"><img src="https://img.shields.io/github/stars/GuaiRenGR/QingTan_lite_bbs?style=flat" alt="GitHub Stars"></a>
  </p>

## ✨ 项目简介

轻坛是一套完整的社区论坛解决方案。主客户端使用 Flutter 构建，在移动端、桌面端和 Web 上提供一致体验；PHP API 负责用户、帖子、互动、媒体与管理能力。仓库还包含原生 Android 客户端和独立的轻听音乐应用。

> [!NOTE]
> 主客户端支持 Windows、macOS、Linux、HarmonyOS、Android、iOS 与 Web。当前 GitHub Actions 尚未编译和发布 HarmonyOS 产物。

## 🚀 核心功能

- 📝 图文、文章和 Markdown 发帖，支持 BBCode 与回复可见内容
- 💬 评论、点赞、收藏、关注、分享、举报与私信
- 🎬 视频播放、多线程下载和 `hyjzbbs://` 深度链接
- 🎵 全局音乐播放、动态取色、歌词同步与歌单管理
- 🧭 推荐、热门、精华、版块、标签和全文搜索
- 🏅 每日签到、铭牌、认证标识与创作者数据统计
- 🎨 六种可持久化主题色与 Material 3 界面
- 🛡️ 设备管理、登录记录、用户权限和帖子管理

## 🧩 仓库组成

| 目录 | 说明 | 技术 |
| --- | --- | --- |
| [`hjyz_bbs/`](hjyz_bbs/) | 轻坛主客户端 | Flutter · Riverpod · GoRouter · Dio · MediaKit |
| [`qingtan_kotlin/`](qingtan_kotlin/) | 轻坛原生 Android 客户端 | Kotlin · Jetpack Compose · Material 3 |
| [`qingtan_music/`](qingtan_music/) | 独立 Android 音乐客户端 | Flutter · Riverpod · Just Audio |
| [`server/`](server/) | 论坛 API 与安装/升级工具 | PHP 7.4+ · PDO MySQL · OneDrive |

```text
QingTan_lite_bbs/
├── hjyz_bbs/          # 跨平台论坛客户端
├── qingtan_kotlin/    # 原生 Android 论坛客户端
├── qingtan_music/     # 独立音乐客户端
├── server/            # PHP API 服务端
├── PRD.md             # 产品需求文档
└── changes.md         # 版本更新日志
```

## 🛠️ 快速开始

### 环境要求

- Flutter stable，Dart SDK `^3.11.1`
- PHP 7.4+，并启用 PDO MySQL
- MySQL 数据库
- 构建 Android 时需要 JDK 17

### 运行 Flutter 主客户端

```bash
cd hjyz_bbs
flutter pub get
flutter run
```

执行质量检查：

```bash
flutter analyze
dart format --output=none --set-exit-if-changed lib test
flutter test
```

### 部署服务端

1. 配置 `server/config/` 中的数据库连接。
2. 将 `server/` 部署到支持 PHP 7.4+ 和 PDO MySQL 的 Web 服务器。
3. 在受信任的环境中访问或运行 `server/install.php`，完成数据库初始化。
4. 使用 OneDrive 存储时，推荐在本地生成授权文件后导入。也可在线授权，或使用 `server/config/onedrive.local.php` 和 `ONEDRIVE_*` 环境变量手动配置。

升级已有站点前，请阅读 [`changes.md`](changes.md) 并按目标版本执行对应的 `server/upgrade_version_*.php`。升级成功后应立即删除服务器上的升级脚本。

#### OneDrive：本地生成，服务器导入（推荐）

本地只需 Python 3.8+，不需要 PHP、第三方包、客户端密钥、回调地址或公网端口。服务端需启用 PHP cURL，允许 PHP 读取配置、写入 `runtime/`，并能访问 Microsoft 登录服务和 Graph。

1. **首次注册应用**：在 [Microsoft Entra](https://entra.microsoft.com/) 打开「应用注册 → 新注册」，选择支持你的账号的类型（个人 OneDrive 要包含个人 Microsoft 账号）。在「身份验证」启用「允许公共客户端流」，在「API 权限」添加 Microsoft Graph **委托权限** `Files.ReadWrite` 和 `offline_access`，复制「概述」中的**应用程序（客户端）ID**。
2. **在本机授权**：Windows 双击仓库根目录的 [`onedrive_setup.cmd`](onedrive_setup.cmd)，其他系统运行 `python3 tools/onedrive_setup.py`。默认租户是 `common`；单租户应用运行 `python tools/onedrive_setup.py --tenant 目录ID`。输入应用 ID，在微软页面输入窗口显示的一次性代码并登录。已有附件请使用原存储账号。
3. **上传一个文件**：工具验证 OneDrive 根目录后生成 `tools/onedrive.connection.php`。通过 SFTP 将它放到服务器 `config/onedrive.connection.php`（与 `onedrive.php` 同级，**不要替换 `onedrive.php`**）。多节点部署时每台都要导入。文件含长期授权，只使用自己生成的文件，限制读取权限并移走本地副本，勿发给他人。
4. **确认生效**：访问服务端 `/onedrive_setup.php` 查看是否已读取文件，不必启用网页授权。若以前选择服务器存储，在管理中心把「普通用户文件上传链路」改为「OneDrive存储」，保存后上传图片并检查 OneDrive。组织账号还需允许匿名分享链接。

导入文件优先于手动配置中的授权字段，不影响 `base_path` 和上传限制。工具不会覆盖旧文件。重新授权前将旧文件安全备份到站点目录外，再导入新文件；移走服务端授权文件即可恢复手动配置。

#### OneDrive：服务端网页授权（备选）

1. 为 PHP 设置 `ONEDRIVE_SETUP_KEY`，也可在 `config/onedrive.local.php` 中填写 `setup_key`。可运行 `php -r "echo bin2hex(random_bytes(32));"` 生成随机密钥。启用 PHP cURL，并确保 PHP 可以写入 `config/` 和 `runtime/`。
2. 通过 HTTPS 打开服务端的 `/onedrive_setup.php`。在 Microsoft Entra 应用注册中添加页面显示的 **Web 重定向 URI**，添加 Microsoft Graph **委托权限 `Files.ReadWrite.All`**，并生成客户端密钥。
3. 在接入页面填入接入密钥、应用程序 ID、客户端密钥的**值**和租户，然后登录用来存储附件的 Microsoft 账号。已有云端附件时，请选择原来存储附件的账号。
4. 验证通过后，页面将授权保存到 `config/onedrive.connection.php` 并关闭配置入口。可以移除临时接入密钥。需要重新授权时，先备份并移走该文件，再打开页面。

Apache 通过 `.htaccess` 限制 `config/`、`runtime/` 和 `cache/` 的 HTTP 访问。使用 Nginx 或其他 Web 服务器时，请在站点配置中限制这些目录。反向代理需传递站点的公开主机名和 HTTPS 协议。

## 📦 构建与发布

```bash
cd hjyz_bbs
flutter build apk --release
flutter build windows --release
flutter build linux --release
flutter build macos --release
flutter build ios --release --no-codesign
flutter build web --release
```

仓库的 GitHub Actions 会在 `v*` 标签推送时构建 Android、Windows、Linux、macOS 与未签名 iOS 产物，并上传到 GitHub Releases。各平台仍需在对应操作系统和工具链中构建。

## 🔐 配置与安全

- 不要提交数据库密码、OneDrive 凭据、签名密钥或令牌缓存。
- OneDrive 本地配置、在线授权文件和令牌缓存已被 Git 忽略。
- 生产环境部署前，请限制安装与升级脚本的访问权限，并在使用后删除它们。

## 📈 Star 趋势

<div align="center">
  <a href="https://www.star-history.com/?type=date&repos=GuaiRenGR%2FQingTan_lite_bbs">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=GuaiRenGR/QingTan_lite_bbs&type=date&theme=dark&legend=top-left&sealed_token=87PhZgk-GAy0ZdBCbIMOYvZw7PIuAiIfAyqqj-K8-jJXXAHCp5FWpnasttnqnhBNmyV8MzPf0zXKupWcFB842FzBNgQBedZlKSZZEdmsNGFR8sG6cD3E8uu6yr6rLctKSrjepiVKTI7THmHERgL6kSoJqVlhtXwTYhURQhFojj5f3H9f7nw1BIhN7_Ow">
      <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=GuaiRenGR/QingTan_lite_bbs&type=date&legend=top-left&sealed_token=87PhZgk-GAy0ZdBCbIMOYvZw7PIuAiIfAyqqj-K8-jJXXAHCp5FWpnasttnqnhBNmyV8MzPf0zXKupWcFB842FzBNgQBedZlKSZZEdmsNGFR8sG6cD3E8uu6yr6rLctKSrjepiVKTI7THmHERgL6kSoJqVlhtXwTYhURQhFojj5f3H9f7nw1BIhN7_Ow">
      <img alt="轻坛 Star History 趋势图" src="https://api.star-history.com/chart?repos=GuaiRenGR/QingTan_lite_bbs&type=date&legend=top-left&sealed_token=87PhZgk-GAy0ZdBCbIMOYvZw7PIuAiIfAyqqj-K8-jJXXAHCp5FWpnasttnqnhBNmyV8MzPf0zXKupWcFB842FzBNgQBedZlKSZZEdmsNGFR8sG6cD3E8uu6yr6rLctKSrjepiVKTI7THmHERgL6kSoJqVlhtXwTYhURQhFojj5f3H9f7nw1BIhN7_Ow">
    </picture>
  </a>
</div>

## 🤝 参与贡献

欢迎通过 [Issues](https://github.com/GuaiRenGR/QingTan_lite_bbs/issues) 反馈问题或提出建议。提交代码前，请运行受影响项目的格式化、静态分析和测试，并让一次提交只包含一个明确的逻辑变更。

## 📄 第三方声明

音乐播放器的动态背景参考 NeriPlayer 的 HyperBackground 实现。相关来源与许可证信息见 [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) 和 [`LICENSES/`](LICENSES/)。

<div align="center">
  <sub>用 Flutter 与 PHP 构建 · 感谢每一颗 ⭐</sub>
</div>
