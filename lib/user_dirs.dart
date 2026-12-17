// Where user data lives, plus the one-time move from the pre-rename directories.
//
// The paths are plain functions of (os, home, environment) so every platform
// branch can be tested without touching the real filesystem.

import 'dart:io';

import 'package:path/path.dart' as p;

/// Directory name this app uses for its data and cache.
const dirName = 'Music';

/// Directory name used before the rebrand; only [migrateLegacyDir] refers to it.
const legacyDirName = 'YesPlayMusic';

/// App data directory (prefs, plugins, caches).
/// macOS: `~/Library/Application Support/<name>`; Windows: `%APPDATA%\<name>`;
/// otherwise `$XDG_DATA_HOME/<name>`, defaulting to `~/.local/share/<name>`.
String appDataDir({
  required String name,
  required String os,
  required String home,
  required Map<String, String> env,
}) {
  if (os == 'macos') {
    return p.join(home, 'Library', 'Application Support', name);
  }
  if (os == 'windows') return p.join(env['APPDATA'] ?? home, name);
  final xdg = env['XDG_DATA_HOME'] ?? '';
  return p.join(xdg.isNotEmpty ? xdg : p.join(home, '.local', 'share'), name);
}

/// Cache directory (audio and covers).
/// macOS: `~/Library/Caches/<name>`; Windows: `%LOCALAPPDATA%\<name>\Cache`;
/// otherwise `$XDG_CACHE_HOME/<name>`, defaulting to `~/.cache/<name>`.
String appCacheDir({
  required String name,
  required String os,
  required String home,
  required Map<String, String> env,
  required String temp,
}) {
  if (os == 'macos' && home.isNotEmpty) {
    return p.join(home, 'Library', 'Caches', name);
  }
  final localAppData = env['LOCALAPPDATA'] ?? '';
  if (os == 'windows' && localAppData.isNotEmpty) {
    return p.join(localAppData, name, 'Cache');
  }
  if (os == 'linux' && home.isNotEmpty) {
    final xdg = env['XDG_CACHE_HOME'] ?? '';
    return p.join(xdg.isNotEmpty ? xdg : p.join(home, '.cache'), name);
  }
  return p.join(temp, name);
}

/// (from, to) pairs of the legacy and current data and cache directories.
List<(String, String)> legacyMigrations({
  required String os,
  required String home,
  required Map<String, String> env,
  required String temp,
}) {
  String data(String name) =>
      appDataDir(name: name, os: os, home: home, env: env);
  String cache(String name) =>
      appCacheDir(name: name, os: os, home: home, env: env, temp: temp);
  return [
    (data(legacyDirName), data(dirName)),
    (cache(legacyDirName), cache(dirName)),
  ];
}

/// Moves [from] to [to] when [to] doesn't exist yet and [from] does.
/// Returns whether the move happened. Any failure (permissions, a different
/// filesystem, a running copy holding files) is swallowed, so startup simply
/// goes on with a fresh [to] directory.
bool migrateLegacyDir(String from, String to) {
  if (from == to) return false;
  try {
    if (!Directory(from).existsSync()) return false;
    if (Directory(to).existsSync()) return false;
    Directory(p.dirname(to)).createSync(recursive: true);
    Directory(from).renameSync(to);
    return true;
  } catch (_) {
    return false;
  }
}
