<div align="center">

# Music

**A good-looking desktop music player, with music sources provided by plugins**

macOS · Windows · Linux

[![Release](https://img.shields.io/github/v/release/IBRANCE/Music?style=flat-square&color=D6B0FA)](https://github.com/IBRANCE/Music/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/IBRANCE/Music/ci.yml?branch=main&style=flat-square&label=CI)](https://github.com/IBRANCE/Music/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-GPL--3.0-8FE3C0?style=flat-square)](./LICENSE)

English | [简体中文](README.zh-CN.md)

[Download](#download) · [Features](#features) · [Screenshots](#screenshots) · [Installing plugins](#installing-plugins) · [Writing plugins](#writing-plugins) · [AI assistants (MCP)](#ai-assistants-mcp) · [Building from source](#building-from-source)

</div>

> **About this fork.** Music is a community fork of [YesPlayMusic 3.0](https://github.com/qier222/YesPlayMusic), originally created by qier222 and released under GPL-3.0. This project is not affiliated with or endorsed by the upstream author, and "YesPlayMusic" and any related marks belong to their respective owners. See [docs/fork.md](docs/fork.md) for the fork relationship, trademarks and license obligations.

## What is this

Music is a desktop music player rewritten from scratch in Flutter. It continues the 3.0 line of YesPlayMusic, the upstream project created by qier222.
The pre-3.0 Electron implementation belongs to the upstream project's history and is not part of this repository.

It **ships with no online music service**: it plays local music out of the box, and online catalogs, playlists, lyrics, comments and so on all come from plugins. Plugins run in a sandbox built into the app; their manifests declare which websites, local app channels and programs they can access.

## Download

Download the package for your system from [Releases](https://github.com/IBRANCE/Music/releases/latest):

| System            | File                                          | Notes                                                                                      |
| ----------------- | --------------------------------------------- | ------------------------------------------------------------------------------------------ |
| macOS 12+ (Apple Silicon) | `Music-<version>-macos.dmg` | M-series chips |
| macOS 12+ (Intel) | `Music-<version>-macos-x64.dmg` | Not available in 3.0.0 |
| Windows 10/11 x64 | `Music-<version>-windows-x64-setup.exe` or `Music-<version>-windows-x64-portable.zip` | The installer is not code-signed; if SmartScreen warns, click "More info → Run anyway" |
| Linux x64 / arm64 | `Music-<version>-linux-x64.tar.gz` or `Music-<version>-linux-arm64.tar.gz` | Requires libmpv: `sudo apt install libmpv2` (`libmpv1` on older distributions) |

The 3.0.0 release does not include Intel Mac or Linux arm64 packages. The release workflow on `main` now supports both.

The macOS and Windows packages use Sparkle and WinSparkle for updates. On Linux and in source builds without these updaters, new versions are shown in Settings → About.

## Features

- **A record-shelf library**: albums stand on a shelf like book spines, sorted by title or release date; songs are grouped by the month they were added, and artists are shown as bubbles.
- **3D Coverflow**: flip through albums, playlists, songs and artists by dragging, scrolling or using the arrow keys, and click to play.
- **Colors from cover art**: the album and Now Playing pages take their background from the cover's dominant color; choose from 6 accent colors (Lilac, Sky, Mint, Sun, Rose, Flame).
- **Now Playing**: lyrics with translations, the play queue, similar songs and song comments, all on one page.
- **Local music**: scans your music folders and reads tags, embedded cover art and `.lrc` lyrics; supports FLAC, MP3, M4A, WAV, AIFF, OGG, OPUS, APE and more.
- **Multiple music sources**: local music and plugins that provide search or a library are separate music sources; click or right-click the avatar in the bottom-left corner to switch. Home, Explore, Search, albums, artists and playlists all come from the current source.
- **System integration**: Now Playing in the macOS Control Center and lock screen, media keys and headphone buttons; follows the system proxy.
- **Keyboard control**: common actions have shortcuts, which won't fire while you're typing.

On `main` (not yet released): gapless playback, ReplayGain volume normalization, a 10-band equalizer, a sleep timer and a macOS Dynamic Island mini player. Coverflow is at the right end of the Library tab row, and local folder scans show progress and can be canceled.

### Screenshots

<table>
  <tr>
    <td colspan="2" align="center"><img src="docs/screenshots/en/library_bcb62.webp" alt="Library" width="100%" /><br /><sub>Library: albums on a record shelf, with a release-date timeline below</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/en/coverflow_1d44c.webp" alt="Coverflow" width="100%" /><br /><sub>3D Coverflow</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/en/album_e416f.webp" alt="Album" width="100%" /><br /><sub>Album: background follows the cover's dominant color</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/en/now-playing_5f60c.webp" alt="Now Playing" width="100%" /><br /><sub>Now Playing: lyrics and translations</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/en/comments_d4007.webp" alt="Comments" width="100%" /><br /><sub>Now Playing: song comments</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/en/home_1ae93.webp" alt="Home" width="100%" /><br /><sub>Home: provided by the current music source</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/en/search_85da5.webp" alt="Search" width="100%" /><br /><sub>Search</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/en/playlist_9b24c.webp" alt="Playlist" width="100%" /><br /><sub>Playlist</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/en/artist_b34af.webp" alt="Artist" width="100%" /><br /><sub>Artist</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/screenshots/en/settings-general_93a1e.webp" alt="Settings" width="100%" /><br /><sub>Settings: 6 accent colors</sub></td>
    <td width="50%" align="center"><img src="docs/screenshots/en/settings-plugins_db41c.webp" alt="Plugins" width="100%" /><br /><sub>Settings: plugins</sub></td>
  </tr>
</table>

## Installing plugins

**Upstream plugins**

| Plugin   | For                                                                  |
| -------- | -------------------------------------------------------------------- |
| Emby     | Emby servers                                                         |
| Jellyfin | Jellyfin servers                                                     |
| Plex     | Plex servers                                                         |
| Subsonic | Navidrome, Gonic, Airsonic, Ampache and other Subsonic-compatible servers |
| WebDAV   | WebDAV servers: a NAS, Nextcloud, OpenList / AList and more (unreleased) |
| Last.fm | Scrobbling to Last.fm with your own API key (unreleased) |
| ListenBrainz | Scrobbling to ListenBrainz and compatible servers (unreleased) |
| Discord | Show what you're listening to on your Discord profile (unreleased) |

These are maintained in the upstream project's plugin repositories and are installed as third-party plugins.

**Third-party plugins**: search GitHub for the [`yesplaymusic-plugin`](https://github.com/topics/yesplaymusic-plugin) topic from the upstream plugin ecosystem. Please add this topic to your repository when you publish a plugin.

**How to install**: Settings → Plugins → Install Plugin. The plugins in the table above install with one click from their upstream repositories; for other third-party plugins, paste a GitHub repository, Release or .zip link, or install from a local folder. If the plugin provides a music source, click or right-click the avatar in the bottom-left corner to switch to it.

**Security**: installing a plugin means running someone else's code on your computer, so only install plugins you trust. The restrictions the app places on plugins are described in [SECURITY.md](SECURITY.md); the main ones are:

- each plugin runs in its own QuickJS sandbox, cannot read or write files or start processes directly, and has memory and time limits;
- it can only access the websites declared in `permissions.network`;
- it can only connect to local app channels declared in `permissions.ipc`;
- launching a program on your computer (such as `yt-dlp`) must be declared in the manifest and separately allowed by you in Settings.

## Writing plugins

A plugin is a `plugin.json` plus a JavaScript module; the app shows whatever features the exported functions provide.

Plugins lay out their own Home and Explore pages: the app has several built-in components (special-mode cards, horizontal card shelves, paged song grids, charts, card grids) that plugins can combine freely. If you need a different kind of component, please [open an issue](https://github.com/IBRANCE/Music/issues/new/choose).

See the [plugin development guide](docs/plugins.md) for the full API.

## AI assistants (MCP)

The app has a built-in MCP server that lets AI agents such as Claude and Cursor search for songs, play music, and manage the queue and playlists for you. Turn it on in Settings → MCP. By default it only listens on `127.0.0.1:18888`, and you can enable token authentication and read-only mode.

```json
{
  "mcpServers": {
    "music": { "url": "http://127.0.0.1:18888/mcp" }
  }
}
```

Clients that only support stdio can use the `bin/music_mcp_bridge.dart` bridge in this repository; the settings page can copy the configuration for you.

## Building from source

Requires Flutter 3.50 or later (Dart 3.14, which uses Build Hooks to compile the bundled QuickJS).

```sh
git clone https://github.com/IBRANCE/Music.git
cd Music
flutter pub get
flutter run -d macos      # or windows / linux
flutter test
```

Additional requirements per platform:

- **macOS**: Xcode and CocoaPods. See [Releasing](docs/releasing.md#build-packages-locally) to build a package for a specific architecture.
- **Windows**: Visual Studio 2022 with the "Desktop development with C++" workload
- **Linux**: `sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libmpv-dev`

On Linux arm64, install Flutter from its Git tag as [CI does](.github/workflows/ci.yml).

## Feedback

- Report problems and suggestions in [Issues](https://github.com/IBRANCE/Music/issues/new/choose).
- Report security issues privately; see [SECURITY.md](SECURITY.md).

## License

[GPL-3.0](LICENSE). Music is a community fork of YesPlayMusic, Copyright (c) qier222 and contributors, which is released under the same license. Third-party components and their licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md); see [CHANGELOG.md](CHANGELOG.md) for version history (in Chinese).
