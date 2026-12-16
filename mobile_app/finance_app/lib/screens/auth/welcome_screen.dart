import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_strings.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/social_login_button.dart';
import '../home_screen.dart';
import 'onboarding_screen.dart';
import 'signup_screen.dart';
import 'login_screen.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  @override
  void initState() {
    super.initState();
    context.read<AuthProvider>().addListener(_onAuthChanged);
  }

  @override
  void dispose() {
    context.read<AuthProvider>().removeListener(_onAuthChanged);
    super.dispose();
  }

  // Google sign-in completes out-of-band (system browser redirect), so we
  // can't navigate right after the button tap like the email flows do —
  // instead react whenever AuthProvider's session state actually changes.
  void _onAuthChanged() {
    final auth = context.read<AuthProvider>();
    if (!mounted || !auth.isAuthenticated) return;
    final destination =
        auth.needsOnboarding ? const OnboardingScreen() : const HomeScreen();
    Navigator.of(context).pushAndRemoveUntil(
      AppRoute(builder: (_) => destination),
      (route) => false,
    );
  }

  Future<void> _handleGoogleSignIn() async {
    final auth = context.read<AuthProvider>();
    final launched = await auth.signInWithGoogle();
    if (!launched && mounted && auth.errorMessage != null) {
      AppSnackBar.error(context, auth.errorMessage!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isGoogleLoading = context.watch<AuthProvider>().isGoogleLoading;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        // Every other screen in the app sits on this ambient glow instead
        // of a flat black fill — without it, this was the one screen that
        // read as stark/hard next to the rest of the app.
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const Spacer(flex: 2),

              // Logo
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  borderRadius: Radii.xlAll,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.3),
                      blurRadius: 32,
                      spreadRadius: 4,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: Radii.xlAll,
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    fit: BoxFit.cover,
                  ),
                ),
              ),

              const SizedBox(height: 40),

              // Title
              const Text(
                AppStrings.welcomeTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 36,
                  fontWeight: FontWeight.bold,
                  height: 1.2,
                ),
              ),

              const SizedBox(height: 16),

              // Subtitle
              const Text(
                AppStrings.welcomeSubtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 16,
                  height: 1.5,
                ),
              ),

              const Spacer(flex: 3),

              // Sign up button
              CustomButton(
                text: AppStrings.signupWithEmail,
                icon: Icons.email_outlined,
                onPressed: () {
                  Navigator.of(context).push(
                    AppRoute(
                      builder: (_) => const SignupScreen(),
                    ),
                  );
                },
              ),

              const SizedBox(height: 16),

              // Google button
              SocialLoginButton(
                text: AppStrings.continueWithGoogle,
                iconPath: 'assets/icons/google_logo.svg',
                isLoading: isGoogleLoading,
                onPressed: isGoogleLoading ? null : _handleGoogleSignIn,
              ),

              const SizedBox(height: 24),

              // Login link
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    AppStrings.alreadyHaveAccount,
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        AppRoute(
                          builder: (_) => const LoginScreen(),
                        ),
                      );
                    },
                    child: const Text(
                      AppStrings.login,
                      style: TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 24),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
