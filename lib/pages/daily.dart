// Daily mix page: today's picks from the local library, shown as a playlist.
//
// The same page layout as a playlist (PlaylistPage), with the recommendation
// reason in the last column instead of the date a song was added.

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';

import '../data.dart';
import '../l10n/l10n.dart';
import '../music/daily.dart';
import '../state.dart';
import '../ui.dart';
import 'playlist.dart';

class DailyPage extends StatelessWidget {
  const DailyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final mix = app.dailyMix;
    if (mix == null || mix.isEmpty) return _empty(context, app, l);
    final locale = Localizations.localeOf(context);

    // How many songs each reason brought in, the largest first: shown as the
    // panel's tags, so the mix explains itself at a glance.
    final counts = <DailyReason, int>{};
    for (final p in mix.picks) {
      counts[p.reason] = (counts[p.reason] ?? 0) + 1;
    }
    final reasons = counts.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.index.compareTo(b.key.index);
      });

    final first = mix.picks.first.track;
    // The album shelf knows the album cover even when the first song's file has
    // no art of its own
    final cover = app.albumOf(first.album.id)?.cover ?? first.album.imageUrl;
    return PlaylistPage(
      showBack: false,
      data: PlaylistData(
        name: l.navDaily,
        kicker: '${l.navDaily} · ${formatMonthDay(mix.date, locale)}',
        owner: l.sourceLocal,
        description: l.dailyDescription,
        cover: cover,
        addedLabel: l.dailyColReason,
        from: 'daily:${_dayKey(mix.date)}',
        tags: [
          for (final e in reasons.take(4))
            (_reasonLabel(l, e.key), '${e.value}'),
        ],
        rows: [
          for (final p in mix.picks)
            (track: Track.of(p.track), added: _reasonLabel(l, p.reason)),
        ],
      ),
    );
  }

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Widget _empty(BuildContext context, AppState app, AppLocalizations l) {
    // Still scanning the local folders: nothing to recommend from yet
    if (app.scanning) {
      return Center(child: EmptyMessage(title: l.sourceScanning));
    }
    return Center(
      child: EmptyMessage(
        title: l.dailyEmptyTitle,
        sub: l.dailyEmptySub,
        actions: [
          Btn(
            label: l.sourceAddMusicFolder,
            kind: BtnKind.primary,
            onTap: () async {
              final dir = await getDirectoryPath(
                confirmButtonText: l.actionAdd,
              );
              if (dir != null) await app.addMusicFolder(dir);
            },
          ),
        ],
      ),
    );
  }
}

String _reasonLabel(AppLocalizations l, DailyReason reason) => switch (reason) {
  DailyReason.onThisDay => l.dailyReasonOnThisDay,
  DailyReason.rediscover => l.dailyReasonRediscover,
  DailyReason.liked => l.dailyReasonLiked,
  DailyReason.favorite => l.dailyReasonFavorite,
  DailyReason.newArrival => l.dailyReasonNewArrival,
  DailyReason.trending => l.dailyReasonTrending,
  DailyReason.discovery => l.dailyReasonDiscovery,
  DailyReason.rotation => l.dailyReasonRotation,
};
