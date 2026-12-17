// Local music source: scans folders the user picked and reads tags, covers and .lrc lyrics.
//
// ID conventions (meaningful only within this source):
//   song   = absolute file path
//   album  = 'al:' + album artist + '\x01' + album name (both case-folded)
//   artist = 'ar:' + artist name (folded)

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart' as tags;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../l10n/l10n.dart';
import '../../version.dart' show appVersion;
import '../lrc.dart';
import '../models.dart';
import '../source.dart';
import 'local_meta.dart';
import 'mp3_info.dart';

// Re-exported for callers that used fold() from this file (daily mix, playlists).
export 'local_meta.dart' show fold;

/// Extensions the local source can play → Stream.type.
const audioTypes = {
  '.mp3': 'mp3',
  '.flac': 'flac',
  '.m4a': 'm4a',
  '.mp4': 'm4a',
  '.aac': 'aac',
  '.ogg': 'ogg',
  '.opus': 'opus',
  '.wav': 'wav',
  '.aif': 'aiff',
  '.aiff': 'aiff',
  '.aifc': 'aiff',
  '.ape': 'ape',
};

/// Images in a folder treated as the album cover (case-insensitive).
const _coverNames = ['cover', 'folder', 'front', 'album', 'albumart'];
const _coverExts = ['.jpg', '.jpeg', '.png', '.webp'];

/// A song in the scan results. Only primitive types, so it can cross isolates.
class LocalEntry {
  LocalEntry({
    required this.path,
    required this.title,
    required this.artists,
    required this.album,
    required this.albumArtist,
    required this.year,
    required this.released,
    required this.disc,
    required this.number,
    required this.durationMs,
    required this.cover,
    required this.modified,
    required this.size,
  });

  final String path, title, album, cover;

  /// Filled in by [_fillAlbumArtists] after the scan when the tags don't have it.
  String albumArtist;
  final List<String> artists;
  final int year, disc, number, durationMs;

  /// Release date from the tags: `2024-03-01` when the tag has a full date,
  /// `2024` when only the year is known, empty if unknown. The daily mix uses
  /// the full date to find songs released on this day in earlier years.
  final String released;

  /// File mtime and size are enough to tell whether a cached entry is still valid.
  final DateTime modified;
  final int size;

  LocalEntry copyWith({String? cover}) => LocalEntry(
    path: path,
    title: title,
    artists: artists,
    album: album,
    albumArtist: albumArtist,
    year: year,
    released: released,
    disc: disc,
    number: number,
    durationMs: durationMs,
    cover: cover ?? this.cover,
    modified: modified,
    size: size,
  );
}

Map<String, dynamic> _entryToJson(LocalEntry e) => {
  'path': e.path,
  'title': e.title,
  'artists': e.artists,
  'album': e.album,
  'albumArtist': e.albumArtist,
  'year': e.year,
  'released': e.released,
  'disc': e.disc,
  'number': e.number,
  'durationMs': e.durationMs,
  'cover': e.cover,
  'modified': e.modified.toIso8601String(),
  'size': e.size,
};

LocalEntry _entryFromJson(Map<String, dynamic> j) => LocalEntry(
  path: j['path'] as String,
  title: j['title'] as String,
  artists: [for (final x in j['artists'] as List) '$x'],
  album: j['album'] as String,
  albumArtist: j['albumArtist'] as String,
  year: j['year'] as int,
  released: _releasedFromJson(j),
  disc: j['disc'] as int,
  number: j['number'] as int,
  durationMs: j['durationMs'] as int,
  cover: j['cover'] as String,
  modified: DateTime.parse(j['modified'] as String),
  size: j['size'] as int,
);

class LocalSource extends Source {
  /// [folders]: folders to scan; [cacheDir]: where covers extracted from tags are stored.
  /// [indexFile]: optional persistent index so unchanged files skip tag parsing.
  /// [forceRescan]: ignore the index and read every tag.
  /// [meta]: covers and release dates completed from a plugin source; read live,
  /// so updates apply without a rescan.
  LocalSource({
    required this.folders,
    required this.cacheDir,
    this.indexFile,
    this.forceRescan = false,
    this.meta,
  });

