import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/daily.dart';
import 'package:yesplaymusic/music/models.dart' as m;

m.Track song(
  String id, {
  String title = '',
  String artist = '',
  String album = '',
  String released = '',
  String added = '',
}) => m.Track(
  id: id,
  source: 'local',
  name: title.isEmpty ? 'Song $id' : title,
  artists: [
    m.Artist(id: 'ar:$id', name: artist.isEmpty ? 'Artist $id' : artist),
  ],
  album: m.Album(
    id: 'al:$id',
    name: album.isEmpty ? 'Album $id' : album,
    released: released,
  ),
  duration: 200000,
  added: added,
);

final _day = DateTime(2026, 11, 28, 9);

DailyMix build(
  List<m.Track> tracks, {
  List<Listen> listens = const [],
  Set<String> liked = const {},
  DateTime? now,
  int size = DailyMixer.defaultSize,
}) => DailyMixer.build(
  tracks: tracks,
  listens: listens,
  liked: liked,
  now: now ?? _day,
  size: size,
);

Listen listen(m.Track t, DateTime at, {int seconds = 200}) => Listen(
  key: t.key,
  title: t.name,
  artist: t.artists.isEmpty ? '' : t.artists.first.name,
  album: t.album.name,
  at: at,
  seconds: seconds,
);

void main() {
  test('the same day and inputs always give the same mix', () {
    final tracks = [
      for (var i = 0; i < 50; i++)
        song('$i', artist: 'A${i % 7}', album: 'B${i % 11}'),
    ];
    String keys(DailyMix mix) => mix.tracks.map((t) => t.key).join(',');
    expect(
      keys(build(tracks)),
      keys(build(tracks, now: _day.add(const Duration(hours: 3)))),
    );
  });

  test('songs released on this day in an earlier year lead the mix', () {
    final tracks = [
      for (var i = 0; i < 40; i++) song('$i', artist: 'A$i', album: 'B$i'),
      song(
        'today',
        title: 'Birthday',
        artist: 'Someone',
        album: 'Past',
        released: '2016-11-28',
      ),
      // Year only: January 1st from the tag parser must not match this day
      song(
        'year',
        title: 'Old Album',
        artist: 'Other',
        album: 'Old',
        released: '2016',
      ),
    ];
    final mix = build(tracks);
    final pick = mix.picks.firstWhere((p) => p.track.id == 'today');
    expect(pick.reason, DailyReason.onThisDay);
    expect(mix.picks.any((p) => p.track.id == 'year'), isFalse);
    expect(mix.picks.where((p) => p.reason == DailyReason.onThisDay).length, 1);
  });

  test('a song played often is picked, and a recently played one waits', () {
    final loved = song('loved', title: 'Loved', artist: 'Loved Artist');
    final fresh = song('fresh', title: 'Fresh', artist: 'Fresh Artist');
    final rested = song('rested', title: 'Rested', artist: 'Rested Artist');
    final listens = [
      for (var i = 0; i < 5; i++)
        listen(loved, _day.subtract(Duration(days: 20 + i))),
      // Played an hour ago: the mix should leave it for another day
      listen(fresh, _day.subtract(const Duration(hours: 1))),
    ];
    final mix = build([loved, fresh, rested], listens: listens, size: 2);
    final ids = mix.tracks.map((t) => t.id).toSet();
    expect(ids, contains('loved'));
    expect(ids, isNot(contains('fresh')));
    expect(
      mix.picks.firstWhere((p) => p.track.id == 'loved').reason,
      DailyReason.favorite,
    );
  });

  test('liked songs are picked and labelled', () {
    final liked = song('liked', title: 'Liked', artist: 'A');
    final other = song('other', title: 'Other', artist: 'B');
    final mix = build([liked, other], liked: {liked.key}, size: 1);
    expect(mix.tracks.single.id, 'liked');
    expect(mix.picks.single.reason, DailyReason.liked);
  });

  test('a song played a lot long ago says so', () {
    final old = song('old', title: 'Old', artist: 'A');
    final other = song('other', title: 'Other', artist: 'B');
    final listens = [
      for (var i = 0; i < 4; i++)
        listen(old, _day.subtract(Duration(days: 150 + i))),
    ];
    final mix = build([old, other], listens: listens, size: 2);
    expect(
      mix.picks.firstWhere((p) => p.track.id == 'old').reason,
      DailyReason.rediscover,
    );
  });

  test('new arrivals are picked and labelled', () {
    final fresh = song(
      'new',
      title: 'New',
      artist: 'A',
      added: '2026-11-25T10:00:00.000',
    );
    final other = song('other', title: 'Other', artist: 'B');
    final mix = build([fresh, other], size: 1);
    expect(mix.tracks.single.id, 'new');
    expect(mix.picks.single.reason, DailyReason.newArrival);
  });

  test('one artist cannot take over the mix', () {
    final tracks = [
      for (var i = 0; i < 10; i++)
        song('same$i', title: 'Same $i', artist: 'One Artist', album: 'B$i'),
      for (var i = 0; i < 10; i++)
        song('other$i', title: 'Other $i', artist: 'A$i', album: 'C$i'),
    ];
    final mix = build(tracks, size: 8);
    final byOne = mix.tracks.where((t) => t.artists.first.name == 'One Artist');
    expect(byOne.length, lessThanOrEqualTo(2));
    expect(mix.picks.length, 8);
  });

  test('the same song in two albums is only recommended once', () {
    final a = song('a', title: 'Duplicate', artist: 'A', album: 'One');
    final b = song('b', title: 'Duplicate', artist: 'A', album: 'Two');
    final mix = build([a, b], size: 2);
    expect(mix.picks.length, 1);
  });

  test('an empty library gives an empty mix', () {
    final mix = build(const []);
    expect(mix.isEmpty, isTrue);
    expect(mix.date, DateTime(2026, 11, 28));
  });

  group('ListenHistory', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ypm_listens_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('round-trips through the JSON file', () {
      final path = p.join(tmp.path, 'listens.json');
      final history = ListenHistory();
      final t = song('a', title: 'Title', artist: 'Artist', album: 'Album');
      // The file keeps whole seconds, so use a time that has none
      final at = DateTime.fromMillisecondsSinceEpoch(
        DateTime.now().millisecondsSinceEpoch ~/ 1000 * 1000,
      );
      history.add(listen(t, at));
      history.save(path);

      final raw = jsonDecode(File(path).readAsStringSync()) as Map;
      expect(raw['version'], 1);

      final back = ListenHistory()..load(path);
      expect(back.length, 1);
      final l = back.all.single;
      expect(l.key, t.key);
      expect(l.title, 'Title');
      expect(l.artist, 'Artist');
      expect(l.album, 'Album');
      expect(l.seconds, 200);
      expect(l.at, at);
    });

    test('a missing file is an empty history', () {
      final history = ListenHistory()..load(p.join(tmp.path, 'nope.json'));
      expect(history.length, 0);
    });

    test('keeps only the newest listens', () {
      final history = ListenHistory(capacity: 2);
      final t = song('a');
      for (var i = 0; i < 4; i++) {
        history.add(listen(t, DateTime(2026, 11, 20 + i)));
      }
      expect(history.length, 2);
      expect(history.all.map((l) => l.at.day), [22, 23]);
    });
  });
}
