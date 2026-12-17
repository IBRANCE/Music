// Daily mix: one playlist of local songs per day, built from what the app
// knows locally.
//
// Signals:
// - taste: decayed play counts per song, artist and album, plus liked songs;
// - hot: what was played in the last two weeks, in this library;
// - on this day: songs released on the same month and day in earlier years;
// - arrivals: songs added recently;
// - rediscovery: songs played a lot before but not in months.
// There is no online source: the pool is the local library, and "hot" means
// hot for the listener, not on a chart.
//
// The mix is deterministic for a day (a stable hash breaks ties), and the app
// stores the day's picks so listening more doesn't reshuffle them.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'local/local_source.dart' show fold;
import 'models.dart';

/// One counted listen, recorded when a song has been listened to long enough
/// (the same rule scrobbling plugins get, see Scrobbler).
class Listen {
  const Listen({
    required this.key,
    required this.title,
    required this.artist,
    required this.at,
    this.album = '',
    this.seconds = 0,
  });

  /// [Track.key] of the song.
  final String key;
  final String title;

  /// The song's first credited artist.
  final String artist;
  final String album;

  /// When playback started.
  final DateTime at;

  /// How long it was actually listened to.
  final int seconds;

  factory Listen.fromJson(Map<String, Object?> j) => Listen(
    key: '${j['k'] ?? ''}',
    title: '${j['t'] ?? ''}',
    artist: '${j['a'] ?? ''}',
    album: '${j['b'] ?? ''}',
    at: DateTime.fromMillisecondsSinceEpoch(
      (j['at'] as num? ?? 0).toInt() * 1000,
    ).toLocal(),
    seconds: (j['s'] as num? ?? 0).toInt(),
  );

  /// Compact keys: the history can hold thousands of listens.
  Map<String, Object?> toJson() => {
    'k': key,
    't': title,
    if (artist.isNotEmpty) 'a': artist,
    if (album.isNotEmpty) 'b': album,
    'at': at.millisecondsSinceEpoch ~/ 1000,
    if (seconds > 0) 's': seconds,
  };
}

/// The local play history behind the daily mix, stored as JSON.
class ListenHistory {
  ListenHistory({
    this.capacity = 5000,
    this.maxAge = const Duration(days: 400),
  });

  /// Most listens kept; older ones are dropped first.
  final int capacity;

  /// Listens older than this are dropped.
  final Duration maxAge;

  final List<Listen> _listens = [];

  List<Listen> get all => List.unmodifiable(_listens);
  int get length => _listens.length;

  /// Reads a history file; a missing or broken file just means an empty history.
  void load(String path) {
    _listens.clear();
    final f = File(path);
    if (!f.existsSync()) return;
    final j = jsonDecode(f.readAsStringSync());
    final raw = j is Map ? j['listens'] : j;
    if (raw is! List) return;
    for (final x in raw) {
      if (x is Map) _listens.add(Listen.fromJson(x.cast<String, Object?>()));
    }
    _listens.sort((a, b) => a.at.compareTo(b.at));
    _trim(DateTime.now());
  }

  void save(String path) {
    final f = File(path);
    f.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'listens': [for (final l in _listens) l.toJson()],
      }),
      flush: true,
    );
    tmp.renameSync(path);
  }

  void add(Listen l) {
    _listens.add(l);
    _trim(l.at);
  }

  void clear() => _listens.clear();

  void _trim(DateTime now) {
    final cutoff = now.subtract(maxAge);
    _listens.removeWhere((l) => l.at.isBefore(cutoff));
    if (_listens.length > capacity) {
      _listens.removeRange(0, _listens.length - capacity);
    }
  }
}

/// Why a song is in the daily mix.
enum DailyReason {
  /// Released on this month and day in an earlier year.
  onThisDay,

  /// Played a lot before, not in months.
  rediscover,

  /// In the liked songs.
  liked,

  /// Played before, and the artist is one of the listener's favourites.
  favorite,

  /// Added to the library recently.
  newArrival,

  /// Played a lot in the last two weeks.
  trending,

  /// By an artist the listener plays, but this song was never played.
  discovery,

  /// Nothing above applies: the day's rotation across the library.
  rotation,
}

class DailyPick {
  const DailyPick({
    required this.track,
    required this.reason,
    required this.score,
  });

  final Track track;
  final DailyReason reason;
  final double score;
}

class DailyMix {
  const DailyMix({required this.date, required this.picks});

  /// Local midnight of the day the mix is for.
  final DateTime date;
  final List<DailyPick> picks;

  List<Track> get tracks => [for (final p in picks) p.track];
  bool get isEmpty => picks.isEmpty;
}

/// Builds a day's mix from the local library.
abstract final class DailyMixer {
  static const defaultSize = 30;