  final List<String> folders;
  final String cacheDir;
  final String? indexFile;
  final bool forceRescan;
  final LocalMeta? meta;

  static const _indexSchema = 2;

  List<String> get _normalizedFolders => [
    for (final f in {for (final f in folders) p.normalize(f)}) f,
  ];

  @override
  SourceInfo get info => SourceInfo(
    id: 'local',
    name: L.sourceLocal,
    navigation: [NavItem(builtin: 'home', title: L.sourceLocal, icon: 'note')],
  );

  @override
  final Set<String> ops = const {
    Op.home,
    Op.search,
    Op.library,
    Op.album,
    Op.artist,
    Op.lyrics,
    Op.stream,
  };

  List<LocalEntry> _entries = const [];
  Map<String, LocalEntry> _byPath = const {};
  Map<String, List<LocalEntry>> _byAlbum = const {};
  Map<String, List<LocalEntry>> _byArtist = const {};
  Map<String, List<LocalEntry>> _byAlbumArtist = const {};

  /// When the album was added: the modification time of its newest file.
  Map<String, String> _albumAdded = const {};

  /// Release date per album: a full date if any track's tag has one, otherwise
  /// the year of the first track that knows it.
  Map<String, String> _albumReleased = const {};

  List<LocalEntry> get entries => _entries;
  int get trackCount => _entries.length;

  /// How long a folder may go without progress before its scan is abandoned. Calls like listing a
  /// directory or reading a file are synchronous, so on a stuck network drive they can block forever.
  static const stallTimeout = Duration(seconds: 30);

  final _cancel = Completer<void>();

  /// Folders skipped by the last [scan] because they couldn't be read or stopped making progress.
  List<String> unreadable = const [];

  /// Stops a running [scan]: it throws [ScanCancelled] and the index stays as it was.
  void cancelScan() {
    if (!_cancel.isCompleted) _cancel.complete();
  }

  /// Cached entries from the last full scan, only when folders/app version match.
  Map<String, LocalEntry> _loadIndex() {
    final file = indexFile;
    if (file == null || forceRescan) return const {};
    try {
      final doc =
          jsonDecode(File(file).readAsStringSync()) as Map<String, dynamic>;
      if (doc['schema'] != _indexSchema ||
          doc['appVersion'] != appVersion ||
          doc['folders'] is! List) {
        return const {};
      }
      final savedFolders = [for (final x in doc['folders'] as List) '$x'];
      final current = _normalizedFolders;
      if (savedFolders.length != current.length ||
          !savedFolders.every((f) => current.contains(f))) {
        return const {};
      }
      final entries = doc['entries'];
      if (entries is! List) return const {};
      return {
        for (final x in entries)
          if (x is Map<String, dynamic>)
            (x['path'] as String): _entryFromJson(x),
      };
    } catch (_) {
      // Missing, truncated or from an older build: just do a full scan.
      return const {};
    }
  }

  void _saveIndex(List<LocalEntry> list) {
    final file = indexFile;
    if (file == null) return;
    try {
      final doc = <String, dynamic>{
        'schema': _indexSchema,
        'appVersion': appVersion,
        'folders': _normalizedFolders,
        'entries': [for (final e in list) _entryToJson(e)],
      };
      final f = File(file);
      f.parent.createSync(recursive: true);
      final tmp = File('$file.tmp');
      tmp.writeAsStringSync(jsonEncode(doc), flush: true);
      tmp.renameSync(file);
    } catch (_) {
      // The index is only an optimization; a failed write must not break playback.
    }
  }

