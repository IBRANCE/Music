# Third-Party Notices

English | [简体中文](THIRD_PARTY_NOTICES.zh-CN.md)

Music is licensed under the GNU General Public License v3.0 (see
[LICENSE](LICENSE)). It includes or links against the third-party components
listed below, which remain under their own licenses.

## Upstream project

Music is a community fork of [YesPlayMusic](https://github.com/qier222/YesPlayMusic).
YesPlayMusic, Copyright (c) qier222 and contributors, is released under the GNU
General Public License v3.0, and this fork is distributed under the same license.
This project is not affiliated with or endorsed by the upstream author; see
[docs/fork.md](docs/fork.md) for the fork relationship and trademark notes.

## Bundled in this repository

| Component | Location | License |
| --- | --- | --- |
| [QuickJS-ng](https://github.com/quickjs-ng/quickjs) v0.18.0 | `native/quickjs/` | MIT — see [native/quickjs/LICENSE](native/quickjs/LICENSE) |
| [Archivo](https://github.com/Omnibus-Type/Archivo) font family | `assets/fonts/` | SIL Open Font License 1.1 — see [assets/fonts/OFL.txt](assets/fonts/OFL.txt) |

## Linked at build time

| Component | Used for | License |
| --- | --- | --- |
| [Flutter](https://flutter.dev) engine and framework | UI | BSD 3-Clause |
| [media_kit](https://github.com/media-kit/media-kit) | Audio playback | MIT |
| [libmpv](https://mpv.io) (shipped by `media_kit_libs_*` on macOS and Windows; system library on Linux) | Audio decoding and output | LGPL-2.1-or-later |
| [FFmpeg](https://ffmpeg.org) (used by libmpv) | Audio decoding | LGPL-2.1-or-later |
| [pointycastle](https://pub.dev/packages/pointycastle) | Cryptography for plugins | MIT |
| [flutter_svg](https://pub.dev/packages/flutter_svg) | Icons | MIT |
| [qr_flutter](https://pub.dev/packages/qr_flutter) | Sign-in QR codes | BSD 3-Clause |
| [audio_metadata_reader](https://pub.dev/packages/audio_metadata_reader) | Reading tags of local music | MIT |
| [auto_updater](https://pub.dev/packages/auto_updater) | Automatic updates | MIT |
| [Sparkle](https://sparkle-project.org) (macOS) | Automatic updates | MIT |
| [WinSparkle](https://winsparkle.org) (Windows) | Automatic updates | MIT |

The full dependency list with exact versions is in [pubspec.lock](pubspec.lock).

## Trademarks

Music does not include any music service. Names of third-party music
services mentioned in this repository or in plugins are trademarks of their
respective owners and are used only to describe compatibility. "YesPlayMusic"
is the upstream project's name and mark and belongs to its owner; it is used
here only to describe where this fork comes from.
