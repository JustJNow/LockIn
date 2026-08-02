/// Build-time configuration, fed in with `--dart-define-from-file=env.json`.
///
/// `String.fromEnvironment` is const, so an absent key compiles to the empty
/// string rather than failing — which is deliberate. The app is local-first and
/// must build, run and be fully usable with no credentials at all; every Google
/// code path is gated on [hasGoogle].
class Env {
  const Env._();

  /// OAuth client ID of the **web** application registered in Google Cloud
  /// Console, passed to `GoogleSignIn.initialize` as `serverClientId`.
  ///
  /// Not the Android client ID: on Android those are matched implicitly by
  /// package name plus signing SHA-1 and are never named in Dart. Without a
  /// `google-services.json`, google_sign_in 7.x needs the web client ID here.
  static const String googleServerClientId =
      String.fromEnvironment('WEB_CLIENT_ID');

  /// Whether Google Calendar integration can be offered at all.
  static bool get hasGoogle => googleServerClientId.isNotEmpty;
}
