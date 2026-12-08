import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// True while an export is running on this phone. `runExport` sets it; the style analysis waits
/// for it to become false before it starts (Requirement 19.10).
final ValueNotifier<bool> exportRunningNotifier = ValueNotifier<bool>(false);

final exportRunningProvider = Provider<ValueListenable<bool>>((ref) => exportRunningNotifier);
