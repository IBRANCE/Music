import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'data.dart';
import 'state.dart';

/// Publishes Now Playing and receives media commands via MPRemoteCommandCenter
/// on macOS.
class MediaSession {
  MediaSession(
    this.app, {
    @visibleForTesting MethodChannel? channel,
    @visibleForTesting bool? isMacOS,
  }) : _channel = channel ?? _defaultChannel,
       _isMacOS = isMacOS ?? Platform.isMacOS;
  final AppState app;

  static bool get supportsMediaKeys => Platform.isMacOS;

  static const _defaultChannel = MethodChannel('music/media');
  final MethodChannel _channel;
  final bool _isMacOS;
  bool get _supported => _isMacOS;
  Timer? _drift;

  // State last sent to the system; it extrapolates progress from the playback rate, so only resend on changes or when progress drifts.
  String? _key;
  bool? _playing;
  bool? _island;
  bool? _shuffle;
  bool? _repeat;
  double? _duration;
  double _sentPos = 0;
  DateTime _sentAt = DateTime(0);

  void attach() {
    if (!_supported) return;
    _channel.setMethodCallHandler(_onCommand);
    app.addListener(_sync);
    // Seeking and skipping don't always notify, so check progress every second
    _drift = Timer.periodic(const Duration(seconds: 1), (_) => _sync());
    _sync();
  }

  void detach() {
    if (!_supported) return;
    _drift?.cancel();
    app.removeListener(_sync);
    _channel.setMethodCallHandler(null);
  }

  void _sync() {
    final t = app.track;
    final pos = app.position;
    final duration = app.playbackDuration;
    final expected = _playing == true
        ? _sentPos + DateTime.now().difference(_sentAt).inMilliseconds / 1000
        : _sentPos;
    final trackChanged = t.key != _key;
    if (!trackChanged &&
        app.playing == _playing &&
        app.island == _island &&
        app.shuffle == _shuffle &&
        app.repeat == _repeat &&
        duration == _duration &&
        (pos - expected).abs() < 1.5) {
      return;
    }
    _key = t.key;
    _playing = app.playing;
    _island = app.island;
    _shuffle = app.shuffle;
    _repeat = app.repeat;
    _duration = duration;
    _sentPos = pos;
    _sentAt = DateTime.now();
    _send('update', {
      'title': t.title,
      'artist': t.artist,
      'album': t.album,
      'duration': duration,
      'position': pos,
      'playing': app.playing,
      'shuffle': app.shuffle,
      'repeat': app.repeat,
      // Dynamic Island toggle (native code in DynamicIsland.swift)
      'island': app.island,
      if (trackChanged) 'art': _art(t.cover),
    });
  }

  static String _art(String cover) =>
      cover.startsWith('http') || cover.startsWith('/') ? cover : '';

  Future<void> _send(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (_) {}
  }

  Future<void> _onCommand(MethodCall call) async {
    switch (call.method) {
      case 'play':
        if (!app.playing) app.togglePlay();
      case 'pause':
        if (app.playing) app.togglePlay();
      case 'stop':
        app.pause();
        app.seekTo(0);
      case 'toggle':
        app.togglePlay();
      case 'next':
        app.next();
      case 'previous':
        app.prev();
      case 'seek':
        final s = (call.arguments as num?)?.toDouble() ?? 0;
        app.seekTo(s);
      case 'shuffle':
        final target = call.arguments;
        if (target is bool) {
          if (app.shuffle != target) app.toggleShuffle();
        } else {
          app.toggleShuffle();
        }
      case 'repeat':
        final target = call.arguments;
        if (target is bool) {
          if (app.repeat != target) app.toggleRepeat();
        } else {
          app.toggleRepeat();
        }
      case 'like':
        if (!identical(app.track, Track.none)) app.toggleLike();
      case 'openNowPlaying':
        app.openNowPlaying();
    }
    _sync();
  }
}
