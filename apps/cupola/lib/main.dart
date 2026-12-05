// Cupola, the Silo app.

import 'package:oriel_silo/oriel_silo.dart';
import 'package:oriel_ui/oriel_ui.dart';

void main() => runOrielApp(AppConfig(
      product: 'Cupola',
      serverKind: ServerKind.silo,
      openAccount: (id, config) => siloAccount(clientId: id, productName: config.product, appVersion: config.version, text: t),
    ));
