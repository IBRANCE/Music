import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music/user_dirs.dart';
import 'package:path/path.dart' as p;

void main() {
  group('appDataDir', () {
    test('macOS 放在 Application Support 下', () {
      expect(
        appDataDir(
          name: 'Music',
          os: 'macos',
          home: '/Users/ann',
          env: const {},
        ),
        p.join('/Users/ann', 'Library', 'Application Support', 'Music'),
      );
    });

    test('Windows 放在 %APPDATA% 下', () {
      expect(
        appDataDir(
          name: 'Music',
          os: 'windows',
          home: r'C:\Users\ann',
          env: const {'APPDATA': r'C:\Users\ann\AppData\Roaming'},
        ),
        p.join(r'C:\Users\ann\AppData\Roaming', 'Music'),
      );
      // APPDATA 缺失时退回 home
      expect(
        appDataDir(
          name: 'Music',
          os: 'windows',
          home: r'C:\Users\ann',
          env: const {},
        ),
        p.join(r'C:\Users\ann', 'Music'),
      );
    });

    test('Linux 优先 XDG_DATA_HOME，否则 ~/.local/share', () {
      expect(
        appDataDir(
          name: 'Music',
          os: 'linux',
          home: '/home/ann',
          env: const {'XDG_DATA_HOME': '/data/ann'},
        ),
        p.join('/data/ann', 'Music'),
      );
      expect(
        appDataDir(
          name: 'Music',
          os: 'linux',
          home: '/home/ann',
          env: const {},
        ),
        p.join('/home/ann', '.local', 'share', 'Music'),
      );
    });
  });

  group('appCacheDir', () {
    test('macOS 放在 Library/Caches 下', () {
      expect(
        appCacheDir(
          name: 'Music',
          os: 'macos',
          home: '/Users/ann',
          env: const {},
          temp: '/tmp',
        ),
        p.join('/Users/ann', 'Library', 'Caches', 'Music'),
      );
    });

    test('Windows 放在 %LOCALAPPDATA%/<name>/Cache 下', () {
      expect(
        appCacheDir(
          name: 'Music',
          os: 'windows',
          home: r'C:\Users\ann',
          env: const {'LOCALAPPDATA': r'C:\Users\ann\AppData\Local'},
          temp: r'C:\Temp',
        ),
        p.join(r'C:\Users\ann\AppData\Local', 'Music', 'Cache'),
      );
      // LOCALAPPDATA 缺失时退回临时目录
      expect(
        appCacheDir(
          name: 'Music',
          os: 'windows',
          home: r'C:\Users\ann',
          env: const {},
          temp: r'C:\Temp',
        ),
        p.join(r'C:\Temp', 'Music'),
      );
    });

    test('Linux 优先 XDG_CACHE_HOME，否则 ~/.cache', () {
      expect(
        appCacheDir(
          name: 'Music',
          os: 'linux',
          home: '/home/ann',
          env: const {'XDG_CACHE_HOME': '/cache/ann'},
          temp: '/tmp',
        ),
        p.join('/cache/ann', 'Music'),
      );
      expect(
        appCacheDir(
          name: 'Music',
          os: 'linux',
          home: '/home/ann',
          env: const {},
          temp: '/tmp',
        ),
        p.join('/home/ann', '.cache', 'Music'),
      );
    });
  });

  group('legacyMigrations', () {
    test('数据目录与缓存目录都从 YesPlayMusic 迁到 Music', () {
      final pairs = legacyMigrations(
        os: 'linux',
        home: '/home/ann',
        env: const {},
        temp: '/tmp',
      );
      expect(pairs, hasLength(2));
      expect(
        pairs[0].$1,
        p.join('/home/ann', '.local', 'share', 'YesPlayMusic'),
      );
      expect(pairs[0].$2, p.join('/home/ann', '.local', 'share', 'Music'));
      expect(pairs[1].$1, p.join('/home/ann', '.cache', 'YesPlayMusic'));
      expect(pairs[1].$2, p.join('/home/ann', '.cache', 'Music'));
    });

    test('三个平台的目录名都换成 Music 这一级', () {
      for (final os in ['macos', 'windows', 'linux']) {
        final pairs = legacyMigrations(
          os: os,
          home: '/home/ann',
          env: const {'APPDATA': '/app', 'LOCALAPPDATA': '/local'},
          temp: '/tmp',
        );
        for (final (from, to) in pairs) {
          expect(p.split(from), contains(legacyDirName), reason: os);
          expect(p.split(to), contains(dirName), reason: os);
          expect(from, isNot(to), reason: os);
        }
      }
    });
  });

  group('migrateLegacyDir', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('music_migrate_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('新目录不存在时把旧目录整体改名，内容保留', () {
      final from = p.join(tmp.path, 'YesPlayMusic');
      final to = p.join(tmp.path, 'Music');
      Directory(p.join(from, 'plugins')).createSync(recursive: true);
      File(p.join(from, 'prefs.json')).writeAsStringSync('{"a":1}');

      expect(migrateLegacyDir(from, to), isTrue);
      expect(Directory(from).existsSync(), isFalse);
      expect(File(p.join(to, 'prefs.json')).readAsStringSync(), '{"a":1}');
      expect(Directory(p.join(to, 'plugins')).existsSync(), isTrue);
    });

    test('新目录已存在时不动旧目录', () {
      final from = p.join(tmp.path, 'YesPlayMusic');
      final to = p.join(tmp.path, 'Music');
      Directory(from).createSync();
      Directory(to).createSync();

      expect(migrateLegacyDir(from, to), isFalse);
      expect(Directory(from).existsSync(), isTrue);
    });

    test('没有旧目录时什么都不做', () {
      expect(
        migrateLegacyDir(
          p.join(tmp.path, 'YesPlayMusic'),
          p.join(tmp.path, 'Music'),
        ),
        isFalse,
      );
      expect(Directory(p.join(tmp.path, 'Music')).existsSync(), isFalse);
      expect(migrateLegacyDir(tmp.path, tmp.path), isFalse);
    });

    test('迁移失败只返回 false，不抛异常（启动不受影响）', () {
      final from = p.join(tmp.path, 'YesPlayMusic');
      Directory(from).createSync();
      // 目标父级是个文件：建目录会失败
      final blocker = p.join(tmp.path, 'blocked');
      File(blocker).writeAsStringSync('x');
      expect(migrateLegacyDir(from, p.join(blocker, 'Music')), isFalse);
      expect(Directory(from).existsSync(), isTrue);
    });
  });
}
