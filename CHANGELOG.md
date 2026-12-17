# 更新日志

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

> **项目更名 / Fork note**：本项目已更名为 Music，成为 YesPlayMusic 3.0 的社区 fork 并与上游解耦，此后由本仓库（IBRANCE/Music）独立维护。下面的历史条目已把产品名统一写成 Music，事件本身没有改动；3.0.0 及更早的版本由上游项目 YesPlayMusic（作者 qier222，GPL-3.0）发布。上游署名、商标归属和协议义务见 [docs/fork.md](docs/fork.md) 与 [THIRD_PARTY_NOTICES.zh-CN.md](THIRD_PARTY_NOTICES.zh-CN.md)。
>
> Music is now the name of this project: it is a community fork of YesPlayMusic 3.0, developed independently of the upstream project from now on. Historical entries below use the name Music without changing what happened; 3.0.0 and earlier were released by the upstream YesPlayMusic project (by qier222, GPL-3.0). See [docs/fork.md](docs/fork.md) for attribution.

## [3.1.0] - 2026-11-28

- 应用更名为 Music（窗口标题、应用列表、关于页）。 / Renamed the app to Music (window title, app launcher, About page).
- 艺人页改为唱片架，写真优先用歌曲来源（网易云 / Deezer）的真实艺人照片，不再用专辑封面凑数。 / Artists get a record shelf of their own, with real artist photos from the songs' source instead of borrowed album covers.
- 音乐库和 Coverflow 去掉歌单标签页。 / Dropped the playlists tab from the library and Coverflow.
- 修复切标签或进入 Coverflow 后方向键要先点一下才生效的问题。 / Fixed arrow keys staying dead until a click after switching tabs or opening Coverflow.
- 修复艺人唱片架开场滑动到目标时封面闪一下的问题。 / Fixed the opened card blinking in as the artist shelf scrolls to its target.

## [Unreleased]

- 每日推荐：侧边栏新增「每日推荐」，每天从本地曲库挑 30 首，依据聆听记录、最近常听、新入库和往年今天发行的歌曲；当天不变，零点后重算。 / Daily Mix in the sidebar: 30 local songs a day picked from listening history, recent plays, new arrivals and songs released on this day in earlier years. It stays the same for the day and changes after midnight.
- 本地音乐索引新增完整发行日期（标签里有年月日时），专辑页显示完整的发行日期。 / The local index now keeps full release dates when tags have them, and album pages show the full date.
- 本地曲库自动补全缺失的专辑封面和发行日期：扫描后用当前插件源（如网易云音乐）按专辑/歌曲匹配，结果存在本地，离线也能用；分小批在后台进行，不阻塞使用。 / Fill in missing album covers and release dates for the local library: after a scan the current plugin source (e.g. Netease) is matched by album/song, results are cached locally and work offline, and the lookups run in small background batches.

- 支持 Intel Mac，提供独立安装包和自动更新。 / Support Intel Macs with a separate installer and automatic updates.
- 听歌上报：插件可以导出 `nowPlaying` 和 `scrobble`，接入 ListenBrainz、Last.fm 这类听歌记录服务。不管歌来自本地还是哪个插件都会上报，规则沿用 Last.fm（听够一半或 4 分钟）。见 [插件开发指南](https://github.com/IBRANCE/Music/blob/main/docs/plugins.md#听歌上报)。
- 上游插件新增 Last.fm：用自己的 API key 登录后，把听过的歌记到 Last.fm。从 2026 年 12 月 1 日起 Last.fm 的 API key 需要订阅 Last.fm Pro。
- 上游插件新增 ListenBrainz：填上 token 就能把听过的歌记到 ListenBrainz（免费），也支持 Koito、Maloja 等自建服务。
- 上游插件新增 Discord：在 Discord 个人资料上显示正在听的歌（Rich Presence）。
- 插件可以导出 `playback`，在换歌、播放 / 暂停、拖进度、停止时收到播放状态；新增 `host.ipc`（连本机应用的本地通道，需要在 `permissions.ipc` 里声明，安装时会列出来）和 `host.pid`。
- 修复插件的 `played` 从来没被调用的问题：现在一首歌听够了（同上的规则）会告诉它所属的插件，Jellyfin 等插件导出的播放记录上报开始生效。
- 上游插件新增 WebDAV：播放 NAS、Nextcloud、OpenList / AList 等 WebDAV 服务器上的音乐，读取标签、封面和歌词。
- 插件设置弹窗里新增「测试连接」，用还没保存的设置试连（插件导出 `testConnection` 时显示）。
- 插件：新增 `host.files`，插件可以在自己的数据目录里存文件（封面、大块数据），拿到 `file://` 地址直接用作封面或播放地址。
- 修复：插件更新或重新加载后，设置页里还显示旧的插件图标。
- 平台支持收敛为 macOS 与 Omarchy（Arch Linux），移除 Windows 支持。 / Platform support is now macOS and Omarchy (Arch Linux); Windows support has been removed.

## [3.0.0] - 2026-11-24

Music 用 Flutter 重写的第一个版本（当时仍用上游名称 YesPlayMusic）。

- 支持 macOS（Apple Silicon）、Windows 和 Linux。
- 本地音乐：扫描音乐文件夹，读取标签、封面和歌词。
- 插件：在线音乐源由插件提供，插件在沙箱里运行，能访问哪些网站、能不能启动本机程序都要事先声明。见 [插件开发指南](https://github.com/IBRANCE/Music/blob/main/docs/plugins.md)。
- 插件安装：设置 → 插件 里一键安装上游插件（Jellyfin、Emby、Plex、Subsonic），也可以粘贴 GitHub 仓库、Release 或 .zip 链接安装，或者从本地文件夹安装。
- 插件出错停掉时自动重启一次，还不行就在设置页显示原因。
- 首页、发现页、搜索、专辑、歌手、歌单、评论，由当前音乐源提供。
- 个人主页：账号资料、听歌排行、最常听的艺人和自己创建的歌单（需要插件支持）。
- 音乐库：歌曲、专辑（唱片架）、歌单、艺人（气泡），以及 Coverflow 浏览（专辑、艺人、歌曲）。
- 正在播放：逐行歌词和翻译、播放队列、相似歌曲。
- 预载下一首的播放地址和歌词；听过的在线歌曲缓存到本地，再听不用重新下载。
- 界面语言：简体中文、繁体中文、English、日本語、한국어、Deutsch、Français、Español、Русский。
- 系统「正在播放」和媒体键（macOS），跟随系统代理。
- 键盘快捷键。
- 无障碍：屏幕阅读器能读出按钮、开关和选中状态。
- 自动更新：macOS 和 Windows 自动检查更新、一键安装，Linux 在设置里提示新版本。
- AI 助手（MCP）：让 Claude、Cursor 等 AI Agent 帮你搜歌、播放、管理队列和歌单，在 设置 → MCP 里开启。
- 日志写进本地文件，设置 → 关于 里可以打开。
- 匿名使用统计，可以在 设置 → 关于 里关闭。

[Unreleased]: https://github.com/IBRANCE/Music/compare/v3.0.0...HEAD
[3.0.0]: https://github.com/IBRANCE/Music/tree/v3.0.0
