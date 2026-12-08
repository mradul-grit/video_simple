import 'package:flutter_test/flutter_test.dart';
import 'package:storyforge_mobile/core/crash_reporter.dart';
import 'package:storyforge_mobile/features/style/reference_guards.dart';

void main() {
  group('shouldWarnLowBattery', () {
    test('warns under 15% when not charging', () {
      expect(shouldWarnLowBattery(percent: 14, charging: false), isTrue);
      expect(shouldWarnLowBattery(percent: 0, charging: false), isTrue);
    });

    test('does not warn at 15% or more, while charging, or when unknown', () {
      expect(shouldWarnLowBattery(percent: 15, charging: false), isFalse);
      expect(shouldWarnLowBattery(percent: 5, charging: true), isFalse);
      expect(shouldWarnLowBattery(percent: -1, charging: false), isFalse);
    });
  });

  test('hasRoomForReference needs at least 100 MB', () {
    expect(hasRoomForReference(referenceMinFreeBytes - 1), isFalse);
    expect(hasRoomForReference(referenceMinFreeBytes), isTrue);
  });

  group('crash log scrubbing', () {
    tearDown(CrashReporter.clearSensitive);

    test('removes shared-storage, file and content paths', () {
      final out = CrashReporter.scrubForTest(
        'failed file:///storage/emulated/0/Movies/a.mp4 and '
        '/storage/emulated/0/DCIM/Camera/a.mp4 and /sdcard/Download/b.mp4 '
        'and content://media/external/video/media/9',
      );
      for (final leak in ['DCIM', 'Download', 'content://', 'file://', '/sdcard', '/storage']) {
        expect(out, isNot(contains(leak)), reason: out);
      }
    });

    test('removes a registered reference Uri and a file name that has spaces', () {
      CrashReporter.addSensitive([
        'content://media/picker/0/1234',
        'My Secret Reel.mp4',
        'ab', // too short to register
      ]);
      final out = CrashReporter.scrubForTest('cannot read content://media/picker/0/1234 (My Secret Reel.mp4) ab');
      expect(out, 'cannot read <ref> (<ref>) ab');
    });

    test('forgets the texts once cleared', () {
      CrashReporter.addSensitive(['My Secret Reel.mp4']);
      CrashReporter.clearSensitive();
      expect(CrashReporter.scrubForTest('My Secret Reel.mp4'), 'My Secret Reel.mp4');
    });
  });
}
