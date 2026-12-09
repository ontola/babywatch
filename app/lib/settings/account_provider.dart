import 'package:atomic_flutter/atomic_flutter.dart' show AtomicAccountClient;
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kDebugMode, kIsWeb;

const devAccountProvider = String.fromEnvironment('BABYWATCH_DEV_ACCOUNT_PROVIDER');

Uri get babywatchAccountProvider {
  if (devAccountProvider.isEmpty) return Uri.parse('https://atomic.place');
  final origin = AtomicAccountClient.providerOrigin(devAccountProvider);
  if (!kDebugMode || kIsWeb || defaultTargetPlatform != TargetPlatform.android ||
      origin.host == 'atomic.place' || origin.host == 'app.atomic.place') {
    throw StateError('Gebruik een eigen HTTPS-testprovider in de dev-app.');
  }
  return origin;
}
