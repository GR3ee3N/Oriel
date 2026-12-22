import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_emby/oriel_emby.dart' show embyAccount;
import 'package:oriel_emby/src/client.dart';
import 'package:oriel_emby/src/convert.dart' as convert;
import 'package:oriel_emby/src/playback.dart';
import 'package:oriel_emby/src/provider.dart';
import 'package:oriel_kodi/oriel_kodi.dart';
import 'package:oriel_media/oriel_media.dart';

class _MemStore implements Store {
  Map<String, Object?> data = {};

  @override
  Future<Map<String, Object?>> load() async => Map.of(data);

  @override
  Future<void> save(Map<String, Object?> changes) async => data = {...data, ...changes}..removeWhere((_, v) => v == null);
}

typedef _Request = ({String method, String path, Map<String, String> query, Object? body, String? authorization});

/// An Emby server that answers each path with [replies]: an int as an HTTP
/// status, a function with its result, anything else as JSON.
Future<({String address, List<_Request> requests})> _serve(Map<String, Object? Function(_Request r)> replies) async {
  final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => http.close(force: true));
  final requests = <_Request>[];
  http.listen((req) async {
    final text = await utf8.decoder.bind(req).join();
    final r = (
      method: req.method,
      path: req.uri.path,
      query: req.uri.queryParameters,
      body: text.isEmpty ? null : jsonDecode(text) as Object?,
      authorization: req.headers.value('Authorization'),
    );
    requests.add(r);
    final reply = replies[r.path]?.call(r) ?? (replies.containsKey(r.path) ? 204 : 404);
    if (reply is int) {
      req.response.statusCode = reply;
    } else {
      req.response.write(jsonEncode(reply));
    }
    await req.response.close();
  });
  return (address: 'http://127.0.0.1:${http.port}', requests: requests);
}

String _t(String key, [Map<String, Object> vars = const {}]) => key;

Map<String, Object?> _chapter(String name, int seconds, [String type = 'Chapter', int? index]) =>
    {'Name': name, 'StartPositionTicks': seconds * 10000000, 'MarkerType': type, 'ChapterIndex': ?index, 'ImageTag': 'c'};

Map<String, Object?> _movie() => {
      'Id': '43',
      'Type': 'Movie',
      'Name': 'Big Buck Bunny',
      'PremiereDate': '2008-04-10T00:00:00.0000000Z',
      'RunTimeTicks': 4800000000,
      'UserData': {'PlaybackPositionTicks': 1200000000, 'Played': false, 'PlayCount': 2},
      'ImageTags': {'Primary': 'p', 'Logo': 'l'},
      'BackdropImageTags': ['b'],
      'MediaSources': [
        {
          'Id': 'mediasource_44',
          'ItemId': '44',
          'Container': 'mkv',
          'Bitrate': 8500000,
          'RunTimeTicks': 4800000000,
          'DefaultAudioStreamIndex': 2,
          'DefaultSubtitleStreamIndex': 4,
          'Chapters': [_chapter('Opening', 0, 'Chapter', 0), _chapter('Intro', 60, 'IntroStart', 1), _chapter('Intro', 90, 'IntroEnd', 2), _chapter('Middle', 90, 'Chapter', 3), _chapter('Credits', 430, 'CreditsStart', 4)],
          'MediaStreams': [
            {'Type': 'Video', 'Index': 0, 'Codec': 'hevc', 'Width': 3840, 'Height': 1608, 'ExtendedVideoType': 'DolbyVision', 'ExtendedVideoSubType': 'DoviProfile81'},
            {'Type': 'Audio', 'Index': 1, 'Codec': 'truehd', 'Language': 'eng', 'ChannelLayout': '7.1', 'DisplayTitle': 'English Dolby TrueHD Atmos 7.1'},
            {'Type': 'Audio', 'Index': 2, 'Codec': 'dts', 'Language': 'ger', 'ChannelLayout': '5.1(side)', 'Profile': 'DTS-HD MA'},
            {'Type': 'Subtitle', 'Index': 3, 'Codec': 'eia_608', 'SubtitleLocationType': 'VideoSideData'},
            {'Type': 'Subtitle', 'Index': 4, 'Codec': 'PGSSUB', 'Language': 'eng', 'IsForced': true},
            {'Type': 'Subtitle', 'Index': 6, 'Codec': 'srt', 'Language': 'fr', 'IsExternal': true},
          ],
        },
      ],
    };

