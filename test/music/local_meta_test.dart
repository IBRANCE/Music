import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:yesplaymusic/music/local/local_meta.dart';
import 'package:yesplaymusic/music/models.dart' as m;

m.Album album(
  String name, {
  String artist = 'A',
  String released = '',
  String image = '',
}) => m.Album(
  id: name,
  name: name,
  artists: [if (artist.isNotEmpty) m.Artist(id: 'ar:$artist', name: artist)],
  released: released,
  imageUrl: image,
);

m.Track track(String name, {String artist = 'A', m.Album? album}) => m.Track(
  id: name,
  name: name,
  artists: [m.Artist(id: 'ar:$artist', name: artist)],
  album: album ?? const m.Album(id: '', name: ''),
);

void main() {
  test('matchAlbum needs the name and artist, and prefers a full date', () {
    final results = [
      album('SOS', artist: 'SZA', released: '2022'),
      album(
        'SOS',
        artist: 'SZA',
        released: '2022-12-08',
        image: 'https://x/sos.jpg',
      ),
      album('SOS Deluxe', artist: 'SZA', released: '2025-02-07'),
      album('SOS', artist: 'Other', released: '2022-12-09'),
    ];
    final hit = matchAlbum(results, 'SOS', 'SZA');
    expect(hit?.released, '2022-12-08');
    expect(hit?.imageUrl, 'https://x/sos.jpg');
    // A cover by a different artist must not be used
    expect(matchAlbum(results, 'SOS', 'Nobody'), isNull);
    expect(matchAlbum(results, 'Unknown', 'SZA'), isNull);
  });

  test('matchAlbum accepts tags with an extra suffix', () {
    final results = [
      album('江湖缘起（《剑网3缘起》主题曲）', artist: '周深', released: '2021-06-10'),
    ];
    expect(matchAlbum(results, '江湖缘起', '周深')?.released, '2021-06-10');
  });

  test('matchTrack needs the exact title and the same artist', () {
    final results = [
      track('江湖缘起（翻自 周深）', artist: '李亿锦Volne'),
      track('江湖缘起', artist: '周深', album: album('江湖缘起')),
    ];
    expect(matchTrack(results, '江湖缘起', '周深')?.artists.first.name, '周深');
    expect(matchTrack(results, '江湖缘起', 'Someone'), isNull);
    // A different version title doesn't match
    expect(matchTrack(results, '江湖缘起 (Live)', '周深'), isNull);
  });

  test('artist folding ignores brackets and punctuation', () {
    expect(foldArtist('邓寓君(等什么君)'), foldArtist('邓寓君（等什么君）'));
    expect(foldArtist('A-Lin'), 'alin');
    expect(foldArtist('G.E.M.邓紫棋'), 'gem邓紫棋');
  });

  test('pickArtistAlias uses the ranked first result', () {
    final results = [
      m.Artist(id: '1', name: '黄丽玲'),
      m.Artist(id: '2', name: 'A-Link'),
      m.Artist(id: '3', name: 'A-Lin'),
    ];
    // Netease ranks the canonical artist first for "A-Lin"
    expect(pickArtistAlias(results, 'A-Lin'), '黄丽玲');
    expect(pickArtistAlias(const [], 'Nobody'), '');
  });

  group('LocalMeta', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('ypm_meta_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('round-trips through the JSON file', () {
      final path = p.join(tmp.path, 'local_meta.json');
      final meta = LocalMeta()
        ..setAlbum(
          'al:sza\x01sos',
          const LocalMetaEntry(
            cover: 'https://x/sos.jpg',
            released: '2022-12-08',
            tried: 1700000000,
          ),
        )
        ..setTrack(
          'song\x01artist',
          const LocalMetaEntry(tried: 1700000001, aliasTried: 1700000002),
        )
        ..setArtist('alin', const ArtistAlias(name: '黄丽玲', tried: 1700000003));
      meta.save(path);

      final back = LocalMeta()..load(path);
      final a = back.album('al:sza\x01sos');
      expect(a?.cover, 'https://x/sos.jpg');
      expect(a?.released, '2022-12-08');
      expect(a?.tried, 1700000000);
      final t = back.track('song\x01artist');
      expect(t?.isEmpty, isTrue);
      expect(t?.tried, 1700000001);
      expect(t?.aliasTried, 1700000002);
      final alias = back.artist('alin');
      expect(alias?.name, '黄丽玲');
      expect(alias?.tried, 1700000003);
    });

    test('a missing file is an empty store', () {
      final meta = LocalMeta()..load(p.join(tmp.path, 'nope.json'));
      expect(meta.length, 0);
    });
  });
}