  /// Builds [size] songs for the day of [now]. The result only depends on the
  /// library, the listens and the date, so the same inputs give the same mix.
  static DailyMix build({
    required List<Track> tracks,
    required List<Listen> listens,
    required Set<String> liked,
    required DateTime now,
    int size = defaultSize,
  }) {
    final day = DateTime(now.year, now.month, now.day);
    if (tracks.isEmpty) return DailyMix(date: day, picks: const []);
    final seed = day.year * 10000 + day.month * 100 + day.day;
    final stats = _Stats.of(listens, now);

    // Score every song once.
    final scored = <_Scored>[];
    for (final t in tracks) {
      final s = _Score.of(t, stats, liked, day, seed);
      scored.add(s);
    }
    scored.sort((a, b) {
      final c = b.score.compareTo(a.score);
      return c != 0 ? c : a.track.key.compareTo(b.track.key);
    });

    // Pick with a per-artist and per-album cap so one album can't take over the
    // mix; each pass slowly lets more of the same artist in, only if needed to
    // fill the list.
    final target = math.min(size, tracks.length);
    final picks = <_Scored>[];
    final taken = <String>{};
    final seenNames = <String>{};
    final perArtist = <String, int>{};
    final perAlbum = <String, int>{};
    for (var cap = 2; picks.length < target && cap <= 4; cap++) {
      for (final s in scored) {
        if (picks.length >= target) break;
        if (taken.contains(s.track.key)) continue;
        if (s.nameKey.isNotEmpty && seenNames.contains(s.nameKey)) continue;
        if ((perArtist[s.artistKey] ?? 0) >= cap) continue;
        if (s.albumKey.isNotEmpty && (perAlbum[s.albumKey] ?? 0) >= cap) {
          continue;
        }
        taken.add(s.track.key);
        if (s.nameKey.isNotEmpty) seenNames.add(s.nameKey);
        perArtist[s.artistKey] = (perArtist[s.artistKey] ?? 0) + 1;
        perAlbum[s.albumKey] = (perAlbum[s.albumKey] ?? 0) + 1;
        picks.add(s);
      }
    }
    return DailyMix(
      date: day,
      picks: [
        for (final s in picks)
          DailyPick(track: s.track, reason: s.reason, score: s.score),
      ],
    );
  }

  /// The year, month and day a track's album came out, when only the year is
  /// known (or the date is missing) returns null.
  static DateTime? releasedOn(Track t) {
    final raw = t.album.released.trim();
    // A year-only tag parses as January 1st, which would match every January 1st
    if (raw.split('-').length < 3) return null;
    final d = DateTime.tryParse(raw);
    return d == null || d.year <= 0 ? null : d;
  }
}

// ───── Scoring ─────

/// Aggregate play counts, decayed so the recent past counts more.
class _Stats {
  _Stats();

  final byKey = <String, double>{};
  final countByKey = <String, int>{};
  final lastByKey = <String, DateTime>{};
  final byName = <String, double>{};
  final countByName = <String, int>{};
  final lastByName = <String, DateTime>{};
  final recentByKey = <String, double>{};
  final recentByName = <String, double>{};
  final byArtist = <String, double>{};
  final recentByArtist = <String, double>{};

  /// Half-life of the play counts, in days.
  static const _decay = 45.0;

  static _Stats of(List<Listen> listens, DateTime now) {
    final s = _Stats();
    for (final l in listens) {
      final age = now.difference(l.at);
      if (age.isNegative) continue;
      final days = age.inSeconds / Duration.secondsPerDay;
      final weight = math.exp(-days / _decay);
      s.byKey[l.key] = (s.byKey[l.key] ?? 0) + weight;
      s.countByKey[l.key] = (s.countByKey[l.key] ?? 0) + 1;
      final last = s.lastByKey[l.key];
      if (last == null || l.at.isAfter(last)) s.lastByKey[l.key] = l.at;
      final name = _nameKey(l.title, l.artist);
      if (name.isNotEmpty) {
        s.byName[name] = (s.byName[name] ?? 0) + weight;
        s.countByName[name] = (s.countByName[name] ?? 0) + 1;
        final n = s.lastByName[name];
        if (n == null || l.at.isAfter(n)) s.lastByName[name] = l.at;
      }
      final artist = fold(l.artist);
      if (artist.isNotEmpty) {
        s.byArtist[artist] = (s.byArtist[artist] ?? 0) + weight;
        if (days <= 14) {
          s.recentByArtist[artist] = (s.recentByArtist[artist] ?? 0) + weight;
        }
      }
      if (days <= 14) {
        s.recentByKey[l.key] = (s.recentByKey[l.key] ?? 0) + weight;
        if (name.isNotEmpty) {
          s.recentByName[name] = (s.recentByName[name] ?? 0) + weight;
        }
      }
    }
    return s;
  }
}

class _Scored {
  _Scored({
    required this.track,
    required this.score,
    required this.reason,
    required this.nameKey,
    required this.artistKey,
    required this.albumKey,
  });

  final Track track;
  final double score;
  final DailyReason reason;
  final String nameKey, artistKey, albumKey;
}

