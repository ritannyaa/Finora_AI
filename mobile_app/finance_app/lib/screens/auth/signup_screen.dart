import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../constants/app_colors.dart';
import '../../constants/app_motion.dart';
import '../../constants/app_spacing.dart';
import '../../constants/app_strings.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/app_snackbar.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/glass_container.dart';
import 'onboarding_screen.dart';
import 'login_screen.dart';

class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _handleSignup() async {
    if (!_formKey.currentState!.validate()) return;

    final auth = context.read<AuthProvider>();
    final success = await auth.signUp(
      email: _emailController.text.trim(),
      password: _passwordController.text,
      fullName: _nameController.text.trim(),
    );

    if (success && mounted) {
      Navigator.of(context).pushReplacement(
        AppRoute(builder: (_) => const OnboardingScreen()),
      );
    } else if (mounted && auth.errorMessage != null) {
      AppSnackBar.error(context, auth.errorMessage!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      // Wrap the whole Scaffold (AppBar included), not just the body — an
      // AppBar's transparent background falls through to the Scaffold's
      // own backgroundColor, not the body's decoration, which left a hard
      // seam: a flat black strip behind the status bar/back button, then
      // the glow starting abruptly at the body's top edge.
      decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon:
                const Icon(Icons.arrow_back_ios, color: AppColors.textPrimary),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: Consumer<AuthProvider>(
          builder: (context, auth, _) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: GlassContainer(
                  color: AppColors.primary,
                  borderRadius: Radii.xlAll,
                  blurSigma: 20,
                  tintOpacityStart: 0.14,
                  tintOpacityEnd: 0.04,
                  borderOpacity: 0.14,
                  boxShadow: AppShadows.soft,
                  padding: const EdgeInsets.all(Spacing.xl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        AppStrings.signupTitle,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        AppStrings.signupSubtitle,
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 40),
                      CustomTextField(
                        label: AppStrings.fullName,
                        hint: 'Yahesh Maheshwaran',
                        controller: _nameController,
                        prefixIcon: Icons.person_outline,
                        validator: (v) => v == null || v.trim().isEmpty
                            ? AppStrings.fieldRequired
                            : null,
                      ),
                      const SizedBox(height: 20),
                      CustomTextField(
                        label: AppStrings.email,
                        hint: 'you@example.com',
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        prefixIcon: Icons.email_outlined,
                        validator: (v) {
                          if (v == null || v.isEmpty)
                            return AppStrings.fieldRequired;
                          if (!v.contains('@')) return AppStrings.invalidEmail;
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),
                      CustomTextField(
                        label: AppStrings.password,
                        hint: 'At least 6 characters',
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        prefixIcon: Icons.lock_outline,
                        suffixIcon: IconButton(
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: () => setState(() {
                            _obscurePassword = !_obscurePassword;
                          }),
                        ),
                        validator: (v) {
                          if (v == null || v.isEmpty)
                            return AppStrings.fieldRequired;
                          if (v.length < 6) return AppStrings.passwordTooShort;
                          return null;
                        },
                      ),
                      const SizedBox(height: 32),
                      CustomButton(
                        text: AppStrings.createAccount,
                        isLoading: auth.isLoading,
                        onPressed: _handleSignup,
                      ),
                      const SizedBox(height: 24),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            AppStrings.alreadyHaveAccount,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          TextButton(
                            onPressed: () =>
                                Navigator.of(context).pushReplacement(
                              AppRoute(builder: (_) => const LoginScreen()),
                            ),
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
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
