import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_strings.dart';
import '../../providers/auth_provider.dart';
import '../home_screen.dart';
import 'welcome_screen.dart';
import 'onboarding_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _waitForAuthAndNavigate();
  }

  /// Wait for auth initialization to complete, then navigate.
  /// This fixes the session persistence bug!
  Future<void> _waitForAuthAndNavigate() async {
    // Show splash for minimum 1.5 seconds (for branding)
    final minSplashTime = Future.delayed(const Duration(milliseconds: 1500));
    
    // Wait for auth to finish initializing
    final auth = context.read<AuthProvider>();
    
    // Poll until auth is done initializing (max 5 seconds)
    int attempts = 0;
    while (auth.isInitializing && attempts < 50) {
      await Future.delayed(const Duration(milliseconds: 100));
      attempts++;
    }
    
    // Ensure minimum splash time has elapsed
    await minSplashTime;
    
    if (!mounted) return;
    
    Widget destination;
    if (auth.isAuthenticated) {
      if (auth.needsOnboarding) {
        destination = const OnboardingScreen();
      } else {
        destination = const HomeScreen();
      }
    } else {
      destination = const WelcomeScreen();
    }

    Navigator.of(context).pushReplacement(
      AppRoute(builder: (_) => destination),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Logo
            Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.5),
                    blurRadius: 40,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(30),
                child: Image.asset(
                  'assets/icon/app_icon.png',
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(height: 32),
            
            // App name
            const Text(
              AppStrings.appName,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            
            // Tagline
            const Text(
              AppStrings.appTagline,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 48),
            
            // Loading indicator
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                color: AppColors.primary,
                strokeWidth: 3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