  /// Rescans all folders. Reading tags is synchronous IO, so each folder runs in its own
  /// background isolate. A folder that fails or stalls for [stall] is skipped and listed in
  /// [unreadable]; the others still make it into the index. [onProgress] gets the number of files read so far.
  Future<void> scan({
    void Function(int files)? onProgress,
    Duration stall = stallTimeout,
  }) async {
    final folders = {for (final f in this.folders) p.normalize(f)};
    final cached = _loadIndex();
    var done = 0;
    final results = await Future.wait([
      for (final folder in folders)
        _scanFolder(
          folder,
          cacheDir,
          stall,
          _cancel.future,
          () {
            onProgress?.call(++done);
          },
          [
            for (final e in cached.values)
              if (p.isWithin(folder, e.path)) e,
          ],
        ),
    ]);
    if (_cancel.isCompleted) throw ScanCancelled();
    final failed = <String>[];
    final seen = <String>{};
    final list = <LocalEntry>[];
    for (final (i, folder) in folders.indexed) {
      final r = results[i];
      if (r == null) {
        failed.add(folder);
        continue;
      }
      for (final e in r) {
        if (seen.add(e.path)) list.add(e);
      }
    }
    _fillAlbumArtists(list);
    unreadable = failed;
    _index(list);
    _saveIndex(list);
  }

  void _index(List<LocalEntry> list) {
    _entries = list;
    _byPath = {for (final e in list) e.path: e};
    final byAlbum = <String, List<LocalEntry>>{};
    final byArtist = <String, List<LocalEntry>>{};
    final byAlbumArtist = <String, List<LocalEntry>>{};
    for (final e in list) {
      if (e.album.isNotEmpty) {
        (byAlbum[albumId(e)] ??= []).add(e);
        if (e.albumArtist.isNotEmpty) {
          (byAlbumArtist[artistId(e.albumArtist)] ??= []).add(e);
        }
      }
      for (final a in e.artists) {
        (byArtist[artistId(a)] ??= []).add(e);
      }
    }
    for (final ts in byAlbum.values) {
      ts.sort((a, b) {
        final c = a.disc.compareTo(b.disc);
        if (c != 0) return c;
        final n = a.number.compareTo(b.number);
        return n != 0 ? n : a.path.compareTo(b.path);
      });
    }
    _byAlbum = byAlbum;
    _byArtist = byArtist;
    _byAlbumArtist = byAlbumArtist;
    _albumAdded = {
      for (final MapEntry(:key, :value) in byAlbum.entries)
        key: value
            .map((e) => e.modified)
            .reduce((a, b) => a.isAfter(b) ? a : b)
            .toIso8601String(),
    };
    _albumReleased = {
      for (final MapEntry(:key, :value) in byAlbum.entries)
        // The longest string is the most precise date (2024-03-01 beats 2024)
        key: value
            .map((e) => e.released)
            .reduce((a, b) => b.length > a.length ? b : a),
    };
  }

  static String albumId(LocalEntry e) =>
      'al:${fold(e.albumArtist)}\x01${fold(e.album)}';
  static String artistId(String name) => 'ar:${fold(name)}';

  /// Local paths become file URIs; URLs completed from a plugin source (album
  /// covers) are already URIs and pass through.
  String _uri(String path) {
    if (path.isEmpty) return '';
    if (path.startsWith('http://') ||
        path.startsWith('https://') ||
        path.startsWith('file://')) {
      return path;
    }
    return Uri.file(path).toString();
  }

  String _albumCover(LocalEntry e) {
    // A completed cover wins: it's either the only one or a correction
    final completed = meta?.album(albumId(e))?.cover ?? '';
    if (completed.isNotEmpty) return completed;
    if (e.cover.isNotEmpty) return e.cover;
    for (final track in _byAlbum[albumId(e)] ?? const <LocalEntry>[]) {
      if (track.cover.isNotEmpty) return track.cover;
    }
    return '';
  }

  /// Key for the cover and date completed for an albumless song.
  static String trackKey(LocalEntry e) {
    final artist = e.artists.isNotEmpty ? e.artists.first : e.albumArtist;
    return '${fold(e.title)}\x01${fold(artist)}';
  }

  Album _album(LocalEntry e, {bool withAlbumCover = false}) {
    if (e.album.isEmpty) return const Album(id: '', name: '');
    final id = albumId(e);
    final completed = meta?.album(id);
    // A completed cover can be a correction, so it beats the file's art;
    // otherwise album summaries and pages can use a sibling file's cover.
    final doneCover = completed?.cover ?? '';
    final local = withAlbumCover ? _albumCover(e) : e.cover;
    final cover = doneCover.isNotEmpty ? doneCover : local;
    // A full date from the source beats a year-only tag; a full tag date stays
    var released = _albumReleased[id] ?? '';
    final done = completed?.released ?? '';
    if (done.isNotEmpty && done.length > released.length) released = done;
    return Album(
      id: id,
      name: e.album,
      imageUrl: _uri(cover),
      artists: e.albumArtist.isEmpty
          ? const []
          : [Artist(id: artistId(e.albumArtist), name: e.albumArtist)],
      released: released,
      added: _albumAdded[id] ?? '',
    );
  }

