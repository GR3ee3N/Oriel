// Detail-page actions shared by movies and shows: watched state, Watchlist,
// and audio and subtitle choice before playback.

import 'package:flutter/widgets.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

import '../actions.dart';
import '../data.dart';
import '../format.dart';
import '../frame.dart';
import '../i18n.dart';
import '../player/tracks.dart';
import '../session.dart';
import 'controls.dart';
import 'dialog.dart';
import 'load.dart';
import 'panel.dart';

/// Toggle watched state. The target is captured on Select, so moving focus
/// while the server answers can't change which item is written. A whole
/// show asks first.
class WatchedButton extends StatefulWidget {
  const WatchedButton({super.key, required this.item, this.group = 'actions', this.small = false, this.quiet = false});
  final Item item;
  final String group;
  final bool small;

  /// A translucent icon-only button over artwork, labelled when focused.
  final bool quiet;

  @override
  State<WatchedButton> createState() => _WatchedButtonState();
}

class _WatchedButtonState extends State<WatchedButton> {
  final _portal = OverlayPortalController();
  String? _busyFor;
  ({Item item, bool on})? asking;

  bool get busy => _busyFor == widget.item.id;

  @override
  void didUpdateWidget(WatchedButton old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id && asking != null) {
      asking = null;
      afterFrame(() {
        if (mounted && asking == null && _portal.isShowing) _portal.hide();
      });
    }
  }

  void _openAsk(Item item, bool on) {
    setState(() => asking = (item: item, on: on));
    if (!_portal.isShowing) _portal.show();
  }

  void _closeAsk() {
    setState(() => asking = null);
    if (_portal.isShowing) _portal.hide();
  }

  void _write(Item item, bool on) {
    setState(() => _busyFor = item.id);
    session.provider.setWatched(item.id, on).then((_) => refresh()).catchError((Object e) {
      log('watched: $e');
      notice(t('details.writeFailed', {'title': clean(item.title)}));
    }).whenComplete(() {
      if (mounted && _busyFor == item.id) setState(() => _busyFor = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final watched = isWatched(widget.item);
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (_) {
        final ask = asking;
        if (ask == null) return const SizedBox.shrink();
        return OrielDialog(
          portal: false,
          title: '${ask.on ? t('action.markWatched') : t('action.markUnwatched')}: ${clean(ask.item.title)}?',
          choices: [
            DialogChoice(t('action.cancel'), _closeAsk),
            DialogChoice(ask.on ? t('action.markWatched') : t('action.markUnwatched'), () {
              _closeAsk();
              _write(ask.item, ask.on);
            }),
          ],
          onCancel: _closeAsk,
        );
      },
      child: Button(
        icon: 'check',
        label: watched ? t('action.markUnwatched') : t('action.markWatched'),
        busy: busy,
        small: widget.small,
        quiet: widget.quiet,
        labelOnFocus: widget.quiet,
        group: widget.group,
        onSelect: () {
          final item = widget.item;
          if (item.kind == Kind.show || item.kind == Kind.season) return _openAsk(item, !watched);
          _write(item, !watched);
        },
      ),
    );
  }
}

/// Whether the Watchlist takes [item]. A row leaves [WatchlistButton] out when
/// it doesn't, as an empty button would still get spacing on both sides.
bool canWatchlist(Item item) => session.hasProvider && (session.provider.watchlist?.accepts(item.guid) ?? false);

/// Add to or remove from the profile's Watchlist.
class WatchlistButton extends StatefulWidget {
  const WatchlistButton({super.key, required this.item, this.group = 'actions', this.small = false, this.quiet = false});
  final Item item;
  final String group;
  final bool small;

  /// A translucent icon-only button over artwork, labelled when focused.
  final bool quiet;

  @override
  State<WatchlistButton> createState() => _WatchlistButtonState();
}

class _WatchlistButtonState extends State<WatchlistButton> {
  Watchlist? _list;
  bool on = false, busy = false;

  void _syncList() {
    final next = session.hasProvider ? session.provider.watchlist : null;
    if (identical(_list, next)) return;
    _list?.version.removeListener(_check);
    _list = next;
    _list?.version.addListener(_check);
  }

  @override
  void initState() {
    super.initState();
    _syncList();
    _check();
  }

  @override
  void didUpdateWidget(WatchlistButton old) {
    super.didUpdateWidget(old);
    final prev = _list;
    _syncList();
    if (!identical(prev, _list) || old.item.guid != widget.item.guid) {
      on = false;
      busy = false;
      _check();
    }
  }

  @override
  void dispose() {
    _list?.version.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final guid = widget.item.guid;
    final l = _list;
    if (l == null) return;
    l.has(guid).then((v) {
      if (mounted && identical(l, _list) && guid == widget.item.guid) setState(() => on = v);
    }).catchError((Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    _syncList();
    final l = _list;
    if (l == null || !l.accepts(widget.item.guid)) return const SizedBox.shrink();
    return Button(
      icon: on ? 'watchlistOn' : 'watchlist',
      label: on ? t('action.watchlistOn') : t('action.watchlistAdd'),
      on: on,
      busy: busy,
      small: widget.small,
      quiet: widget.quiet,
      labelOnFocus: widget.quiet,
      group: widget.group,
      onSelect: () {
        final guid = widget.item.guid;
        if (guid == null) return;
        final next = !on;
        setState(() => busy = true);
        l.set(guid, next).then((_) {
          if (mounted && identical(l, _list) && guid == widget.item.guid) setState(() => on = next);
        }).catchError((Object e) {
          log('watchlist: $e');
          notice(t('watchlist.failed', {'service': l.service}));
        }).whenComplete(() {
          if (mounted && identical(l, _list) && guid == widget.item.guid) setState(() => busy = false);
        });
      },
    );
  }
}

/// Where a track choice is kept: on the server, for every client that plays
/// the title, or on this box until the app closes.
String trackHint() => session.provider.features.savedTracks ? t('details.trackHint', {'server': session.serverName ?? ''}) : t('details.trackHintHere');

enum _TrackPanel { version, audio, subtitles }

/// Version, audio and subtitle chips for the file Play starts; hidden when
/// there's nothing to choose. A choice is saved where [trackHint] says and
/// used by the next Play. The tracks come from the item's full details, as
/// the player reads them.
class TrackChips extends StatefulWidget {
  const TrackChips({super.key, required this.item, this.group = 'tracks'});
  final Item item;
  final String group;

  @override
  State<TrackChips> createState() => _TrackChipsState();
}

class _TrackChipsState extends State<TrackChips> {
  final _portal = OverlayPortalController();
  late Load<Item?> details = Load(() => session.provider.item(widget.item.id));
  _TrackPanel? panel;

  @override
  void initState() {
    super.initState();
    details.addListener(_changed);
    versions.addListener(_changed);
  }

  @override
  void didUpdateWidget(TrackChips old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id) {
      if (panel != null) {
        panel = null;
        afterFrame(() {
          if (mounted && panel == null && _portal.isShowing) _portal.hide();
        });
      }
      details
        ..removeListener(_changed)
        ..dispose();
      details = Load(() => session.provider.item(widget.item.id))..addListener(_changed);
    }
  }

  void _openPanel(_TrackPanel next) {
    setState(() => panel = next);
    if (!_portal.isShowing) _portal.show();
  }

  void _closePanel() {
    setState(() => panel = null);
    if (_portal.isShowing) _portal.hide();
  }

  @override
  void dispose() {
    details
      ..removeListener(_changed)
      ..dispose();
    versions.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  Item? get full => details.value?.id == widget.item.id ? details.value : null;
  List<Version> get _versions => full?.versions ?? const [];
  int get version => chosenVersion(widget.item.id).clamp(0, _versions.isEmpty ? 0 : _versions.length - 1);
  Version? get file => _versions.isEmpty ? null : _versions[version];
  List<Track> get audio => file == null ? const [] : audioTracks(file!);
  List<Track> get subtitles => file == null ? const [] : subtitleTracks(file!);
  Track? _current(List<Track> tracks) => tracks.where((x) => x.selected).firstOrNull;

  void _save(_TrackPanel kind, int id) {
    final f = full;
    _closePanel();
    if (f == null || file == null) return;
    session.provider.playback.saveTrack(f, version, kind == _TrackPanel.audio ? TrackKind.audio : TrackKind.subtitle, id).then((_) => refresh()).catchError((Object e) {
      log('tracks: $e');
      notice(t('details.writeFailed', {'title': clean(f.title)}));
    });
  }

  // Versions that share a label, such as two 4K Dolby Vision files, add their bitrate.
  String _versionName(int i) {
    final label = versionLabel(_versions[i]).label;
    final twin = _versions.indexed.any((e) => e.$1 != i && versionLabel(e.$2).label == label);
    final rate = _versions[i].bitrate;
    return twin && rate != null ? '$label · ${(rate / 1000).round()} Mbps' : label;
  }

  // Language and format, e.g. "German · DTS-HD MA 5.1".
  String _audioLabel(Track x) => [x.label, x.detail.split(' · ').first].where((s) => s.isNotEmpty).join(' · ');

  @override
  Widget build(BuildContext context) {
    final a = audio, s = subtitles;
    final chips = <Widget>[
      if (_versions.length > 1) Chip(icon: 'version', label: t('details.version'), value: _versionName(version), group: widget.group, onSelect: () => _openPanel(_TrackPanel.version)),
      if (a.length > 1) Chip(icon: 'audio', value: _audioLabel(_current(a) ?? a.first), group: widget.group, onSelect: () => _openPanel(_TrackPanel.audio)),
      if (s.isNotEmpty)
        Chip(icon: 'subtitles', label: t('details.subtitles'), value: _current(s)?.label ?? t('details.subtitlesOff'), group: widget.group, onSelect: () => _openPanel(_TrackPanel.subtitles)),
    ];
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (_) {
        final kind = panel;
        if (kind == null) return const SizedBox.shrink();
        if (kind == _TrackPanel.version) {
          return Panel<int>(
            portal: false,
            title: t('details.version'),
            options: [for (final (i, m) in _versions.indexed) PanelOption(label: versionLabel(m).label, detail: versionLabel(m).detail, value: i)],
            selected: version,
            onChoose: (i) {
              _closePanel();
              chooseVersion(widget.item.id, i);
            },
            onClose: _closePanel,
          );
        }
        final tracks = kind == _TrackPanel.audio ? a : [subtitlesOff(), ...s];
        return Panel<int>(
          portal: false,
          title: kind == _TrackPanel.audio ? t('details.audio') : t('details.subtitles'),
          hint: trackHint(),
          options: [for (final x in tracks) PanelOption(label: x.label, value: x.id, detail: x.detail.isEmpty ? null : x.detail)],
          selected: _current(tracks)?.id ?? 0,
          onChoose: (id) => _save(kind, id),
          onClose: _closePanel,
        );
      },
      child: chips.isEmpty ? const SizedBox.shrink() : Row(mainAxisSize: MainAxisSize.min, spacing: 14, children: chips),
    );
  }
}
