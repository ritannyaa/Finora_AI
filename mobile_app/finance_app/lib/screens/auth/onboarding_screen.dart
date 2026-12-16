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
import '../home_screen.dart';

/// Option-card icon badges use Material Icons rather than Unicode emoji.
/// Emoji glyphs (especially ZWJ sequences like 👨‍👩‍👧 and variation-selector
/// glyphs like 🏙️) depend on the platform's installed color-emoji font and
/// render as tofu boxes wherever that font is missing or the sequence isn't
/// shaped — vector icons bundled with Flutter always render identically on
/// every platform, which is the standard, font-independent way to do this.

class _OptionItem {
  final String key;
  final String label;
  final IconData icon;
  const _OptionItem(this.key, this.label, this.icon);
}

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int _currentStep = 0;
  final _incomeController = TextEditingController();
  String? _lifestyle;
  String? _locationType;
  final List<String> _goals = [];
  bool _isLoading = false;

  final List<_OptionItem> _lifestyles = const [
    _OptionItem('student', AppStrings.student, Icons.school_rounded),
    _OptionItem('working', AppStrings.working, Icons.work_rounded),
    _OptionItem('family', AppStrings.family, Icons.family_restroom_rounded),
    _OptionItem('retired', AppStrings.retired, Icons.beach_access_rounded),
  ];

  final List<_OptionItem> _locations = const [
    _OptionItem('metro', AppStrings.metro, Icons.location_city_rounded),
    _OptionItem('tier2', AppStrings.tier2, Icons.apartment_rounded),
    _OptionItem('town', AppStrings.town, Icons.home_work_rounded),
    _OptionItem('village', AppStrings.village, Icons.grass_rounded),
  ];

  final List<_OptionItem> _goalsList = const [
    _OptionItem('emergency', AppStrings.goalEmergency, Icons.shield_rounded),
    _OptionItem('gadget', AppStrings.goalGadget, Icons.phone_iphone_rounded),
    _OptionItem('travel', AppStrings.goalTravel, Icons.flight_rounded),
    _OptionItem('debt', AppStrings.goalDebt, Icons.money_off_rounded),
    _OptionItem(
        'investment', AppStrings.goalInvestment, Icons.trending_up_rounded),
  ];

  @override
  void dispose() {
    _incomeController.dispose();
    super.dispose();
  }

  bool get _canContinue {
    switch (_currentStep) {
      case 0: return _incomeController.text.isNotEmpty &&
          double.tryParse(_incomeController.text) != null;
      case 1: return _lifestyle != null;
      case 2: return _locationType != null;
      case 3: return _goals.isNotEmpty;
      default: return false;
    }
  }

  Future<void> _next() async {
    if (_currentStep < 3) {
      setState(() => _currentStep++);
    } else {
      setState(() => _isLoading = true);
      final auth = context.read<AuthProvider>();
      final success = await auth.completeOnboarding(
        monthlyIncome: double.parse(_incomeController.text),
        lifestyle: _lifestyle!,
        locationType: _locationType!,
        goals: _goals,
      );
      setState(() => _isLoading = false);

      if (success && mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          AppRoute(builder: (_) => const HomeScreen()),
          (route) => false,
        );
      } else if (mounted) {
        AppSnackBar.error(context, 'Failed to save profile');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          child: Column(
            children: [
              // Progress
              Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: List.generate(4, (i) {
                    return Expanded(
                      child: Container(
                        height: 4,
                        margin: EdgeInsets.only(right: i < 3 ? 8 : 0),
                        decoration: BoxDecoration(
                          color: i <= _currentStep
                              ? AppColors.primary
                              : AppColors.surface,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    );
                  }),
                ),
              ),

              // Content
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: _buildStep(),
                ),
              ),

              // Buttons
              Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: [
                    if (_currentStep > 0)
                      Expanded(
                        child: CustomButton(
                          text: AppStrings.back,
                          isOutlined: true,
                          onPressed: () => setState(() => _currentStep--),
                        ),
                      ),
                    if (_currentStep > 0) const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: CustomButton(
                        text: _currentStep == 3
                            ? AppStrings.finish
                            : AppStrings.continueLabel,
                        isLoading: _isLoading,
                        onPressed: _canContinue ? _next : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStep() {
    switch (_currentStep) {
      case 0: return _buildIncomeStep();
      case 1: return _buildLifestyleStep();
      case 2: return _buildLocationStep();
      case 3: return _buildGoalsStep();
      default: return Container();
    }
  }

  Widget _buildIncomeStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 32),
        const Text(
          AppStrings.monthlyIncome,
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 28,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'In Indian Rupees',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 15),
        ),
        const SizedBox(height: 40),
        GlassContainer(
          color: AppColors.primary,
          borderRadius: Radii.xlAll,
          blurSigma: 20,
          tintOpacityStart: 0.14,
          tintOpacityEnd: 0.04,
          borderOpacity: 0.14,
          boxShadow: AppShadows.soft,
          padding: const EdgeInsets.all(Spacing.xl),
          child: CustomTextField(
            label: 'Amount',
            hint: AppStrings.monthlyIncomeHint,
            controller: _incomeController,
            keyboardType: TextInputType.number,
            prefixIcon: Icons.currency_rupee,
            onChanged: (v) => setState(() {}),
          ),
        ),
      ],
    );
  }

  Widget _buildLifestyleStep() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const Text(
            AppStrings.lifestyle,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 32),
          ..._lifestyles.map((item) => _buildOptionCard(
                icon: item.icon,
                label: item.label,
                isSelected: _lifestyle == item.key,
                onTap: () => setState(() => _lifestyle = item.key),
              )),
        ],
      ),
    );
  }

  Widget _buildLocationStep() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const Text(
            AppStrings.location,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 32),
          ..._locations.map((item) => _buildOptionCard(
                icon: item.icon,
                label: item.label,
                isSelected: _locationType == item.key,
                onTap: () => setState(() => _locationType = item.key),
              )),
        ],
      ),
    );
  }

  Widget _buildGoalsStep() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const Text(
            AppStrings.goals,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Select all that apply',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 15),
          ),
          const SizedBox(height: 32),
          ..._goalsList.map((item) => _buildOptionCard(
                icon: item.icon,
                label: item.label,
                isSelected: _goals.contains(item.key),
                onTap: () => setState(() {
                  if (_goals.contains(item.key)) {
                    _goals.remove(item.key);
                  } else {
                    _goals.add(item.key);
                  }
                }),
              )),
        ],
      ),
    );
  }

  Widget _buildOptionCard({
    required IconData icon,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: PressableScale(
        onTap: onTap,
        child: GlassContainer(
          color: isSelected ? AppColors.primary : AppColors.textPrimary,
          borderRadius: Radii.mdAll,
          blurSigma: 16,
          tintOpacityStart: isSelected ? 0.22 : 0.08,
          tintOpacityEnd: isSelected ? 0.08 : 0.02,
          borderOpacity: isSelected ? 0.3 : 0.12,
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary
                      .withOpacity(isSelected ? 0.25 : 0.15),
                  borderRadius: Radii.smAll,
                ),
                child: Icon(icon, size: 22, color: AppColors.primary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
              if (isSelected)
                const Icon(Icons.check_circle, color: AppColors.primary),
            ],
          ),
        ),
      ),
    );
  }
}
