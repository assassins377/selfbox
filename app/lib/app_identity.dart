/// Single source of truth for the app's name inside Dart code.
///
/// The working name is a placeholder. To rename the whole app (Dart package,
/// Android applicationId, Linux/Windows binary and window title) use
/// `scripts/rename.sh` from the repo root; see `identity.env`.
library;

/// Human-readable application name (window title, launcher label).
const String kAppName = 'selfbox';

/// Reverse-DNS application id (Android applicationId, Linux GTK app id).
const String kAppId = 'com.assassins377.selfbox';

/// App version shown in "About" (keep in sync with pubspec.yaml `version`).
const String kAppVersion = '0.1.4';
