// Dormer, the Jellyfin app.

import 'package:oriel_jellyfin/oriel_jellyfin.dart';
import 'package:oriel_ui/oriel_ui.dart';

void main() => runOrielApp(AppConfig(
      product: 'Dormer',
      serverKind: ServerKind.jellyfin,
      openAccount: (id, config) => jellyfinAccount(clientId: id, productName: config.product, appVersion: config.version, text: t),
    ));
