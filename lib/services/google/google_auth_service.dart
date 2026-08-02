import 'dart:async';

import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/calendar/v3.dart' show CalendarApi;
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;

import '../../config/env.dart';

/// The one scope this app asks for. `calendar.events` covers reading and
/// writing events but not creating or deleting whole calendars, which is all
/// the sync layer needs.
const List<String> googleCalendarScopes = <String>[CalendarApi.calendarEventsScope];

/// What the UI needs to know about the Google connection.
class GoogleAccountState {
  const GoogleAccountState({
    required this.email,
    required this.authorized,
  });

  const GoogleAccountState.disconnected()
      : email = null,
        authorized = false;

  /// Null when nobody is signed in.
  final String? email;

  /// Signed in *and* the calendar scope has been granted. Both are needed
  /// before any sync can run: on Android these are two separate consent steps,
  /// and a user can complete the first and decline the second.
  final bool authorized;

  bool get signedIn => email != null;
}

/// Owns Google identity: sign-in, the calendar scope grant, and handing out an
/// authenticated HTTP client.
///
/// Deliberately knows nothing about Drift or the Calendar API — it produces an
/// [AuthClient] and stops there.
class GoogleAuthService {
  GoogleAuthService();

  final _stateController =
      StreamController<GoogleAccountState>.broadcast(sync: true);

  GoogleSignInAccount? _account;
  bool _authorized = false;
  bool _initialized = false;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _eventSubscription;

  /// Whether the build carries a client ID at all. False in tests, in CI, and
  /// for anyone who cloned the repo without an `env.json` — the app has to keep
  /// working, just without the Google tab.
  bool get isConfigured => Env.hasGoogle;

  Stream<GoogleAccountState> get stateChanges => _stateController.stream;

  GoogleAccountState get state => GoogleAccountState(
        email: _account?.email,
        authorized: _authorized,
      );

  /// Initialises the plugin and tries to restore a previous session without
  /// showing any UI. Safe to call when unconfigured; it just does nothing.
  ///
  /// Never throws: a failure here means "not connected", which is a state the
  /// whole app already handles, not an error worth blocking startup over.
  Future<void> initialize() async {
    if (!isConfigured || _initialized) return;
    _initialized = true;

    try {
      await GoogleSignIn.instance
          .initialize(serverClientId: Env.googleServerClientId);
    } catch (_) {
      _initialized = false;
      return;
    }

    _eventSubscription = GoogleSignIn.instance.authenticationEvents.listen(
      (event) {
        switch (event) {
          case GoogleSignInAuthenticationEventSignIn():
            _account = event.user;
          case GoogleSignInAuthenticationEventSignOut():
            _account = null;
            _authorized = false;
        }
        _emit();
      },
      // A stream error is a failed sign-in, not a crash.
      onError: (_) {},
    );

    try {
      // Returns null on platforms with no silent path; the ? on the call is the
      // plugin's way of saying "no attempt was even made".
      await GoogleSignIn.instance.attemptLightweightAuthentication();
    } catch (_) {
      return;
    }

    // Silent scope check. authorizationForScopes never prompts — it returns
    // null when the grant is missing, which is exactly what we want on launch.
    await _refreshAuthorization(interactive: false);
  }

  /// Interactive connect, driven by an explicit button press.
  ///
  /// Returns true once signed in *and* the calendar scope is granted. Throws
  /// nothing — the caller gets false and a message via [lastError].
  Future<bool> connect() async {
    if (!isConfigured) return false;
    await initialize();

    try {
      _account = await GoogleSignIn.instance.authenticate(
        scopeHint: googleCalendarScopes,
      );
      lastError = null;
    } on GoogleSignInException catch (e) {
      _account = null;
      lastError = _describe(e);
      _emit();
      return false;
    } catch (e) {
      _account = null;
      lastError = '$e';
      _emit();
      return false;
    }

    await _refreshAuthorization(interactive: true);
    return _authorized;
  }

  Future<void> disconnect() async {
    if (!isConfigured) return;
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (_) {
      // Revocation is best-effort; drop the local session either way.
    }
    _account = null;
    _authorized = false;
    _emit();
  }

  /// An HTTP client carrying the current access token, or null when there is no
  /// usable authorization.
  ///
  /// The caller owns the returned client and **must close it** — each call
  /// builds a fresh `http.Client`.
  Future<AuthClient?> authClient() async {
    if (!isConfigured) return null;

    final account = _account;
    if (account == null) return null;

    try {
      final authorization = await account.authorizationClient
          .authorizationForScopes(googleCalendarScopes);
      if (authorization == null) {
        _authorized = false;
        _emit();
        return null;
      }
      return authorization.authClient(scopes: googleCalendarScopes);
    } catch (_) {
      return null;
    }
  }

  /// Human-readable reason the last [connect] failed, if any.
  String? lastError;

  Future<void> _refreshAuthorization({required bool interactive}) async {
    final account = _account;
    if (account == null) {
      _authorized = false;
      _emit();
      return;
    }

    try {
      final client = account.authorizationClient;
      final authorization = interactive
          ? await client.authorizeScopes(googleCalendarScopes)
          : await client.authorizationForScopes(googleCalendarScopes);
      _authorized = authorization != null;
      if (interactive && !_authorized) {
        lastError = 'Calendar access was not granted.$_consentHint';
      }
    } on GoogleSignInException catch (e) {
      _authorized = false;
      if (interactive) lastError = '${_describe(e)}$_consentHint';
    } catch (e) {
      _authorized = false;
      if (interactive) lastError = '$e$_consentHint';
    }
    _emit();
  }

  /// Google renders the consent screen in its own web view, so when it refuses
  /// — "Access blocked: ... has not completed the Google verification process",
  /// HTTP 403 `access_denied` — the plugin only ever sees the view closing and
  /// reports a plain cancellation. Naming the real cause here saves chasing a
  /// phantom bug in the app.
  static const String _consentHint =
      '\n\nIf Google showed "Access blocked", the OAuth consent screen is in '
      'Testing mode and this account is not on its Test users list. Add it in '
      'Google Cloud Console under APIs & Services > OAuth consent screen.';

  void _emit() {
    if (!_stateController.isClosed) _stateController.add(state);
  }

  String _describe(GoogleSignInException e) {
    return switch (e.code) {
      GoogleSignInExceptionCode.canceled => 'Sign-in cancelled.',
      // Almost always a Cloud Console mismatch rather than anything the user
      // did, so say which three things to check instead of echoing the code.
      GoogleSignInExceptionCode.clientConfigurationError =>
        'Google rejected this app\'s configuration. Check that an Android '
            'OAuth client exists for package com.joppebergmans.buzzee with '
            'this build\'s signing SHA-1, and that WEB_CLIENT_ID in env.json '
            'is the web client from the same project.',
      _ => e.description ?? 'Google sign-in failed (${e.code.name}).',
    };
  }

  Future<void> dispose() async {
    await _eventSubscription?.cancel();
    await _stateController.close();
  }
}
