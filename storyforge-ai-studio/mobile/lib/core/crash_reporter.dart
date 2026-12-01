import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

/// Catches errors nobody handled (Flutter framework, async code, the platform) so a failure on
/// someone's phone leaves a trace instead of vanishing. The trace is a small rotating file in
/// app storage with no file paths, tokens or transcripts: only the error type, message and stack.
///
/// A remote reporter (Sentry or Crashlytics) plugs in through [forward]; with none installed the
/// file is the record (Settings can attach it to a bug report).
class CrashReporter {
  CrashReporter._();
  static final instance = CrashReporter._();

  static const _maxBytes = 64 * 1024;

  /// Set by a remote reporter, e.g. `(e, s) => Sentry.captureException(e, stackTrace: s)`.
  void Function(Object error, StackTrace? stack)? forward;

  File? _file;
  var _installed = false;

  void install() {
    if (_installed) return;
    _installed = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      report(details.exception, details.stack, where: 'flutter');
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, where: 'platform');
      return true; // handled: do not kill the app for one failed background task
    };
  }

  /// Runs [body] so errors in its async zones are reported too.
  void guard(void Function() body) => runZonedGuarded(body, (e, s) => report(e, s, where: 'zone'));

  void report(Object error, StackTrace? stack, {String where = 'app'}) {
    if (kDebugMode) debugPrint('[$where] $error');
    try {
      forward?.call(error, stack);
    } on Object {
      // A broken reporter must never cause another crash.
    }
    unawaited(_append('${DateTime.now().toUtc().toIso8601String()} [$where] ${error.runtimeType}: ${_scrub('$error')}\n'
        '${_scrub('${stack ?? ''}').split('\n').take(12).join('\n')}\n'));
  }

  @visibleForTesting
  static String scrubForTest(String s) => _scrub(s);

  /// Removes file paths, signed-URL tokens and bearer tokens from a message.
  static String _scrub(String s) => s
      .replaceAll(RegExp(r'(token|expires|key)=[^&\s"]+'), r'$1=…')
      .replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9._-]+'), 'Bearer …')
      .replaceAll(RegExp(r'(/data/user/\d+/[^\s"]+|content://[^\s"]+)'), '<path>');

  Future<File> _log() async => _file ??= File('${(await getApplicationSupportDirectory()).path}/crash.log');

  Future<void> _append(String text) async {
    try {
      final f = await _log();
      if (await f.exists() && await f.length() > _maxBytes) {
        final old = await f.readAsString();
        await f.writeAsString(old.substring(old.length ~/ 2));
      }
      await f.writeAsString(text, mode: FileMode.append, flush: true);
    } on Object {
      // Disk full or storage unavailable: nothing more can be done here.
    }
  }

  /// The recent trace, for a bug report.
  Future<String> recent() async {
    try {
      final f = await _log();
      return await f.exists() ? await f.readAsString() : '';
    } on Object {
      return '';
    }
  }
}
