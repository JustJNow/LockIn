import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config/env.dart';

/// What the settings UI needs to know about the sync account.
class SupabaseAccountState {
  const SupabaseAccountState({required this.email, required this.userId});

  const SupabaseAccountState.signedOut()
      : email = null,
        userId = null;

  final String? email;
  final String? userId;

  bool get signedIn => userId != null;
}

/// Owns the Supabase session: initialisation, email/password sign-in, and the
/// user id every pushed row is stamped with.
///
/// Shaped like [GoogleAuthService] on purpose — silent restore on launch, a
/// state stream for the UI, and no method that throws at the caller. A failed
/// sign-in is a state the app already handles, not an error worth crashing on.
class SupabaseAuthService {
  SupabaseAuthService();

  final _stateController =
      StreamController<SupabaseAccountState>.broadcast(sync: true);

  StreamSubscription<AuthState>? _authSubscription;
  bool _initialized = false;

  /// Whether the build carries a project URL and anon key at all.
  bool get isConfigured => Env.hasSupabase;

  Stream<SupabaseAccountState> get stateChanges => _stateController.stream;

  /// Human-readable reason the last sign-in or sign-up failed.
  String? lastError;

  SupabaseAccountState get state {
    if (!_initialized) return const SupabaseAccountState.signedOut();
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return const SupabaseAccountState.signedOut();
    return SupabaseAccountState(email: user.email, userId: user.id);
  }

  String? get userId => state.userId;

  /// Initialises the SDK and restores any persisted session.
  ///
  /// Supabase persists the session itself, so this is the silent-restore path;
  /// it never prompts. Safe to call when unconfigured.
  Future<void> initialize() async {
    if (!isConfigured || _initialized) return;

    try {
      await Supabase.initialize(
        url: Env.supabaseUrl,
        // Supabase renamed this: the "anon key" and the "publishable key" are
        // the same value, and `anonKey` is deprecated.
        publishableKey: Env.supabaseAnonKey,
      );
      _initialized = true;
    } catch (_) {
      // A bad URL or key must not block startup; sync simply stays off.
      return;
    }

    _authSubscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      _emit();
    }, onError: (_) {});
    _emit();
  }

  Future<bool> signIn({required String email, required String password}) =>
      _attempt(() => Supabase.instance.client.auth
          .signInWithPassword(email: email, password: password));

  /// Creates the account. With email confirmation on (the Supabase default),
  /// this returns true but leaves the user signed out until they confirm — the
  /// UI says so rather than looking silently broken.
  Future<bool> signUp({required String email, required String password}) =>
      _attempt(() =>
          Supabase.instance.client.auth.signUp(email: email, password: password));

  Future<void> signOut() async {
    if (!_initialized) return;
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {
      // Drop the local session regardless.
    }
    _emit();
  }

  Future<bool> _attempt(Future<AuthResponse> Function() action) async {
    if (!isConfigured) return false;
    await initialize();
    if (!_initialized) {
      lastError = 'Could not reach Supabase. Check SUPABASE_URL in env.json.';
      return false;
    }

    try {
      await action();
      lastError = null;
      _emit();
      return true;
    } on AuthException catch (e) {
      lastError = e.message;
      _emit();
      return false;
    } catch (e) {
      lastError = '$e';
      _emit();
      return false;
    }
  }

  void _emit() {
    if (!_stateController.isClosed) _stateController.add(state);
  }

  Future<void> dispose() async {
    await _authSubscription?.cancel();
    await _stateController.close();
  }
}
