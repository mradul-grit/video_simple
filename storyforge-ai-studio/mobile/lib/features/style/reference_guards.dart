/// Checks made before a reference analysis starts (Requirements 20.5 and 20.10). The native side
/// reads the facts; the decisions are here so they can be tested without a phone.
library;

/// Free space the analysis needs before it may start (Requirement 20.5).
const referenceMinFreeBytes = 100 * 1024 * 1024;

/// Charge below which a phone that is not charging gets the battery warning (Requirement 20.10).
const referenceLowBatteryPercent = 15;

/// True when the phone has room for an analysis.
bool hasRoomForReference(int freeBytes) => freeBytes >= referenceMinFreeBytes;

/// True when the user should be warned that the analysis uses battery: under 15% and not
/// charging. [percent] is -1 when the phone does not say, which never warns.
bool shouldWarnLowBattery({required int percent, required bool charging}) =>
    percent >= 0 && percent < referenceLowBatteryPercent && !charging;
