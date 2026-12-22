// Lancet, the Emby app.

import 'package:oriel_emby/oriel_emby.dart';
import 'package:oriel_ui/oriel_ui.dart';

void main() => runOrielApp(AppConfig(
      product: 'Lancet',
      serverKind: embyServer,
      openAccount: (id, config) => embyAccount(clientId: id, productName: config.product, appVersion: config.version, text: t),
    ));