abstract final class _Score {
  static _Scored of(
    Track t,
    _Stats stats,
    Set<String> liked,
    DateTime day,
    int seed,
  ) {
    final name = _nameKey(t.name, _primaryArtist(t));
    final artistKeys = [
      for (final a in t.artists)
        if (fold(a.name).isNotEmpty) fold(a.name),
    ];
    final albumKey = t.album.name.isEmpty
        ? ''
        : '${fold(t.album.name)}\x01${fold(t.album.artists.isEmpty ? '' : t.album.artists.first.name)}';
    final artistKey = artistKeys.isEmpty ? albumKey : artistKeys.first;

    // Direct listens win; a listen from another source of the same song still
    // counts a little (the local copy is what gets recommended).
    final plays = math.max(
      stats.byKey[t.key] ?? 0,
      name.isEmpty ? 0.0 : (stats.byName[name] ?? 0) * 0.7,
    );
    final playsCount = math.max(
      stats.countByKey[t.key] ?? 0,
      name.isEmpty ? 0 : (stats.countByName[name] ?? 0),
    );
    final recent = math.max(
      stats.recentByKey[t.key] ?? 0,
      name.isEmpty ? 0.0 : stats.recentByName[name] ?? 0,
    );
    DateTime? last = stats.lastByKey[t.key];
    final byNameLast = name.isEmpty ? null : stats.lastByName[name];
    if (byNameLast != null && (last == null || byNameLast.isAfter(last))) {
      last = byNameLast;
    }
    final daysSince = last == null
        ? null
        : day.difference(DateTime(last.year, last.month, last.day)).inDays;
    final artistPlays = artistKeys.isEmpty
        ? 0.0
        : artistKeys.map((a) => stats.byArtist[a] ?? 0).reduce(math.max);
    final artistRecent = artistKeys.isEmpty
        ? 0.0
        : artistKeys.map((a) => stats.recentByArtist[a] ?? 0).reduce(math.max);

    final released = DailyMixer.releasedOn(t);
    final onThisDay =
        released != null &&
        released.month == day.month &&
        released.day == day.day &&
        released.year < day.year;
    final added = DateTime.tryParse(t.added)?.toLocal();
    final addedDays = added == null
        ? null
        : day.difference(DateTime(added.year, added.month, added.day)).inDays;
    final isLiked = liked.contains(t.key);

    var sum = 0.0;
    // Taste: songs and artists the listener plays, decayed over ~6 weeks
    sum += math.min(30.0, plays * 12);
    sum += math.min(24.0, artistPlays * 8);
    if (isLiked) sum += 16;
    // On this day in earlier years
    if (onThisDay) {
      sum += 50 + math.min(10.0, (day.year - released.year) * 1.0);
    }
    // Recent arrivals
    if (addedDays != null && addedDays >= 0 && addedDays <= 21) {
      sum += 18 * (1 - addedDays / 21);
    }
    // Hot in this library in the last two weeks
    sum += math.min(14.0, artistRecent * 10);
    // Played a lot before, forgotten since
    if (playsCount >= 3 && (daysSince == null || daysSince > 120)) sum += 16;
    // Songs never played are worth discovering
    if (playsCount == 0) sum += 5;
    // Songs played in the last days make room for others: what was played
    // today stays out, yesterday is borderline, after two days it's back
    if (daysSince != null && daysSince < 3) {
      sum -= 60 * (1 - daysSince / 3);
    }
    // A stable per-day shuffle: the mix changes each day without losing taste
    sum += 14 * _jitter(seed, t.key);

    final DailyReason reason;
    if (onThisDay) {
      reason = DailyReason.onThisDay;
    } else if (playsCount >= 3 && (daysSince == null || daysSince > 120)) {
      reason = DailyReason.rediscover;
    } else if (isLiked) {
      reason = DailyReason.liked;
    } else if (plays > 0) {
      reason = DailyReason.favorite;
    } else if (addedDays != null && addedDays >= 0 && addedDays <= 21) {
      reason = DailyReason.newArrival;
    } else if (recent > 0) {
      reason = DailyReason.trending;
    } else if (artistPlays > 0) {
      reason = DailyReason.discovery;
    } else {
      reason = DailyReason.rotation;
    }

    return _Scored(
      track: t,
      score: sum,
      reason: reason,
      nameKey: name,
      artistKey: artistKey,
      albumKey: albumKey,
    );
  }
}

String _primaryArtist(Track t) => t.artists.isEmpty ? '' : t.artists.first.name;

String _nameKey(String title, String artist) {
  final t = fold(title);
  if (t.isEmpty) return '';
  return '$t\x01${fold(artist)}';
}

/// FNV-1a over the day and song key, mapped to [0, 1).
double _jitter(int seed, String key) {
  final s = '$seed\x01$key';
  var h = 0x811c9dc5;
  for (var i = 0; i < s.length; i++) {
    h = (h ^ s.codeUnitAt(i)) & 0xFFFFFFFF;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h / 0x100000000;
}
