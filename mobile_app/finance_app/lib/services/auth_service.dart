import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/user_model.dart';

class AuthService {
  static final SupabaseClient _client = Supabase.instance.client;

  /// Get current Supabase user
  static User? get currentUser => _client.auth.currentUser;

  /// Check if logged in
  static bool get isLoggedIn => currentUser != null;

  /// Get current access token (for API calls to FastAPI backend)
  static String? get accessToken => _client.auth.currentSession?.accessToken;

  /// Stream of auth state changes
  static Stream<AuthState> get authStateChanges =>
      _client.auth.onAuthStateChange;

  /// Sign up with email and password
  static Future<AuthResponse> signUp({
    required String email,
    required String password,
    required String fullName,
  }) async {
    return await _client.auth.signUp(
      email: email,
      password: password,
      data: {'full_name': fullName},
    );
  }

  /// Sign in with email and password
  static Future<AuthResponse> signIn({
    required String email,
    required String password,
  }) async {
    return await _client.auth.signInWithPassword(
      email: email,
      password: password,
    );
  }

  // The Web OAuth Client ID already configured as this Supabase project's
  // Google provider "Client ID" — passed as serverClientId so the ID token
  // minted by the native sign-in sheet carries this audience, regardless
  // of which project's Android/iOS OAuth client the on-device picker used.
  // Keeping this in sync with Supabase's dashboard value is what lets
  // signInWithIdToken() below verify successfully.
  static const String _googleServerClientId =
      '385193310538-t10eboc0ed2va94emodpb8qkq3vqtelc.apps.googleusercontent.com';

  // iOS OAuth client (same Google Cloud project as the server client above,
  // bundle ID com.yahesh.financeApp) — required for the native GIDSignIn
  // picker to initialize on iOS; without it, GIDConfiguration comes back nil
  // and sign-in fails before any UI is shown.
  static const String _googleIosClientId =
      '385193310538-9nasr6npjlejgfnk7ea1tc458qmsvp4b.apps.googleusercontent.com';

  // google_sign_in 7's native iOS SDK (GoogleSignIn-iOS 8.x) always embeds a
  // `nonce` claim in the ID token. Supabase's GoTrue rejects the token unless
  // the *same* nonce (as a raw string) is also passed to signInWithIdToken —
  // it hashes the raw value with SHA-256 and compares that against the
  // token's nonce claim. So Google must be given the hash, and Supabase must
  // be given the raw value. Generated once per app run and reused, since
  // GoogleSignIn.initialize() only accepts a nonce at initialization time.
  static final String _googleRawNonce = _generateNonce();

  static bool _googleSignInInitialized = false;

  static Future<void> _ensureGoogleSignInInitialized() async {
    if (_googleSignInInitialized) return;
    await GoogleSignIn.instance.initialize(
      clientId: _googleIosClientId,
      serverClientId: _googleServerClientId,
      nonce: _sha256OfString(_googleRawNonce),
    );
    _googleSignInInitialized = true;
  }

  static String _generateNonce([int length = 32]) {
    const charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(
      length,
      (_) => charset[random.nextInt(charset.length)],
    ).join();
  }

  static String _sha256OfString(String input) {
    return sha256.convert(utf8.encode(input)).toString();
  }

  /// Sign in with Google using the native account picker (Google Sign-In
  /// SDK) instead of a browser redirect through Supabase's `/authorize`
  /// endpoint — the browser flow's consent screen shows Supabase's raw
  /// project domain ("continue to xxxx.supabase.co"), which reads as
  /// unpolished; the native flow shows only the Google account picker.
  /// Unlike the old browser flow, this completes synchronously — a `true`
  /// return means the Supabase session is already established.
  static Future<bool> signInWithGoogle() async {
    await _ensureGoogleSignInInitialized();

    final GoogleSignInAccount googleUser;
    try {
      googleUser = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return false; // user cancelled the picker
      }
      rethrow;
    }

    final idToken = googleUser.authentication.idToken;
    if (idToken == null) {
      throw Exception('No ID token returned by Google sign-in');
    }

    await _client.auth.signInWithIdToken(
      provider: OAuthProvider.google,
      idToken: idToken,
      nonce: _googleRawNonce,
    );
    return true;
  }

  /// Sign out
  static Future<void> signOut() async {
    await _client.auth.signOut();
  }

  /// Reset password
  static Future<void> resetPassword(String email) async {
    await _client.auth.resetPasswordForEmail(email);
  }

  /// Get user profile from database
  static Future<UserModel?> getProfile() async {
    if (currentUser == null) return null;

    try {
      final response = await _client
          .from('user_profiles')
          .select()
          .eq('id', currentUser!.id)
          .single();

      return UserModel.fromJson(response);
    } catch (e) {
      print('Error fetching profile: $e');
      return null;
    }
  }

  /// Update user profile
  static Future<UserModel?> updateProfile({
    String? fullName,
    double? monthlyIncome,
    String? lifestyle,
    String? locationType,
    List<String>? goals,
    bool? onboardingCompleted,
  }) async {
    if (currentUser == null) return null;

    final updates = <String, dynamic>{};
    if (fullName != null) updates['full_name'] = fullName;
    if (monthlyIncome != null) updates['monthly_income'] = monthlyIncome;
    if (lifestyle != null) updates['lifestyle'] = lifestyle;
    if (locationType != null) updates['location_type'] = locationType;
    if (goals != null) updates['goals'] = goals;
    if (onboardingCompleted != null) {
      updates['onboarding_completed'] = onboardingCompleted;
    }

    try {
      final response = await _client
          .from('user_profiles')
          .update(updates)
          .eq('id', currentUser!.id)
          .select()
          .single();

      return UserModel.fromJson(response);
    } catch (e) {
      print('Error updating profile: $e');
      return null;
    }
  }
}