void main() {
  group('Emby items', () {
    test('carry versions, tracks, chapters and markers', () {
      final item = convert.item(_movie());
      expect(item.released, '2008-04-10');
      expect(item.position, 120000);
      // Started often but never finished.
      expect(item.plays, 0);
      expect(item.art.image, const ArtRef('43/Primary/p'));
      final v = item.versions!.single;
      expect(v.file!.path, '/Videos/44/stream?Static=true&MediaSourceId=mediasource_44');
      expect((v.bitrate, v.resolution, v.videoCodec), (8500, '4k', 'hevc'));
      expect((v.video!.range, v.video!.dvProfile, v.video!.dvCompat), (Range.dv, 8, 1));
      expect(v.audio!.map((a) => (a.id, a.selected, a.codec, a.channels, a.language)), [(2, false, 'truehd', '7.1', 'en'), (3, true, 'dca', '5.1', 'de')]);
      expect(v.audio!.first.atmos, isTrue);
      expect(v.audio!.last.dtsHd, DtsHd.ma);
      // Closed captions inside the video are left out.
      expect(v.subtitles!.map((s) => (s.id, s.codec, s.forced, s.selected, s.file)), [(5, 'pgs', true, true, null), (7, 'srt', false, false, '/Videos/44/mediasource_44/Subtitles/6/0/Stream.srt')]);
      expect(item.chapters!.map((c) => (c.title, c.start, c.image!.path, c.version)), [('Opening', 0, '44/Chapter/0/c', 'mediasource_44'), ('Middle', 90000, '44/Chapter/3/c', 'mediasource_44')]);
      expect(item.markers!.map((m) => (m.kind, m.start, m.end, m.isFinal)), [(MarkerKind.intro, 60000, 90000, false), (MarkerKind.credits, 430000, 480000, true)]);
    });

    test('keep their release date whatever the server\'s time zone', () {
      String? released(String at) => convert.item({'Id': '1', 'Type': 'Movie', 'PremiereDate': at}).released;
      expect(released('2005-03-24T00:00:00.0000000Z'), '2005-03-24');
      expect(released('2005-03-23T22:00:00.0000000Z'), '2005-03-24');
      expect(released('2005-03-24T05:00:00.0000000Z'), '2005-03-24');
    });

    test('have no markers without both ends of an intro', () {
      final j = _movie();
      ((j['MediaSources'] as List).single as Map)['Chapters'] = [_chapter('Intro', 60, 'IntroStart')];
      expect(convert.item(j).markers, isNull);
    });

    test('request WebVTT subtitle files as .vtt and skip empty image tags', () {
      final j = _movie()..['ImageTags'] = {'Primary': ''};
      final source = (j['MediaSources'] as List).single as Map;
      source['Id'] = 'src/44';
      source['Chapters'] = [{'Name': 'Opening', 'StartPositionTicks': 0, 'MarkerType': 'Chapter', 'ImageTag': ''}];
      source['MediaStreams'] = [
        {'Type': 'Subtitle', 'Index': 2, 'Codec': 'webvtt', 'Language': 'eng', 'IsExternal': true},
      ];
      final item = convert.item(j);
      expect(item.art.image, isNull);
      expect(item.chapters!.single.image, isNull);
      expect(item.versions!.single.subtitles!.single.file, '/Videos/44/src%2F44/Subtitles/2/0/Stream.vtt');
    });
  });

  group('Emby account', () {
    test('signs in with a password and stays signed in', () async {
      var valid = true;
      final s = await _serve({
        '/System/Info/Public': (_) => {'Id': 'srv', 'ServerName': 'Home'},
        '/Users/Public': (_) => [
              {'Id': 'u1', 'Name': 'Test', 'HasPassword': true},
            ],
        '/Users/AuthenticateByName': (r) => (r.body as Map)['Pw'] == 'right'
            ? {
                'AccessToken': 'tok',
                'User': {'Id': 'u1', 'Name': 'Test', 'PrimaryImageTag': 'face'},
              }
            : 401,
        '/Users/u1': (r) => valid && r.authorization!.contains('Token="tok"') ? {'Id': 'u1'} : 401,
      });
      final mem = _MemStore();
      Future<Account> open() => embyAccount(clientId: 'box', productName: 'Lancet', appVersion: '1.0', text: _t, settings: mem, currentRun: () async => 'run');

      final account = await open();
      expect(await account.restore(), isFalse);
      await account.address!.set(s.address);
      // Emby takes no codes, which leaves the password.
      SignInCode? code;
      final cancel = Cancel();
      final waiting = account.signIn((c) => code = c, cancel);
      expect(code!.code, isEmpty);
      expect((await account.password!.users()).map((u) => (u.name, u.protected)), [('Test', true)]);
      await expectLater(account.password!.signIn('Test', 'wrong'), throwsA(isA<ServerError>().having((e) => e.status, 'status', 401)));
      await account.password!.signIn('Test', 'right');
      cancel.cancel();
      await waiting;
      expect((await account.useAccount()).photo, '${s.address}/Users/u1/Images/Primary?Tag=face&MaxHeight=240');

      final again = await open();
      expect(await again.restore(), isTrue);
      expect((await again.resume(false))!.name, 'Test');
      valid = false;
      expect(await (await open()).restore(), isFalse);
    });

    test('leaves Jellyfin servers to Dormer', () async {
      final s = await _serve({
        '/System/Info/Public': (_) => {'Id': 'srv', 'ServerName': 'Home', 'ProductName': 'Jellyfin Server'},
      });
      final account = await embyAccount(clientId: 'box', productName: 'Lancet', appVersion: '1.0', text: _t, settings: _MemStore());
      await expectLater(account.address!.set(s.address), throwsA(isA<SessionMessage>()));
      expect(account.address!.known(), isFalse);
    });

    test('signs in via Emby Connect PIN, renews expired PIN, discovers & exchanges servers, and switches to direct mode', () async {
      var pinCount = 0;
      var statusPolls = 0;
      String? lastExchangeUser;
      String? lastExchangeToken;

      final serverA = await _serve({
        '/System/Info/Public': (_) => {'Id': 'srv-a', 'ServerName': 'Home Emby'},
        '/Connect/Exchange': (r) {
          lastExchangeUser = r.query['ConnectUserId'];
          lastExchangeToken = r.authorization;
          return {'LocalUserId': 'local-a', 'AccessToken': 'local-tok-a'};
        },
        '/Users/local-a/Views': (_) => {'Items': []},
      });
      final serverB = await _serve({
        '/System/Info/Public': (_) => {'Id': 'srv-b', 'ServerName': 'Friend Emby'},
        '/Connect/Exchange': (_) => {'LocalUserId': 'local-b', 'AccessToken': 'local-tok-b'},
        '/Users/local-b/Views': (_) => {'Items': []},
      });

      final connectHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => connectHttp.close(force: true));
      var connectValid = true;
      connectHttp.listen((req) async {
        final bodyText = await utf8.decoder.bind(req).join();
        final path = req.uri.path;
        final form = bodyText.isEmpty ? const <String, String>{} : Uri.splitQueryString(bodyText);
        if (req.method == 'POST' && path == '/service/pin') {
          pinCount++;
          req.response.write(jsonEncode({'Pin': pinCount == 1 ? '11111' : '22222', 'DeviceId': form['deviceId'], 'IsExpired': false, 'IsConfirmed': false}));
        } else if (req.method == 'GET' && path == '/service/pin') {
          statusPolls++;
          if (req.uri.queryParameters['pin'] == '11111') {
            req.response.write(jsonEncode({'Pin': '11111', 'IsExpired': true, 'IsConfirmed': false}));
          } else {
            req.response.write(jsonEncode({'Pin': '22222', 'IsExpired': false, 'IsConfirmed': statusPolls >= 2}));
          }
        } else if (req.method == 'POST' && path == '/service/pin/authenticate') {
          req.response.write(jsonEncode({'UserId': 'cu-1', 'AccessToken': 'ctok-1'}));
        } else if (req.method == 'GET' && path == '/service/user') {
          if (!connectValid || req.headers.value('X-Connect-UserToken') != 'ctok-1') {
            req.response.statusCode = 401;
          } else {
            req.response.write(jsonEncode({'Id': 'cu-1', 'DisplayName': 'Alex', 'ImageUrl': 'https://img.example/alex.jpg'}));
          }
        } else if (req.method == 'GET' && path == '/service/servers') {
          req.response.write(jsonEncode([
            {'Id': 'c-1', 'SystemId': 'srv-a', 'Name': 'Home Emby', 'AccessKey': 'exch-a', 'LocalAddress': serverA.address, 'Url': 'http://127.0.0.1:1'},
            {'Id': 'c-2', 'SystemId': 'srv-b', 'Name': 'Friend Emby', 'AccessKey': 'exch-b', 'LocalAddress': 'http://127.0.0.1:1', 'Url': serverB.address},
          ]));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final connectUrl = 'http://127.0.0.1:${connectHttp.port}';
      final mem = _MemStore();
      Future<Account> open() => embyAccount(
            clientId: 'box',
            productName: 'Lancet',
            appVersion: '1.0',
            text: _t,
            connectUrl: connectUrl,
            pollEvery: const Duration(milliseconds: 10),
            settings: mem,
            currentRun: () async => 'run',
          );

      final account = await open();
      expect(account.address!.optional, isTrue);
      expect(account.address!.known(), isFalse);
      expect(account.password, isNull);
      expect(account.addsProfiles, isFalse);

      final shown = <String>[];
      await account.signIn((c) => shown.add(c.code), Cancel());
      expect(shown, ['11111', '22222']);

      final profile = await account.useAccount();
      expect((profile.id, profile.name, profile.photo), ('cu-1', 'Alex', 'https://img.example/alex.jpg'));

      final list = await account.servers();
      expect(list.map((s) => (s.id, s.name)), [('srv-a', 'Home Emby'), ('srv-b', 'Friend Emby')]);

      final providerA = await account.connect('srv-a');
      expect((providerA.server.id, providerA.server.address), ('srv-a', serverA.address));
      expect(lastExchangeUser, 'cu-1');
      expect(lastExchangeToken, contains('Token="exch-a"'));

      // Server B falls back from unreachable LocalAddress to remote Url.
      final providerB = await account.connect('srv-b');
      expect((providerB.server.id, providerB.server.address), ('srv-b', serverB.address));
      await account.saveServer('srv-b');

      // Reopen restores Connect session and remembers chosen server.
      final reopened = await open();
      expect(await reopened.restore(), isTrue);
      expect(reopened.savedServer(), 'srv-b');

      // Invalidated Connect token causes restore() to return false.
      connectValid = false;
      expect(await (await open()).restore(), isFalse);

      // Switching to direct server mode clears Connect and enables password step; clear() returns to Connect mode.
      await reopened.address!.set(serverA.address);
      expect(reopened.address!.known(), isTrue);
      expect(reopened.password, isNotNull);
      expect(reopened.addsProfiles, isTrue);
      await reopened.address!.clear();
      expect(reopened.address!.known(), isFalse);
      expect(reopened.password, isNull);
    });
  });

  group('Emby provider', () {
    Future<({EmbyProvider provider, List<_Request> requests})> provider(Map<String, Object? Function(_Request r)> replies) async {
      final s = await _serve({
        '/Users/u1/Views': (_) => {
              'Items': [
                {'Id': '3', 'Name': 'Movies', 'CollectionType': 'movies'},
                {'Id': '5', 'Name': 'Shows', 'CollectionType': 'tvshows'},
                {'Id': '9', 'Name': 'Music', 'CollectionType': 'music'},
              ],
            },
        ...replies,
      });
      return (provider: EmbyProvider(Server(s.address, 'srv', 'Home', 'u1', 'tok'), _t), requests: s.requests);
    }

    Map<String, Object?> episode(String id, [Map<String, Object?> more = const {}]) => {'Id': id, 'Type': 'Episode', 'Name': 'E$id', ...more};

    test('shows each next episode once on Home', () async {
      final (provider: p, requests: _) = await provider({
        '/Users/u1/Items/Resume': (_) => {'Items': [episode('94')]},
        '/Shows/NextUp': (_) => {'Items': [episode('94'), episode('120')]},
        '/Users/u1/Items/Latest': (r) => [
              if (r.query['ParentId'] == '3') {'Id': '43', 'Type': 'Movie', 'Name': 'M'},
            ],
      });
      final rows = await p.home();
      expect(rows.map((r) => (r.id, r.items.map((i) => i.id).join(','))), [('home.continue', '94'), ('home.ondeck', '120'), ('latest.3', '43')]);
    });

    test('filters titles the way Emby names things', () async {
      final (provider: p, requests: sent) = await provider({'/Users/u1/Items': (_) => {'Items': [], 'TotalRecordCount': 0}});
      await p.titles('3', const TitleQuery(unwatched: true, filters: {FilterField.year: '1990', FilterField.resolution: 'hd', FilterField.hdr: 'on', FilterField.genre: 'Comedy'}), const PageRange(60, 30));
      final q = sent.last.query;
      expect(q['Years'], '1990,1991,1992,1993,1994,1995,1996,1997,1998,1999');
      expect((q['IsHD'], q['Is4K'], q['Genres'], q['Filters'], q['IncludeItemTypes'], q['StartIndex'], q['Limit']), ('true', 'false', 'Comedy', 'IsUnplayed', 'Movie', '60', '30'));
      expect(q['ExtendedVideoTypes'], contains('DolbyVision'));
    });

    test('counts titles under each letter once', () async {
      final (provider: p, requests: sent) = await provider({
        '/Items/Prefixes': (_) => [for (final l in ['#', 'A', 'Ä']) {'Name': l}],
        '/Users/u1/Items': (r) => {'Items': [], 'TotalRecordCount': r.query['NameLessThan'] == 'A' ? 2 : (r.query['NameStartsWith'] == 'A' ? 5 : 1)},
      });
      for (var i = 0; i < 2; i++) {
        expect(await p.letters('3', const TitleQuery()), [(key: '#', size: 2), (key: 'A', size: 5), (key: 'Ä', size: 1)]);
      }
      expect(sent.where((r) => r.path == '/Users/u1/Items').length, 3);
    });

    test('leaves out episodes without a file, keeps virtual seasons, and finds a show\'s next one', () async {
      final (provider: p, requests: _) = await provider({
        '/Users/u1/Items/89': (_) => {'Id': '89', 'Type': 'Season', 'SeriesId': '81'},
        '/Shows/81/Seasons': (_) => {'Items': [{'Id': '89', 'Type': 'Season', 'Name': 'Season 1', 'SeriesId': '81', 'IsFolder': true, 'LocationType': 'Virtual'}]},
        '/Shows/81/Episodes': (r) => r.query['SeasonId'] == '89' ? {'Items': [episode('93'), episode('99', {'LocationType': 'Virtual'})]} : 500,
        '/Users/u1/Items/81': (_) => {'Id': '81', 'Type': 'Series', 'Name': 'Show'},
        '/Users/u1/Items/82': (_) => {'Id': '82', 'Type': 'Series', 'Name': 'Unaired'},
        '/Shows/NextUp': (r) => {
              'Items': [
                if (r.query['SeriesId'] == '81') episode('94'),
                if (r.query['SeriesId'] == '82') episode('99', {'LocationType': 'Virtual'}),
              ],
            },
      });
      expect((await p.children('81')).map((i) => i.id), ['89']);
      expect((await p.children('89')).map((i) => i.id), ['93']);
      expect((await p.item('81'))!.next!.id, '94');
      expect((await p.item('82'))!.next, isNull);
      expect(await p.item('404'), isNull);
    });

    test('marks spoiler images for on-device blur', () async {
      final (provider: p, requests: _) = await provider({});
      final shownImg = p.image(const ArtRef('93/Primary/t'), 400, 225) as UrlImage;
      final shown = Uri.parse(shownImg.url);
      expect(shown.path, '/Items/93/Images/Primary');
      expect((shown.queryParameters['MaxWidth'], shown.queryParameters['Tag'], shownImg.blur), ('400', 't', false));
      final hiddenImg = p.image(const ArtRef('93/Primary/t'), 400, 225, blur: true) as UrlImage;
      final hidden = Uri.parse(hiddenImg.url);
      expect((hidden.queryParameters['MaxWidth'], hiddenImg.blur), ('400', true));
      expect(Uri.parse((p.image(const ArtRef('44/Chapter/3/c'), 304, 171) as UrlImage).url).path, '/Items/44/Images/Chapter/3');
    });
  });

  group('Emby playback', () {
    Future<({EmbyPlayback playback, List<_Request> requests})> playback() async {
      final s = await _serve({
        '/Items/43/PlaybackInfo': (r) => {
              'MediaSources': [
                {
                  'Id': 'mediasource_44',
                  'TranscodingUrl': '/videos/43/stream.mkv?DeviceId=box&PlaySessionId=theirs&api_key=secret&TranscodeReasons=ContainerBitrateExceedsLimit'
                      '${r.query['SubtitleStreamIndex'] == '-1' ? '' : '&SubtitleMethod=Embed'}',
                },
              ],
            },
        '/Sessions/Playing': (_) => 204,
        '/Sessions/Playing/Progress': (_) => 204,
        '/Sessions/Playing/Stopped': (_) => 204,
      });
      return (playback: EmbyPlayback(Server(s.address, 'srv', 'Home', 'u1', 'tok')), requests: s.requests);
    }

    Future<MediaStream> stream(EmbyPlayback p, Item item, {bool direct = false, int subtitle = 0}) =>
        p.stream(item: item, version: 0, session: 'mine', at: 90500, direct: direct, quality: qualityOf(4000), audio: 3, subtitle: subtitle);

    test('converts from whole seconds without the token in the URL', () async {
      final (playback: p, requests: sent) = await playback();
      final got = await stream(p, convert.item(_movie()), subtitle: 5);
      final url = Uri.parse(got.path);
      expect(url.path, '/videos/43/stream.mkv');
      expect(got.path, isNot(contains('secret')));
      final q = url.queryParameters;
      expect((q['PlaySessionId'], q['StartTimeTicks'], q['MaxWidth'], q['MaxHeight']), ('mine', '900000000', '1280', '720'));
      expect((got.burnt, got.subtitleFile), (false, null));
      final asked = sent.single.query;
      expect((asked['AudioStreamIndex'], asked['SubtitleStreamIndex'], asked['MaxStreamingBitrate']), ('2', '4', '4000000'));
    });

    test('loads a subtitle file beside a conversion from where it starts', () async {
      final (playback: p, requests: sent) = await playback();
      final got = await stream(p, convert.item(_movie()), subtitle: 7);
      expect(got.subtitleFile, '/Videos/44/mediasource_44/Subtitles/6/900000000/Stream.srt');
      expect(got.burnt, isFalse);
      expect(sent.single.query['SubtitleStreamIndex'], '-1');
    });

    test('reports the tracks chosen while playing', () async {
      final (playback: p, requests: sent) = await playback();
      final item = convert.item(_movie());
      expect((await stream(p, item, direct: true, subtitle: 5)).path, '/Videos/44/stream?Static=true&MediaSourceId=mediasource_44&PlaySessionId=mine');
      Future<void> report(PlayState state) => p.report(item: item, session: 'mine', state: state, time: 100000, duration: 480000);
      await report(PlayState.playing);
      await p.saveTrack(item, 0, TrackKind.audio, 2);
      await p.saveTrack(item, 0, TrackKind.subtitle, 0);
      await report(PlayState.paused);
      await report(PlayState.stopped);
      expect(sent.map((r) => r.path), ['/Sessions/Playing', '/Sessions/Playing/Progress', '/Sessions/Playing/Stopped']);
      expect(sent.map((r) => r.body as Map).map((b) => (b['PositionTicks'], b['IsPaused'], b['AudioStreamIndex'], b['SubtitleStreamIndex'])), [(1000000000, false, 2, 4), (1000000000, true, 1, -1), (1000000000, false, 1, -1)]);
    });

    test('keeps the server\'s tracks for a playback picked up after a restart', () async {
      final (playback: p, requests: sent) = await playback();
      await p.report(item: convert.item(_movie()), session: 'old', state: PlayState.playing, time: 5000, duration: 480000);
      final body = sent.single.body as Map;
      expect((body['MediaSourceId'], body['AudioStreamIndex'], body['SubtitleStreamIndex']), ('mediasource_44', 2, 4));
    });

    test('retries the start report if the first one fails', () async {
      var fails = 1;
      final s = await _serve({
        '/Sessions/Playing': (_) => fails-- > 0 ? 500 : 204,
        '/Sessions/Playing/Progress': (_) => 204,
      });
      final p = EmbyPlayback(Server(s.address, 'srv', 'Home', 'u1', 'tok'));
      final item = convert.item(_movie());
      await expectLater(p.report(item: item, session: 's1', state: PlayState.playing, time: 0, duration: 480000), throwsA(isA<ServerError>()));
      await p.report(item: item, session: 's1', state: PlayState.playing, time: 5000, duration: 480000);
      await p.report(item: item, session: 's1', state: PlayState.playing, time: 10000, duration: 480000);
      expect(s.requests.map((r) => r.path), ['/Sessions/Playing', '/Sessions/Playing', '/Sessions/Playing/Progress']);
    });
  });
}
