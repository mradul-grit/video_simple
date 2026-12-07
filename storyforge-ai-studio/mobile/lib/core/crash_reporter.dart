import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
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
    unawaited(
      _append(
        '${DateTime.now().toUtc().toIso8601String()} [$where] ${error.runtimeType}: ${_scrub('$error')}\n'
        '${_scrub('${stack ?? ''}').split('\n').take(12).join('\n')}\n',
      ),
    );
  }

  @visibleForTesting
  static String scrubForTest(String s) => _scrub(s);

  static final _sensitive = <String>{};

  /// Texts that must never reach the crash log or a problem report, such as a reference video's
  /// Uri and file name. Call [clearSensitive] when the work that needed them ends.
  static void addSensitive(Iterable<String> texts) {
    for (final t in texts) {
      // Very short texts would blank out unrelated words.
      if (t.length >= 3) _sensitive.add(t);
    }
  }

  static void clearSensitive() => _sensitive.clear();

  /// Removes file paths, signed-URL tokens, bearer tokens and registered sensitive texts.
  static String _scrub(String s) {
    var out = s;
    // Longest first, so a whole Uri goes before the name inside it.
    final hidden = _sensitive.toList()..sort((a, b) => b.length.compareTo(a.length));
    for (final t in hidden) {
      out = out.replaceAll(t, '<ref>');
    }
    return out
        .replaceAll(RegExp(r'(token|expires|key)=[^&\s"]+'), r'$1=…')
        .replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9._-]+'), 'Bearer …')
        .replaceAll(
          RegExp(r'(/data/user/\d+/[^\s"]+|(content|file)://[^\s"]+|/(storage|sdcard|mnt)/[^\s"]+)'),
          '<path>',
        );
  }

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
