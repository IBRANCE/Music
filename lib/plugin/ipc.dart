// host.ipc: lets a plugin connect to a local channel opened by another app on
// this computer (runs in the plugin isolate).
//
// The socket is looked up in the temp directories ($XDG_RUNTIME_DIR, $TMPDIR,
// $TMP, $TEMP, /tmp), e.g. Discord's discord-ipc-0. Only names listed in
// plugin.json's permissions.ipc may be used; * matches within one directory
// level, e.g. "discord-ipc-*", "snap.discord/discord-ipc-*".
//
// Reads and writes run one at a time in call order.

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// A name is segments of letters, digits and `. _ -` separated by `/`, with no
/// `..`.
bool ipcNameValid(String name) {
  if (!RegExp(r'^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$').hasMatch(name)) {
    return false;
  }
  return !name.split('/').any((s) => s == '.' || s == '..');
}

/// Whether [name] is within [allowed] (permissions.ipc).
bool ipcAllowed(String name, List<String> allowed) {
  if (!ipcNameValid(name)) return false;
  for (final e in allowed) {
    final re = RegExp('^${e.split('*').map(RegExp.escape).join('[^/]*')}\$');
    if (re.hasMatch(name)) return true;
  }
  return false;
}

/// Directories searched for sockets on Unix, in order.
List<String> ipcDirs([Map<String, String>? env]) {
  final e = env ?? Platform.environment;
  final out = <String>[];
  for (final k in ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP']) {
    final v = e[k];
    if (v != null && v.isNotEmpty && !out.contains(v)) out.add(v);
  }
  if (!out.contains('/tmp')) out.add('/tmp');
  return out;
}

abstract class IpcConnection {
  /// Connects to [name]; throws [SocketException] / [FileSystemException] when
  /// it's missing or refuses.
  static Future<IpcConnection> connect(String name) async {
    if (!ipcNameValid(name)) {
      throw FileSystemException('invalid ipc name', name);
    }
    Object? last;
    for (final d in ipcDirs()) {
      final path = p.join(d, name);
      if (FileSystemEntity.typeSync(path) !=
          FileSystemEntityType.unixDomainSock) {
        continue;
      }
      try {
        final s = await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
          timeout: const Duration(seconds: 3),
        );
        return _SocketConnection(s);
      } catch (e) {
        last = e;
      }
    }
    throw last ?? FileSystemException('not found', name);
  }

  /// Completes once the bytes are handed to the system.
  Future<void> write(Uint8List bytes);

  /// The next chunk received; null once the other side has closed.
  Future<Uint8List?> read();

  void close();
}

/// Queues reads and writes: each starts after the previous one finishes.
mixin _Queue {
  Future<void> _tail = Future.value();
  Future<T> _then<T>(Future<T> Function() f) {
    final r = _tail.then((_) => f());
    _tail = r.then((_) {}, onError: (_) {});
    return r;
  }
}

class _SocketConnection with _Queue implements IpcConnection {
  _SocketConnection(this._s) {
    _s.listen(
      (d) => _waiting.isNotEmpty
          ? _waiting.removeFirst().complete(d)
          : _got.add(d),
      onDone: _end,
      onError: (_) => _end(),
      cancelOnError: true,
    );
  }

  final Socket _s;
  final _got = Queue<Uint8List>();
  final _waiting = Queue<Completer<Uint8List?>>();
  bool _done = false;

  void _end() {
    _done = true;
    while (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete(null);
    }
  }

  @override
  Future<void> write(Uint8List bytes) => _then(() async {
    if (_done) throw const SocketException('ipc closed');
    _s.add(bytes);
    await _s.flush();
  });

  @override
  Future<Uint8List?> read() => _then(() {
    if (_got.isNotEmpty) return Future.value(_got.removeFirst());
    if (_done) return Future.value(null);
    final c = Completer<Uint8List?>();
    _waiting.add(c);
    return c.future;
  });

  @override
  void close() {
    _s.destroy();
    _end();
  }
}
