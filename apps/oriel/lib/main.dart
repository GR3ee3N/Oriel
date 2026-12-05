// Oriel, the Plex app.

import 'package:oriel_plex/oriel_plex.dart';
import 'package:oriel_ui/oriel_ui.dart';

void main() => runOrielApp(AppConfig(
      product: 'Oriel',
      serverKind: ServerKind.plex,
      openAccount: (id, config) => plexAccount(clientId: id, productName: config.product, appVersion: config.version, text: t),
    ));