  Track track(LocalEntry e) {
    final album = e.album.isNotEmpty ? _album(e) : _albumless(e);
    return Track(
      id: e.path,
      source: id,
      name: e.title,
      artists: [for (final a in e.artists) Artist(id: artistId(a), name: a)],
      album: album,
      duration: e.durationMs,
      added: e.modified.toIso8601String(),
    );
  }

  /// A song with no album tag still gets a cover and release date when one was
  /// completed, kept on an album object with an empty id so nothing treats it
  /// as a real album.
  Album _albumless(LocalEntry e) {
    final completed = meta?.track(trackKey(e));
    final done = completed?.cover ?? '';
    final cover = done.isNotEmpty ? done : e.cover;
    return Album(
      id: '',
      name: '',
      imageUrl: _uri(cover),
      released: completed?.released ?? e.released,
    );
  }

  List<Album> _albums(Iterable<LocalEntry> es) {
    final seen = <String>{};
    return [
      for (final e in es)
        if (e.album.isNotEmpty && seen.add(albumId(e)))
          _album(e, withAlbumCover: true),
    ];
  }

  List<Artist> _artists() {
    final names = <String, String>{};
    for (final e in _entries) {
      for (final a in e.artists) {
        names.putIfAbsent(artistId(a), () => a);
      }
    }
    final list = [
      for (final m in names.entries) Artist(id: m.key, name: m.value),
    ];
    list.sort((a, b) => fold(a.name).compareTo(fold(b.name)));
    return list;
  }

  @override
  Future<Browse> home() async {
    final recent = List.of(_entries)
      ..sort((a, b) => b.modified.compareTo(a.modified));
    final albums = _albums(_entries)
      ..sort((a, b) => fold(a.name).compareTo(fold(b.name)));
    return Browse(
      title: L.sourceLocal,
      subtitle: L.countSongs(trackCount),
      sections: [
        Section(
          title: L.localRecentlyAdded,
          tracks: [for (final e in recent.take(30)) track(e)],
          empty: L.localEmptyHint,
        ),
        Section(title: L.tabAlbums, albums: albums),
        Section(title: L.tabArtists, artists: _artists()),
      ],
    );
  }

  static const pageSize = 50;

