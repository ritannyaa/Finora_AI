import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/user_model.dart';
import '../services/auth_service.dart';

class AuthProvider extends ChangeNotifier {
  UserModel? _user;
  bool _isLoading = false;
  bool _isGoogleLoading = false;
  bool _isInitializing = true;  // Track initial auth check
  String? _errorMessage;
  StreamSubscription<AuthState>? _authStateSub;

  UserModel? get user => _user;
  bool get isAuthenticated => _user != null;
  bool get isLoading => _isLoading;
  bool get isGoogleLoading => _isGoogleLoading;
  bool get isInitializing => _isInitializing;
  String? get errorMessage => _errorMessage;
  bool get needsOnboarding => _user != null && !_user!.onboardingCompleted;

  AuthProvider() {
    _init();
    // AuthService.signInWithGoogle() calls signInWithIdToken() directly, but
    // still routes through this same stream (Supabase emits signedIn for
    // every session establishment, native or browser-based) — one listener
    // handles the post-sign-in profile fetch for every auth method.
    _authStateSub = AuthService.authStateChanges.listen(_onAuthStateChange);
  }

  Future<void> _onAuthStateChange(AuthState state) async {
    if (state.event == AuthChangeEvent.signedIn) {
      var profile = await AuthService.getProfile();
      if (profile == null) {
        // Brand-new sign-in (e.g. first-time Google user): the DB trigger
        // that creates the user_profiles row can lag a moment behind.
        await Future.delayed(const Duration(milliseconds: 500));
        profile = await AuthService.getProfile();
      }
      if (profile != null) {
        _user = profile;
        notifyListeners();
      }
    } else if (state.event == AuthChangeEvent.signedOut) {
      _user = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    super.dispose();
  }

  /// Sign in with Google via the native account picker. Returns whether
  /// sign-in succeeded (false if the user cancelled the picker); by the
  /// time this resolves, the session is already established and the
  /// auth-state listener above has already populated [user].
  Future<bool> signInWithGoogle() async {
    _isGoogleLoading = true;
    _clearError();
    notifyListeners();

    try {
      return await AuthService.signInWithGoogle();
    } catch (e) {
      _setError(_parseError(e.toString()));
      return false;
    } finally {
      _isGoogleLoading = false;
      notifyListeners();
    }
  }

  /// Restore session on app startup
  Future<void> _init() async {
    _isInitializing = true;
    try {
      // Check if user is logged in (session restored by Supabase)
      if (AuthService.isLoggedIn) {
        _user = await AuthService.getProfile();
        debugPrint('🔐 Auth init: User restored (${_user?.email ?? "unknown"})');
      } else {
        debugPrint('🔐 Auth init: No session');
      }
    } catch (e) {
      debugPrint('⚠️ Auth init error: $e');
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  /// Sign up with email and password
  Future<bool> signUp({
    required String email,
    required String password,
    required String fullName,
  }) async {
    _setLoading(true);
    _clearError();

    try {
      final response = await AuthService.signUp(
        email: email,
        password: password,
        fullName: fullName,
      );
      
      if (response.user != null) {
        // Wait a moment for profile trigger to create user_profiles row
        await Future.delayed(const Duration(milliseconds: 500));
        _user = await AuthService.getProfile();
        _setLoading(false);
        return _user != null;
      }
      _setLoading(false);
      return false;
    } catch (e) {
      _setError(_parseError(e.toString()));
      _setLoading(false);
      return false;
    }
  }

  /// Sign in with email and password
  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    _setLoading(true);
    _clearError();

    try {
      final response = await AuthService.signIn(
        email: email,
        password: password,
      );
      
      if (response.user != null) {
        _user = await AuthService.getProfile();
        _setLoading(false);
        return _user != null;
      }
      _setLoading(false);
      return false;
    } catch (e) {
      _setError(_parseError(e.toString()));
      _setLoading(false);
      return false;
    }
  }

  /// Sign out
  Future<void> signOut() async {
    _setLoading(true);
    try {
      await AuthService.signOut();
      _user = null;
    } catch (e) {
      _setError(_parseError(e.toString()));
    }
    _setLoading(false);
  }

  /// Complete onboarding
  Future<bool> completeOnboarding({
    required double monthlyIncome,
    required String lifestyle,
    required String locationType,
    required List<String> goals,
  }) async {
    _setLoading(true);
    _clearError();

    try {
      _user = await AuthService.updateProfile(
        monthlyIncome: monthlyIncome,
        lifestyle: lifestyle,
        locationType: locationType,
        goals: goals,
        onboardingCompleted: true,
      );
      _setLoading(false);
      return _user != null;
    } catch (e) {
      _setError(_parseError(e.toString()));
      _setLoading(false);
      return false;
    }
  }

  /// Refresh user data from server
  Future<void> refreshUser() async {
    try {
      _user = await AuthService.getProfile();
      notifyListeners();
    } catch (e) {
      debugPrint('Refresh user error: $e');
    }
  }

  /// Parse Supabase error messages into user-friendly text
  String _parseError(String error) {
    if (error.contains('Invalid login credentials')) {
      return 'Wrong email or password. Please try again.';
    }
    if (error.contains('User already registered')) {
      return 'This email is already registered. Try logging in.';
    }
    if (error.contains('Email not confirmed')) {
      return 'Please verify your email first.';
    }
    if (error.contains('Password should be at least')) {
      return 'Password must be at least 6 characters.';
    }
    if (error.contains('network') || error.contains('SocketException')) {
      return 'Network error. Check your connection.';
    }
    return error.replaceAll('Exception:', '').trim();
  }

  void _setLoading(bool value) {
    _isLoading = value;
    notifyListeners();
  }

  void _setError(String? error) {
    _errorMessage = error;
    notifyListeners();
  }

  void _clearError() {
    _errorMessage = null;
  }
}
