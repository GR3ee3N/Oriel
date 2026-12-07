import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_kodi/oriel_kodi.dart';

void main() {
  late Directory dir;
  late File file;
  const empty = {'schemaVersion': 1, 'settings': {}};

  setUp(() {
    dir = Directory.systemTemp.createTempSync('oriel-settings-');
    file = File('${dir.path}/store.json');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('the first read replaces unversioned accounts and preferences on disk', () async {
    file.writeAsStringSync(jsonEncode({
      'clientId': 'old-device', 'accountToken': 'plex', 'userToken': 'plex-home',
      'server': {'id': 'server'}, 'users': [{'id': 'viewer', 'token': 'jellyfin'}],
      'silo': {'access': 'access', 'refresh': 'refresh'}, 'autoSignIn': true, 'fontsAsked': true, 'debugLog': true,
    }));
    expect(await Store(file).load(), isEmpty);
    expect(jsonDecode(file.readAsStringSync()), empty);
  });

  test('fresh settings survive reopening and overlapping reads and saves', () async {
    final store = Store(file);
    final first = store.load();
    final signIn = store.save({'accountToken': 'new-token'});
    final preferences = store.save({'fontsAsked': true, 'autoSignIn': true});
    expect(await first, isEmpty);
    await Future.wait([signIn, preferences]);
    await store.save({'autoSignIn': null});
    expect(await Store(file).load(), {'accountToken': 'new-token', 'fontsAsked': true});
  });

  test('invalid text is replaced on disk', () async {
    file.writeAsBytesSync([0xff]);
    final logs = <String>[];
    final loaded = await runZoned(
      () => Store(file).load(),
      zoneSpecification: ZoneSpecification(print: (_, _, _, line) => logs.add(line)),
    );
    expect(loaded, isEmpty);
    expect(jsonDecode(file.readAsStringSync()), empty);
    expect(logs, ['store: unreadable settings file, resetting']);
  });

  test('the first save also discards settings from an unrecognized file', () async {
    for (final contents in ['{', '[]', '{"schemaVersion":"1","settings":{"old":true}}',
      '{"schemaVersion":1,"settings":[]}', '{"schemaVersion":0,"settings":{"old":true}}']) {
      file.writeAsStringSync(contents);
      await Store(file).save({'clientId': 'new-device'});
      expect(jsonDecode(file.readAsStringSync()), {
        'schemaVersion': 1, 'settings': {'clientId': 'new-device'},
      });
    }
  });
}
