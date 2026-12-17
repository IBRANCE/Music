// Small helpers for dealing with the OS: user directories, opening folders or URLs.

import 'dart:io';

/// The user's home directory.
String get homeDir => Platform.environment['HOME'] ?? '';

/// Opens a folder, file or http(s) URL with the system default program.
void openExternal(String target) {
  final (cmd, args) = Platform.isMacOS
      ? ('open', [target])
      : ('xdg-open', [target]);
  Process.start(cmd, args, mode: ProcessStartMode.detached).ignore();
}
