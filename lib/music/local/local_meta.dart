// Metadata completed for the local library from a plugin source: album covers
// and release dates that the files' tags don't have.
//
// Results are stored in supportDir/local_meta.json so the lookups happen once,
// and applying them needs no network: the local source only reads this map when
// it builds albums and tracks.

import 'dart:convert';
import 'dart:io';

import '../models.dart';

/// Folding for matching: lowercase, trim, collapse whitespace.
String fold(String s) => s.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

/// Artist folding also ignores punctuation and full-width brackets: tags say
/// `邓寓君(等什么君)`, the source says `邓寓君（等什么君）`.
String foldArtist(String s) =>
    fold(s.replaceAll(RegExp(r'[（）()\[\]【】]'), ''))
        .replaceAll(RegExp(r'[\s\-_.]'), '');

/// One completed field set for a local album or albumless song.
class LocalMetaEntry {
  const LocalMetaEntry({
    this.cover = '',
    this.released = '',
    this.tried = 0,
    this.aliasTried = 0,
  });

  /// The cover to show; empty if none was found. When set it replaces the
  /// file's own art, which is how a wrong embedded cover gets corrected.
  final String cover;

  /// Release date from the source: `2024-03-01`, `2024`, or empty.
  final String released;

  /// When this was looked up, epoch seconds; 0 if never. Negative results are
  /// stored too, so a song that can't be matched isn't searched again for a
  /// while.
  final int tried;

  /// When this entry was retried with an artist alias (a date was still
  /// missing). Entries from before alias lookups have 0 and are retried once.
  final int aliasTried;

  bool get isEmpty => cover.isEmpty && released.isEmpty;

  factory LocalMetaEntry.fromJson(Map<String, Object?> j) => LocalMetaEntry(
    cover: '${j['cover'] ?? ''}',
    released: '${j['released'] ?? ''}',
    tried: (j['tried'] as num? ?? 0).toInt(),
    aliasTried: (j['aliasTried'] as num? ?? 0).toInt(),
  );

  Map<String, Object?> toJson() => {
    if (cover.isNotEmpty) 'cover': cover,
    if (released.isNotEmpty) 'released': released,
    if (tried > 0) 'tried': tried,
    if (aliasTried > 0) 'aliasTried': aliasTried,
  };
}

/// The source's canonical artist name for a tag's spelling (A-Lin → 黄丽玲).
class ArtistAlias {
  const ArtistAlias({required this.name, required this.tried});

  /// Empty when the source has no usable artist for this name.
  final String name;
  final int tried;

  factory ArtistAlias.fromJson(Map<String, Object?> j) => ArtistAlias(
    name: '${j['name'] ?? ''}',
    tried: (j['tried'] as num? ?? 0).toInt(),
  );

  Map<String, Object?> toJson() => {
    if (name.isNotEmpty) 'name': name,
    if (tried > 0) 'tried': tried,
  };
}

class LocalMeta {
  final Map<String, LocalMetaEntry> albums = {};
  final Map<String, LocalMetaEntry> tracks = {};
  final Map<String, ArtistAlias> artists = {};

  LocalMetaEntry? album(String id) => albums[id];
  LocalMetaEntry? track(String key) => tracks[key];
  ArtistAlias? artist(String key) => artists[key];

  void setAlbum(String id, LocalMetaEntry e) => albums[id] = e;
  void setTrack(String key, LocalMetaEntry e) => tracks[key] = e;
  void setArtist(String key, ArtistAlias a) => artists[key] = a;

  int get length => albums.length + tracks.length;

  void load(String path) {
    albums.clear();
    tracks.clear();
    artists.clear();
    final f = File(path);
    if (!f.existsSync()) return;
    final j = jsonDecode(f.readAsStringSync());
    if (j is! Map) return;
    void read(String name, Map<String, LocalMetaEntry> into) {
      final raw = j[name];
      if (raw is! Map) return;
      for (final MapEntry(:key, :value) in raw.entries) {
        if (value is Map) {
          into['$key'] = LocalMetaEntry.fromJson(value.cast<String, Object?>());
        }
      }
    }

    read('albums', albums);
    read('tracks', tracks);
    final rawArtists = j['artists'];
    if (rawArtists is Map) {
      for (final MapEntry(:key, :value) in rawArtists.entries) {
        if (value is Map) {
          artists['$key'] = ArtistAlias.fromJson(value.cast<String, Object?>());
        }
      }
    }
  }

  void save(String path) {
    final f = File(path);
    f.parent.createSync(recursive: true);
    final tmp = File('$path.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'version': 2,
        'albums': {for (final e in albums.entries) e.key: e.value.toJson()},
        'tracks': {for (final e in tracks.entries) e.key: e.value.toJson()},
        'artists': {for (final e in artists.entries) e.key: e.value.toJson()},
      }),
      flush: true,
    );
    tmp.renameSync(path);
  }
}

/// The best album among [results] for [name] by [artist], or null.
///
/// Names and artists must agree after [fold] (one containing the other counts,
/// for tags with extra suffixes); a result with a full release date wins ties.
Album? matchAlbum(List<Album> results, String name, String artist) {
  final want = fold(name);
  if (want.isEmpty) return null;
  final wantArtist = fold(artist);
  Album? best;
  var bestScore = 0;
  for (final a in results) {
    final got = fold(a.name);
    var score = got == want
        ? 4
        : (got.contains(want) || want.contains(got))
        ? 1
        : 0;
    if (score == 0) continue;
    if (wantArtist.isNotEmpty) {
      final artists = [for (final x in a.artists) fold(x.name)];
      if (artists.contains(wantArtist)) {
        score += 4;
      } else if (artists.any(
        (x) =>
            x.isNotEmpty && (x.contains(wantArtist) || wantArtist.contains(x)),
      )) {
        score += 2;
      } else {
        continue;
      }
    }
    if (a.released.split('-').length >= 3) score += 1;
    if (score > bestScore) {
      best = a;
      bestScore = score;
    }
  }
  return best;
}

/// The best song among [results] for [title] by [artist], or null.
///
/// The title must match exactly after [fold]; the artist must match or contain
/// the wanted one, so a cover by another artist is rejected.
Track? matchTrack(List<Track> results, String title, String artist) {
  final want = fold(title);
  if (want.isEmpty) return null;
  final wantArtist = foldArtist(artist);
  for (final t in results) {
    if (fold(t.name) != want) continue;
    if (wantArtist.isEmpty) return t;
    final artists = [for (final x in t.artists) foldArtist(x.name)];
    if (artists.any(
      (x) =>
          x.isNotEmpty &&
          (x == wantArtist || x.contains(wantArtist) || wantArtist.contains(x)),
    )) {
      return t;
    }
  }
  return null;
}

/// Picks the source's name for a tag's artist. Sources rank the canonical
/// artist first (A-Lin → 黄丽玲, Mc Mong → MC 몽); an exact spelling further
/// down is often a duplicate or a fan account, so the first result wins. The
/// album/song match is still verified after this, so a bad alias is harmless.
String pickArtistAlias(List<Artist> results, String query) {
  if (query.trim().isEmpty || results.isEmpty) return '';
  return results.first.name;
}
