import 'package:ble_meshkit/src/utils/extensions.dart';
import 'package:flutter/foundation.dart';

/// Formats key material for a log entry.
///
/// Returns the bytes of [secret] as hex in debug builds only. Profile and release builds get a placeholder with
/// the length, so that the keys of a network do not reach the logs of a shipped application at any log level.
///
/// [reveal] is only for tests of the placeholder, every caller leaves it alone.
String describeSecret(List<int>? secret, {bool reveal = kDebugMode}) {
  if (secret == null) {
    return 'null';
  }
  if (!reveal) {
    return '<redacted, ${secret.length} bytes>';
  }
  return secret.toByteString();
}