  @override
  Future<SearchResult> search(
    String query,
    SearchKind kind, {
    int offset = 0,
  }) async {
    final q = fold(query);
    if (q.isEmpty) return const SearchResult();
    bool hit(String s) => fold(s).contains(q);

    List<T> page<T>(List<T> all) => all.skip(offset).take(pageSize).toList();
    bool more(int n) => offset + pageSize < n;

    switch (kind) {
      case SearchKind.tracks:
        final all = [
          for (final e in _entries)
            if (hit(e.title) || e.artists.any(hit) || hit(e.album)) e,
        ];
        return SearchResult(
          tracks: page(all).map(track).toList(),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.albums:
        final all = _albums(
          _entries.where((e) => hit(e.album) || hit(e.albumArtist)),
        );
        return SearchResult(
          albums: page(all),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.artists:
        final all = _artists().where((a) => hit(a.name)).toList();
        return SearchResult(
          artists: page(all),
          more: more(all.length),
          total: all.length,
        );
      case SearchKind.playlists:
      case SearchKind.shows:
        return const SearchResult();
    }
  }

  /// The whole local library is returned at once.
  @override
  Future<SearchResult> library(SearchKind kind, {int offset = 0}) async {
    if (offset > 0) return const SearchResult();
    return switch (kind) {
      SearchKind.tracks => SearchResult(tracks: _entries.map(track).toList()),
      SearchKind.albums => SearchResult(albums: _albums(_entries)),
      SearchKind.artists => SearchResult(artists: _artists()),
      _ => const SearchResult(),
    };
  }

  @override
  Future<AlbumPage> album(String id) async {
    final es = _byAlbum[id];
    if (es == null) throw SourceError(SourceErrorKind.failed, L.albumNotFound);
    return AlbumPage(
      album: _album(es.first, withAlbumCover: true),
      tracks: es.map(track).toList(),
    );
  }

  @override
  Future<ArtistPage> artist(String id) async {
    final es = _byArtist[id] ?? const [];
    final albumEs = _byAlbumArtist[id] ?? const [];
    if (es.isEmpty && albumEs.isEmpty) {
      throw SourceError(SourceErrorKind.failed, L.localArtistNotFound);
    }
    final name = es.isNotEmpty
        ? es.first.artists.firstWhere((a) => artistId(a) == id)
        : albumEs.first.albumArtist;
    final albums = _albums([...es, ...albumEs])
      ..sort((a, b) => b.released.compareTo(a.released));
    return ArtistPage(
      artist: Artist(id: id, name: name),
      tracks: es.map(track).toList(),
      albums: albums,
    );
  }

  @override
  Future<AudioStream> stream(String id, {String quality = 'high'}) async {
    final e = _byPath[id];
    if (e == null || !File(id).existsSync()) {
      throw SourceError(SourceErrorKind.unavailable, L.localFileMovedOrDeleted);
    }
    return AudioStream(
      url: Uri.file(id).toString(),
      type: audioTypes[p.extension(id).toLowerCase()] ?? '',
      quality: 'lossless',
      size: File(id).lengthSync(),
    );
  }

  /// Looks for a .lrc with the same name (and a .trans.lrc translation) first, then lyrics embedded in the tags.
  @override
  Future<Lyrics> lyrics(String id) => Isolate.run(() {
    final base = p.withoutExtension(id);
    final lrc = _readSidecar(base, '.lrc');
    if (lrc != null) {
      return Lyrics(
        lrc: lrc,
        translation: _readSidecar(base, '.trans.lrc') ?? '',
      );
    }
    final String embedded;
    try {
      embedded = tags.readMetadata(File(id)).lyrics ?? '';
    } catch (_) {
      return const Lyrics();
    }
    // Embedded lyrics may be plain text (no timestamps); then treat it as having no line-by-line lyrics.
    if (parseLrc(embedded).isEmpty) return const Lyrics();
    return Lyrics(lrc: embedded);
  });

  static String? _readSidecar(String base, String extension) {
    final exactPath = '$base$extension';
    final exact = _readText(exactPath);
    if (exact != null) return exact;

    final stem = p.basename(base);
    try {
      for (final entry in Directory(
        p.dirname(base),
      ).listSync(followLinks: false)) {
        final name = p.basename(entry.path);
        if (name == '$stem$extension' || !name.startsWith(stem)) continue;
        if (name.substring(stem.length).toLowerCase() != extension) continue;
        final text = _readText(entry.path);
        if (text != null) return text;
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  static String? _readText(String path) {
    final f = File(path);
    try {
      if (!f.existsSync()) return null;
      final bytes = f.readAsBytesSync();
      if (bytes.length >= 2) {
        final data = ByteData.sublistView(bytes);
        final endian = switch (data.getUint16(0)) {
          0xfffe => Endian.little,
          0xfeff => Endian.big,
          _ => null,
        };
        if (endian != null) {
          final text = String.fromCharCodes([
            for (var i = 2; i + 1 < bytes.length; i += 2)
              data.getUint16(i, endian),
            if (bytes.length.isOdd) 0xfffd,
          ]);
          return String.fromCharCodes(
            text.runes.map((r) => r >= 0xd800 && r <= 0xdfff ? 0xfffd : r),
          );
        }
      }
      final hasUtf8Bom =
          bytes.length >= 3 &&
          bytes[0] == 0xef &&
          bytes[1] == 0xbb &&
          bytes[2] == 0xbf;
      return utf8.decode(bytes, allowMalformed: hasUtf8Bom);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null; // non-UTF-8 LRC (e.g. GBK) isn't supported yet
    }
  }
}

// ───────────── Scanning (runs in background isolates) ─────────────

/// Thrown by [LocalSource.scan] after [LocalSource.cancelScan].
class ScanCancelled implements Exception {}

/// Worker → main isolate: the finished folder.
class _Done {
  const _Done(this.entries);
  final List<LocalEntry> entries;
}

/// Scans one folder in its own isolate. Returns null when it fails or makes no progress for [stall];
/// the isolate is killed then, since a call blocked on IO can't be interrupted any other way.
Future<List<LocalEntry>?> _scanFolder(
  String folder,
  String cacheDir,
  Duration stall,
  Future<void> cancel,
  void Function() onFile,
  List<LocalEntry> cached,
) async {
  final port = ReceivePort();
  final result = Completer<List<LocalEntry>?>();
  Isolate? iso;
  Timer? watchdog;
  void finish(List<LocalEntry>? r) {
    if (result.isCompleted) return;
    watchdog?.cancel();
    port.close();
    iso?.kill(priority: Isolate.immediate);
    result.complete(r);
  }

  void arm() {
    watchdog?.cancel();
    watchdog = Timer(stall, () => finish(null));
  }

  unawaited(cancel.then((_) => finish(null)));
  arm();
  port.listen((msg) {
    switch (msg) {
      case _Done(:final entries):
        finish(entries);
      case 1:
        onFile();
        arm();
      case 0:
        arm();
      default:
        finish(null); // uncaught error (a [message, stack] list) or exit without a result (null)
    }
  });
  try {
    iso = await Isolate.spawn(
      _folderWorker,
      (port.sendPort, folder, cacheDir, cached),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    if (result.isCompleted) iso.kill(priority: Isolate.immediate);
  } catch (_) {
    finish(null);
  }
  return result.future;
}

/// Runs in the worker isolate. Sends 0 for each directory listed and 1 for each file read
/// (both reset the watchdog), then [_Done] with every recognised audio file. Files whose tags
/// can't be read are included too, falling back to the file name.
void _folderWorker((SendPort, String, String, List<LocalEntry>) args) {
  final (out, folder, cacheDir, cached) = args;
  final root = Directory(folder);
  // A missing folder (e.g. an unplugged drive or a default that doesn't exist) is just empty.
  if (!root.existsSync()) return out.send(const _Done([]));
  final files = <File>[];
  _walk(root, files, () => out.send(0), isRoot: true);
  files.sort((a, b) => a.path.compareTo(b.path));
  final folderCovers = <String, String>{};
  final tagCovers = <String, String>{}; // album key → extracted cover
  final cachedByPath = {for (final e in cached) e.path: e};
  String coverIn(String dir) =>
      folderCovers.putIfAbsent(dir, () => _folderCover(dir));
  final entries = <LocalEntry>[];
  for (final f in files) {
    final path = p.normalize(f.absolute.path);
    final st = f.statSync();
    final c = cachedByPath[path];
    if (c != null && c.size == st.size && c.modified == st.modified) {
      // Tags didn't change. Folder covers are cheap to re-check and may have
      // been replaced, so keep the cached tag cover only when no folder cover exists.
      final dir = p.dirname(path);
      final (folder: albumFolder, disc: _) = _albumLocation(dir);
      var cover = coverIn(dir);
      if (cover.isEmpty && albumFolder != dir) cover = coverIn(albumFolder);
      entries.add(c.copyWith(cover: cover.isEmpty ? c.cover : cover));
    } else {
      entries.add(_entry(f, path, cacheDir, folderCovers, tagCovers));
    }
    out.send(1);
  }
  out.send(_Done(entries));
}

/// Collects audio files under [dir]. An unreadable subfolder is skipped; an unreadable root throws.
void _walk(
  Directory dir,
  List<File> out,
  void Function() onDir, {
  bool isRoot = false,
}) {
  final List<FileSystemEntity> items;
  try {
    items = dir.listSync(followLinks: false);
  } on FileSystemException {
    if (isRoot) rethrow;
    return;
  }
  onDir();
  for (final e in items) {
    if (e is Directory) {
      _walk(e, out, onDir);
    } else if (e is File &&
        audioTypes.containsKey(p.extension(e.path).toLowerCase()) &&
        // macOS resource fork files
        !p.basename(e.path).startsWith('._')) {
      out.add(e);
    }
  }
}

final _discFolder = RegExp(r'^(?:cd|disc|disk)\s*(\d+)$', caseSensitive: false);

({String folder, int? disc}) _albumLocation(String dir) {
  final number = _discFolder.firstMatch(p.basename(dir))?.group(1);
  return number == null
      ? (folder: dir, disc: null)
      : (folder: p.dirname(dir), disc: int.tryParse(number));
}

/// The folder an album lives in. Per-disc subfolders like CD1 or Disc 2 count as the parent,
/// so multi-disc albums aren't split.
String albumDir(String path) => _albumLocation(p.dirname(path)).folder;

/// Fill missing album artists from an unambiguous tag in the same folder and album.
/// Otherwise, use the most frequent track artist among the untagged tracks so compilations stay together.
void _fillAlbumArtists(List<LocalEntry> entries) {
  final groups = <(String, String), List<LocalEntry>>{};
  for (final e in entries) {
    if (e.album.isEmpty) continue;
    (groups[(albumDir(e.path), fold(e.album))] ??= []).add(e);
  }
  for (final g in groups.values) {
    final tagged = <String, String>{};
    final untagged = <LocalEntry>[];
    final counts = <String, int>{};
    for (final e in g) {
      if (e.albumArtist.isNotEmpty) {
        tagged.putIfAbsent(fold(e.albumArtist), () => e.albumArtist);
      } else {
        untagged.add(e);
        if (e.artists.isNotEmpty) {
          counts[e.artists.first] = (counts[e.artists.first] ?? 0) + 1;
        }
      }
    }
    final artist = tagged.length == 1
        ? tagged.values.single
        : counts.isEmpty
        ? ''
        : counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    for (final e in untagged) {
      e.albumArtist = artist;
    }
  }
}

tags.AudioMetadata _readScanMetadata(File file) {
  // The generic MP3 mapping treats TPE2 as the track artist. The public
  // format-specific metadata keeps TPE1 and TPE2 separate.
  final mp3 = p.extension(file.path).toLowerCase() == '.mp3'
      ? tags.readAllMetadata(file, getImage: true)
      : null;
  if (mp3 is tags.Mp3Metadata) {
    return tags.AudioMetadata(
        file: file,
        title: mp3.songName,
        artist: _clean(mp3.leadPerformer) ?? mp3.originalArtist,
        album: mp3.album,
        albumArtist: mp3.bandOrOrchestra,
        year: DateTime(mp3.originalReleaseYear ?? mp3.year ?? 0),
        discNumber: mp3.discNumber,
        trackNumber: mp3.trackNumber,
        duration: mp3.duration,
      )
      ..pictures = mp3.pictures
      ..performers.addAll(mp3.customMetadata['GUEST ARTIST']?.split('/') ?? []);
  }
  return tags.readMetadata(file, getImage: true);
}

LocalEntry _entry(
  File f,
  String path,
  String cacheDir,
  Map<String, String> folderCovers,
  Map<String, String> tagCovers,
) {
  tags.AudioMetadata? m;
  final st = f.statSync();
  try {
    m = _readScanMetadata(f);
  } catch (_) {
    m = null;
  }

  final (fileArtist, fileTitle) = _fromFilename(
    p.basenameWithoutExtension(path),
  );
  final title = _clean(m?.title) ?? fileTitle;
  var artists = splitArtists(_clean(m?.artist) ?? '');
  if (artists.isEmpty && m != null) {
    artists = [for (final s in m.performers) ...splitArtists(s)];
  }
  if (artists.isEmpty && fileArtist.isNotEmpty) artists = [fileArtist];
  final album = _clean(m?.album) ?? '';
  final albumArtist = _clean(m?.albumArtist) ?? '';

  final isMp3 = p.extension(path).toLowerCase() == '.mp3';
  final duration = (isMp3 ? infoHeaderDuration(f) : null) ?? m?.duration;

  final dir = p.dirname(path);
  final (folder: albumFolder, disc: folderDisc) = _albumLocation(dir);
  String coverIn(String folder) =>
      folderCovers.putIfAbsent(folder, () => _folderCover(folder));
  var cover = coverIn(dir);
  if (cover.isEmpty && albumFolder != dir) cover = coverIn(albumFolder);
  if (cover.isEmpty && m != null && m.pictures.isNotEmpty) {
    // The album artist may not be settled yet, so deduplicate by folder + album name.
    final key = album.isEmpty ? path : '$albumFolder\x01${fold(album)}';
    cover = tagCovers[key] ??= _saveCover(m.pictures, key, cacheDir);
  }

  return LocalEntry(
    path: path,
    title: title,
    artists: artists,
    album: album,
    albumArtist: album.isEmpty ? '' : albumArtist,
    year: m?.year?.year ?? 0,
    released: _releaseDate(m?.year),
    disc: m?.discNumber ?? folderDisc ?? 0,
    number: m?.trackNumber ?? 0,
    durationMs: duration?.inMilliseconds ?? 0,
    cover: cover,
    modified: st.modified,
    size: st.size,
  );
}

/// A year-only tag parses as January 1st; keep it as a year so the daily mix
/// doesn't treat every January 1st as the song's release day.
String _releaseDate(DateTime? d) {
  if (d == null || d.year <= 0) return '';
  if (d.month == 1 && d.day == 1) return '${d.year}';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

/// Index files written before full dates were stored only have `year`.
String _releasedFromJson(Map<String, dynamic> j) {
  final r = j['released'];
  if (r is String && r.isNotEmpty) return r;
  final y = j['year'];
  return y is int && y > 0 ? '$y' : '';
}

String? _clean(String? s) {
  final t = s?.replaceAll('\x00', '').trim();
  return t == null || t.isEmpty ? null : t;
}

/// Guesses from the file name when there are no tags: "01. Artist - Title" → (artist, title).
(String, String) _fromFilename(String name) {
  final n = name.replaceFirst(RegExp(r'^\d{1,3}[\s.\-_]+'), '');
  final i = n.indexOf(' - ');
  if (i <= 0) return ('', n.trim());
  return (n.substring(0, i).trim(), n.substring(i + 3).trim());
}

/// Splits multiple artists. Only splits on unambiguous separators, not "&" or "and" (too many band names contain them).
List<String> splitArtists(String s) => [
  for (final part in s.split(RegExp(r'\s*(?:;|/|、|\x00)\s*')))
    if (part.trim().isNotEmpty) part.trim(),
];

String _folderCover(String dir) {
  try {
    for (final f in Directory(dir).listSync().whereType<File>()) {
      final ext = p.extension(f.path).toLowerCase();
      final base = p.basenameWithoutExtension(f.path).toLowerCase();
      if (_coverExts.contains(ext) && _coverNames.contains(base)) return f.path;
    }
  } on FileSystemException {
    // No permission or similar: treat as no cover
  }
  return '';
}

/// Writes the cover from the tags to the cache directory, once per album. Prefers images of the "cover" type.
String _saveCover(List<tags.Picture> pics, String key, String cacheDir) {
  final pic = pics.firstWhere(
    (x) => x.pictureType == tags.PictureType.coverFront,
    orElse: () => pics.first,
  );
  final ext = switch (pic.mimetype.toLowerCase()) {
    'image/png' => '.png',
    'image/webp' => '.webp',
    _ => '.jpg',
  };
  final digest = sha256.convert(pic.bytes);
  final file = File(p.join(cacheDir, 'covers', '${fnv1a(key)}-$digest$ext'));
  try {
    if (!file.existsSync() || file.lengthSync() != pic.bytes.length) {
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(pic.bytes, flush: true);
    }
    return file.path;
  } on FileSystemException {
    return '';
  }
}

/// 64-bit FNV-1a, used to give cache files stable names.
String fnv1a(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in s.codeUnits) {
    h ^= c;
    h *= 0x100000001b3; // wraps at 64 bits
  }
  // Dart ints are signed; output high and low 32 bits separately to avoid a minus sign.
  String hex(int v) => v.toRadixString(16).padLeft(8, '0');
  return hex((h >>> 32) & 0xFFFFFFFF) + hex(h & 0xFFFFFFFF);
}
