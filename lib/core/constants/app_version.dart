/// Single source of truth for the BBBL application version.
/// CI injects the exact GitHub release tag via `--dart-define=BBBL_VERSION=1.0.3`.
class BbblVersion {
  BbblVersion._();

  static const String version = String.fromEnvironment(
    'BBBL_VERSION',
    defaultValue: '1.0.37',
  );
}
