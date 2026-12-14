import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';

/// USB console of an FBM test dongle, see `docs/tools.md` of the flutter_blue_max_test_dongle repository.
///
/// The console runs the `fbm …` commands and carries the dongle's log, in which the mesh node reports every
/// provisioning step as an `fbm-event` line.
/// The console keeps every event it received, so a test can wait for an event that arrived before it asked.
class FbmConsole {
  FbmConsole._(this.path, this._writer, Stream<List<int>> input, this._onLineReceived) {
    _subscription = input
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .map(_clean)
        .where((line) => line.isNotEmpty)
        // A read fails once the dongle is gone, for example while it reboots.
        .listen(_onLine, onError: (Object _) => _lines.close(), onDone: _lines.close);
  }

  /// Opens the console at [path], for example `/dev/cu.usbmodemF2C117F26EF41`.
  ///
  /// Retries while the dongle enumerates again after a reboot.
  /// [onLine] receives every console line, for example to write them to the test log.
  static Future<FbmConsole> open(
    String path, {
    Duration timeout = const Duration(seconds: 20),
    void Function(String line)? onLine,
  }) async {
    final deadline = clock.now().add(timeout);
    while (true) {
      try {
        // The tty cannot seek, so it is opened for writing without append.
        final writer = await File(path).open(mode: FileMode.writeOnly);
        await _makeRaw(path);
        final console = FbmConsole._(path, writer, File(path).openRead(), onLine);
        // Ends a half typed line of an earlier session.
        await console._write('');
        return console;
      } on FileSystemException {
        if (clock.now().isAfter(deadline)) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  /// Path of the console device.
  final String path;

  final RandomAccessFile _writer;
  final void Function(String line)? _onLineReceived;
  StreamSubscription<String>? _subscription;
  final _lines = StreamController<String>.broadcast();
  final List<FbmEvent> _events = [];
  final List<String> _recentLines = [];
  final List<({String name, Completer<FbmEvent> completer})> _eventWaiters = [];

  // The write that runs last; a RandomAccessFile takes one operation at a time.
  Future<void> _writing = Future.value();

  /// Every cleaned console line, log lines included.
  Stream<String> get lines => _lines.stream;

  /// The last console lines, for the message of a failed wait.
  static const _recentLineCount = 30;

  void _onLine(String line) {
    _onLineReceived?.call(line);
    _lines.add(line);
    _recentLines.add(line);
    if (_recentLines.length > _recentLineCount) {
      _recentLines.removeAt(0);
    }
    final event = FbmEvent.tryParse(line);
    if (event == null) {
      return;
    }
    _events.add(event);
    for (final waiter in _eventWaiters.where((waiter) => waiter.name == event.name).toList()) {
      _eventWaiters.remove(waiter);
      waiter.completer.complete(event);
    }
  }

  Future<void> _write(String command) {
    return _writing = _writing.then((_) async {
      await _writer.writeString('$command\r\n');
      await _writer.flush();
    });
  }

  /// Runs [command] and returns its first output line that starts with [reply].
  ///
  /// Throws an [FbmConsoleException] with the output of the command when no such line arrives within [timeout], for
  /// example because the dongle refused the command.
  Future<String> command(String command, {required String reply, Duration timeout = const Duration(seconds: 5)}) async {
    final output = <String>[];
    final result = Completer<String>();
    final subscription = lines.listen((line) {
      if (result.isCompleted) {
        return;
      }
      if (line.startsWith(reply)) {
        result.complete(line);
        return;
      }
      if (line != command && !_isLog(line)) {
        output.add(line);
      }
    });
    final timer = Timer(timeout, () {
      if (!result.isCompleted) {
        final answer = output.isEmpty ? 'no answer within ${timeout.inSeconds} s' : output.join(' | ');
        result.completeError(FbmConsoleException(command, answer));
      }
    });
    try {
      await _write(command);
      return await result.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
    }
  }

  /// Runs [command], which reboots the dongle, and returns the console of the dongle once it is back.
  ///
  /// The console disappears with the reboot and enumerates again under the same path; this console is closed.
  Future<FbmConsole> reboot(String command, {Duration timeout = const Duration(seconds: 20)}) async {
    await _write(command);
    final deadline = clock.now().add(timeout);
    // The dongle flushes its log before it reboots and waits for the host to read it, so the console keeps reading
    // until the dongle is gone.
    while (!_lines.isClosed && File(path).existsSync()) {
      if (clock.now().isAfter(deadline)) {
        await close();
        throw FbmConsoleException(command, 'the dongle did not reboot within ${timeout.inSeconds} s');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await close();
    return await open(path, timeout: deadline.difference(clock.now()), onLine: _onLineReceived);
  }

  /// Forgets the events received so far, so the next [event] waits for a new one.
  void clearEvents() => _events.clear();

  /// The first `fbm-event` [name] since [clearEvents], waiting up to [timeout] for it.
  Future<FbmEvent> event(String name, {Duration timeout = const Duration(seconds: 30)}) {
    for (final event in _events) {
      if (event.name == name) {
        return Future.value(event);
      }
    }
    final completer = Completer<FbmEvent>();
    final waiter = (name: name, completer: completer);
    _eventWaiters.add(waiter);
    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _eventWaiters.remove(waiter);
        throw FbmConsoleException(
          'event $name',
          'no event within ${timeout.inSeconds} s, the console showed:\n${_recentLines.join('\n')}',
        );
      },
    );
  }

  /// Closes the console; the dongle keeps running.
  Future<void> close() async {
    await _subscription?.cancel();
    await _writing.catchError((Object _) {});
    await _writer.close();
    if (!_lines.isClosed) {
      await _lines.close();
    }
  }
}

/// Switches the tty at [path] to raw mode without echo.
///
/// A tty opens in canonical mode with echo, which sends every character the dongle prints back to its shell as input.
/// The settings hold while a file descriptor of the tty is open.
Future<void> _makeRaw(String path) async {
  final result = await Process.run('/bin/stty', ['-f', path, 'raw', '-echo', 'clocal']);
  if (result.exitCode != 0) {
    throw FileSystemException('stty failed: ${result.stderr}', path);
  }
}

final _ansiEscape = RegExp(r'\x1b\[[0-9;?]*[A-Za-z]');
const _prompt = 'fbm:~\$';

/// Removes terminal escapes, the prompt and surrounding whitespace.
String _clean(String line) {
  var cleaned = line.replaceAll(_ansiEscape, '').replaceAll('\r', '').trim();
  while (cleaned.startsWith(_prompt)) {
    cleaned = cleaned.substring(_prompt.length).trim();
  }
  return cleaned;
}

/// Log lines carry a timestamp and a level in front of the message: `[00:00:01.234,000] <inf> mesh: ...`.
bool _isLog(String line) => line.startsWith('[') && line.contains('<');

/// An `fbm-event` line of the mesh node, for example `fbm-event oob-output action=blink number=3`.
class FbmEvent {
  FbmEvent(this.name, this.values);

  /// The event in [line], or `null` when the line carries none.
  static FbmEvent? tryParse(String line) {
    final start = line.indexOf('$_prefix ');
    if (start < 0) {
      return null;
    }
    final words = line.substring(start + _prefix.length + 1).trim().split(' ');
    final values = Map.fromEntries(
      words.skip(1).where((word) => word.indexOf('=') > 0).map((word) {
        final separator = word.indexOf('=');
        return MapEntry(word.substring(0, separator), word.substring(separator + 1));
      }),
    );
    return FbmEvent(words.first, values);
  }

  static const _prefix = 'fbm-event';

  /// Event name such as `oob-output`.
  final String name;

  /// The `key=value` pairs after the name.
  final Map<String, String> values;

  @override
  String toString() => '$_prefix $name $values';
}

/// The dongle answered a console command with an error, or did not answer in time.
class FbmConsoleException implements Exception {
  FbmConsoleException(this.command, this.message);

  final String command;
  final String message;

  @override
  String toString() => 'FbmConsoleException: "$command": $message';
}
