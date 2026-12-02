import 'dart:convert';

import 'package:ble_meshkit/ble_meshkit.dart';
import 'package:ble_meshkit_example/traffic/mesh_traffic_entry.dart';
import 'package:flutter/foundation.dart';

/// Bounded diagnostics shared by the UI, standard mesh logger, and controller.
class MeshTrafficStore extends ChangeNotifier {
  MeshTrafficStore({this.capacity = 1000}) {
    if (capacity <= 0) {
      throw ArgumentError.value(capacity, 'capacity');
    }
  }

  final int capacity;
  final List<MeshTrafficEntry> _entries = [];
  bool _closed = false;

  /// Newest events first, without exposing mutable storage to widgets.
  List<MeshTrafficEntry> get entries => List.unmodifiable(_entries);

  /// Keeps diagnostic details while removing known key dumps from library logs.
  static String sanitize(String text) {
    return text
        .replaceAllMapped(RegExp(r'(Access PDU:\s*)((?:[0-9a-f]{2}[ :,-]*)+)', caseSensitive: false), (match) {
          final bytes = RegExp(
            '[0-9a-f]{2}',
            caseSensitive: false,
          ).allMatches(match[2]!).map((byte) => int.parse(byte[0]!, radix: 16)).toList();
          if (bytes.isEmpty || (bytes.first >= 0x80 && bytes.length < 2) || (bytes.first >= 0xC0 && bytes.length < 3)) {
            return match[0]!;
          }
          final opcode = AccessMessage.parseFromPdu(bytes).opcode;
          const keyOperations = {
            ConfigMessageOpcodes.configAppkeyAdd,
            ConfigMessageOpcodes.configAppkeyUpdate,
            ConfigMessageOpcodes.configNetKeyAdd,
            ConfigMessageOpcodes.configNetKeyUpdate,
          };
          return keyOperations.contains(opcode) ? '${match[1]}[redacted key-management payload]' : match[0]!;
        })
        .replaceAllMapped(
          RegExp(
            r'((?:device|network|app(?:lication)?|private|privacy|session|confirmation|beacon|encryption|identity)\s*key(?:\s+for[^:\n]*)?\s*:\s*)(\[[^\]]*\]|(?:[0-9a-f]{2}[ :,-]*){16,})',
            caseSensitive: false,
          ),
          (match) => '${match[1]}[redacted]',
        )
        .replaceAllMapped(
          RegExp(r'((?:ECDH\s+)?Shared\s+Secret\s*:\s*)(?:[0-9a-f]{2}[ :,-]*)+', caseSensitive: false),
          (match) => '${match[1]}[redacted]',
        )
        .replaceAllMapped(
          RegExp(r'(deviceKey\s*:\s*)(\[[^\]]*\]|[^,}\n]+)', caseSensitive: false),
          (match) => '${match[1]}[redacted]',
        )
        .replaceAllMapped(
          RegExp(r'(\[MeshStorage\]\s+[0-9a-f]+:\s*)[0-9a-f]{32}\b', caseSensitive: false),
          (match) => '${match[1]}[redacted]',
        );
  }

  /// Adds an event without retaining unbounded traffic during long experiments.
  void add(String category, String message, {String? details, bool isError = false}) {
    if (_closed) {
      return;
    }
    _entries.insert(
      0,
      MeshTrafficEntry(
        timestamp: DateTime.now(),
        category: category,
        message: sanitize(message),
        details: details == null ? null : sanitize(details),
        isError: isError,
      ),
    );
    if (_entries.length > capacity) {
      _entries.removeRange(capacity, _entries.length);
    }
    notifyListeners();
  }

  void clear() {
    if (_closed) {
      return;
    }
    _entries.clear();
    notifyListeners();
  }

  /// Exports the visible selection as JSON lines, oldest event first.
  /// Pass [entries] to export a frozen view instead of the live journal.
  String export({String? query, bool errorsOnly = false, List<MeshTrafficEntry>? entries}) {
    final needle = query?.trim().toLowerCase() ?? '';
    return (entries ?? _entries).reversed
        .where((entry) {
          return (!errorsOnly || entry.isError) &&
              (needle.isEmpty ||
                  '${entry.category} ${entry.message} ${entry.details ?? ''}'.toLowerCase().contains(needle));
        })
        .map((entry) {
          return jsonEncode({
            'timestamp': entry.timestamp.toUtc().toIso8601String(),
            'category': entry.category,
            'message': entry.message,
            if (entry.details != null) 'details': entry.details,
            'error': entry.isError,
          });
        })
        .join('\n');
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
