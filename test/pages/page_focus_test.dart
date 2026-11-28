// The album and artist shelves keep keyboard focus when the library tab is
// switched, and Coverflow takes it when it replaces the library page: autofocus
// alone is ignored while the outgoing widget still holds focus (it stays
// mounted for the transition), which left the arrow keys dead until the user
// clicked the new view once.
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yesplaymusic/data.dart';
import 'package:yesplaymusic/pages/coverflow.dart';
import 'package:yesplaymusic/pages/library.dart';
import 'package:yesplaymusic/state.dart';

import 'pages_smoke_test.dart' show appFor, prepareEnv;

class _LibraryApp extends AppState {
  @override
  final SourceLibrary library = SourceLibrary();
}

/// Switches the library tab in place, the way [AppState.replace] does.
class _TabHost extends StatefulWidget {
  const _TabHost(this.tab);

  final ValueNotifier<String> tab;

  @override
  State<_TabHost> createState() => _TabHostState();
}

class _TabHostState extends State<_TabHost> {
  @override
  void initState() {
    super.initState();
    widget.tab.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.tab.removeListener(_rebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LibraryPage(tab: widget.tab.value);
}

FocusNode? _shelfFocus(WidgetTester tester, Finder root) {
  final f = find.descendant(
    of: root,
    matching: find.byWidgetPredicate(
      (w) => w is Focus && w.onKeyEvent != null && w.autofocus,
    ),
  );
  return f.evaluate().isEmpty ? null : tester.widget<Focus>(f.first).focusNode;
}

/// Switches between the library and Coverflow the way [PageHost] does: the
/// outgoing page stays mounted while the new one fades in.
class _PageSwitchHost extends StatefulWidget {
  const _PageSwitchHost(this.coverflow);

  final ValueNotifier<bool> coverflow;

  @override
  State<_PageSwitchHost> createState() => _PageSwitchHostState();
}

class _PageSwitchHostState extends State<_PageSwitchHost> {
  @override
  void initState() {
    super.initState();
    widget.coverflow.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.coverflow.removeListener(_rebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coverflow = widget.coverflow.value;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: KeyedSubtree(
        key: ValueKey(coverflow),
        child: coverflow
            ? const CoverflowPage(tab: 'albums')
            : const LibraryPage(tab: 'albums'),
      ),
    );
  }
}

void main() {
  setUpAll(prepareEnv);

  testWidgets('arrow keys reach the shelf right after a tab switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final app = _LibraryApp();
    addTearDown(app.dispose);
    app.library.albums = [
      for (var i = 0; i < 6; i++)
        Album(
          id: 'a$i',
          title: 'Album $i',
          artist: 'Artist $i',
          cover: '',
          year: 2020 + i,
          spine: 40,
        ),
    ];
    app.library.artists = [
      for (var i = 0; i < 6; i++)
        LibraryArtist(name: 'Artist $i', cover: '', route: '', weight: 6 - i),
    ];
    app.shelfId = 'a3';
    final tab = ValueNotifier<String>('artists');
    addTearDown(tab.dispose);

    await tester.pumpWidget(appFor(app, child: _TabHost(tab)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Artists → Albums: the album shelf takes focus and the arrows switch records
    tab.value = 'albums';
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final before = app.shelfId;
    // The intro picks a random record, so one direction may already be the end
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 600));
    if (app.shelfId == before) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(app.shelfId, isNot(before));

    // Albums → Artists: the artist shelf takes focus without a click as well
    tab.value = 'artists';
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final focus = _shelfFocus(tester, find.byType(LibraryPage));
    expect(focus, isNotNull);
    expect(focus!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Coverflow takes focus without a click when it replaces the library',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final app = _LibraryApp();
      addTearDown(app.dispose);
      app.library.albums = [
        for (var i = 0; i < 6; i++)
          Album(
            id: 'a$i',
            title: 'Album $i',
            artist: 'Artist $i',
            cover: '',
            year: 2020 + i,
            spine: 40,
          ),
      ];
      app.shelfId = 'a3';
      final coverflow = ValueNotifier<bool>(false);
      addTearDown(coverflow.dispose);

      await tester.pumpWidget(appFor(app, child: _PageSwitchHost(coverflow)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      coverflow.value = true;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final focus = _shelfFocus(tester, find.byType(CoverflowPage));
      expect(focus, isNotNull);
      expect(focus!.hasFocus, isTrue);
      // The stage handles the arrows itself instead of scrolling the page
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 600));
      expect(focus.hasFocus, isTrue);
      expect(tester.takeException(), isNull);
    },
  );
}
