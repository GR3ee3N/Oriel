// Lucarne, the Tofa app.

import 'package:oriel_tofa/oriel_tofa.dart';
import 'package:oriel_ui/oriel_ui.dart';

void main() => runOrielApp(AppConfig(
      product: 'Lucarne',
      serverKind: tofaServer,
      openAccount: (id, config) => tofaAccount(clientId: id, productName: config.product, appVersion: config.version, text: t),
    ));
