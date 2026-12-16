import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../constants/app_motion.dart';
import '../constants/app_spacing.dart';
import '../constants/app_strings.dart';
import '../providers/transaction_provider.dart';
import '../providers/insights_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/savings_provider.dart';
import '../providers/intelligence_provider.dart';
import '../services/notification_service.dart';
import '../widgets/finora_ai_icon.dart';
import '../widgets/glass_container.dart';
import 'dashboard_screen.dart';
import 'transactions_screen.dart';
import 'budget_screen.dart';
import 'savings_screen.dart';
import 'health_score_screen.dart';
import 'chat_screen.dart';
import 'calculator_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  int _currentIndex = 0;

  // Subtle fade/settle played on every tab switch — IndexedStack itself
  // is untouched so each tab keeps its preserved scroll position/state,
  // this only decorates the swap between them.
  late final AnimationController _tabFade = AnimationController(
    vsync: this,
    duration: AppMotion.fast,
  )..value = 1.0;

  final List<Widget> _screens = const [
  DashboardScreen(),
  TransactionsScreen(),
  BudgetScreen(),
  SavingsScreen(),
  HealthScoreScreen(),
];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Load initial data
      context.read<TransactionProvider>().fetchTransactions();
      context.read<TransactionProvider>().fetchMonthlySummary();
      context.read<TransactionProvider>().fetchReviewInbox();
      context.read<InsightsProvider>().fetchAllInsights();
      context.read<SubscriptionProvider>().fetchAll();
      context.read<SavingsProvider>().fetchAll();
      context.read<IntelligenceProvider>().fetchSummary();

      // Initialize push notifications after user is logged in
      await NotificationService.initialize();
    });

    // A demo "sms_import" push finished saving a transaction — refresh
    // live instead of waiting for the user to pull-to-refresh.
    NotificationService.importEvents.addListener(_onSmsImported);
  }

  void _onSmsImported() {
    if (!mounted) return;
    context.read<TransactionProvider>().refresh();
    context.read<InsightsProvider>().fetchAllInsights();
    context.read<SavingsProvider>().fetchAll();
    // Imports re-run subscription detection and savings reconciliation server-side.
    context.read<SubscriptionProvider>().fetchAll();
    // Imports also run the unusual-spending scan; refresh insights + badge.
    context.read<IntelligenceProvider>().fetchSummary();
  }

  @override
  void dispose() {
    NotificationService.importEvents.removeListener(_onSmsImported);
    _tabFade.dispose();
    super.dispose();
  }

  void _onTabSelected(int index) {
    if (index == _currentIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _currentIndex = index);
    _tabFade.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      extendBody: true,
      body: AnimatedBuilder(
        animation: _tabFade,
        builder: (context, child) {
          final t = CurvedAnimation(
            parent: _tabFade,
            curve: AppMotion.smooth,
          ).value;
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1 - t) * 6),
              child: child,
            ),
          );
        },
        child: IndexedStack(
          index: _currentIndex,
          children: _screens,
        ),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _FloatingAIButton(),
          const SizedBox(height: 14),
          _CalculatorFAB(),
        ],
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      bottomNavigationBar: _GlassNavBar(
        currentIndex: _currentIndex,
        onSelect: _onTabSelected,
      ),
    );
  }
}

// ==========================================================
// BOTTOM NAV — floating frosted pill, replaces the stock
// Material NavigationBar to match the app's glass design language.
// ==========================================================
class _GlassNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onSelect;

  const _GlassNavBar({required this.currentIndex, required this.onSelect});

  static const _items = [
    (icon: Icons.home_outlined, selectedIcon: Icons.home, label: AppStrings.tabHome),
    (icon: Icons.receipt_long_outlined, selectedIcon: Icons.receipt_long, label: AppStrings.tabTransactions),
    (icon: Icons.account_balance_wallet_outlined, selectedIcon: Icons.account_balance_wallet, label: AppStrings.tabBudget),
    (icon: Icons.savings_outlined, selectedIcon: Icons.savings, label: 'Savings'),
    (icon: Icons.favorite_outline, selectedIcon: Icons.favorite, label: AppStrings.tabHealth),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      // bottom:false — don't auto-reserve the full home-indicator inset;
      // sit closer to the true screen edge instead (small manual gap
      // below), pushing the pill further down than a plain SafeArea would.
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: GlassContainer(
          // Neutral white tint instead of any brand color — every card
          // in the app uses a green or gold tint, so a plain frosted-white
          // pill reads unmistakably as its own floating layer on every
          // tab, rather than blending into whichever accent color the
          // content behind it happens to use.
          color: Colors.white,
          borderRadius: Radii.pillAll,
          blurSigma: 22,
          tintOpacityStart: 0.14,
          tintOpacityEnd: 0.05,
          borderOpacity: 0.22,
          // A flat black AppShadows.floating here reads as a dark panel
          // behind the bar on plain backgrounds (only camouflaged on
          // Home by its colorful cards) — a soft white glow keeps that
          // same neutral, theme-agnostic feel instead.
          boxShadow: AppShadows.coloredGlow(Colors.white, opacity: 0.10),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              for (int i = 0; i < _items.length; i++)
                _NavItem(
                  icon: _items[i].icon,
                  selectedIcon: _items[i].selectedIcon,
                  label: _items[i].label,
                  selected: currentIndex == i,
                  onTap: () => onSelect(i),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding:
            EdgeInsets.symmetric(horizontal: selected ? 16 : 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary.withOpacity(0.16) : null,
          borderRadius: Radii.pillAll,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? selectedIcon : icon,
              size: 22,
              color: selected
                  ? AppColors.primary.withOpacity(0.85)
                  : AppColors.textSecondary,
              shadows: selected
                  ? [Shadow(color: AppColors.primaryLight.withOpacity(0.45), blurRadius: 10)]
                  : null,
            ),
            if (selected) ...[
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: AppColors.primary.withOpacity(0.85),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  shadows: [
                    Shadow(color: AppColors.primaryLight.withOpacity(0.4), blurRadius: 8),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FloatingAIButton extends StatefulWidget {
  @override
  State<_FloatingAIButton> createState() => _FloatingAIButtonState();
}

class _FloatingAIButtonState extends State<_FloatingAIButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => Navigator.of(context).push(
        AppRoute(
          builder: (_) => const ChatScreen(),
          fullscreenDialog: true,
        ),
      ),
      child: SizedBox(
        width: 84,
        height: 84,
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final t = _pulseController.value;
            final haloScale = 1.0 + (t * 0.4);
            final haloOpacity = (1.0 - t) * 0.35;
            return Stack(
              alignment: Alignment.center,
              children: [
                Transform.scale(
                  scale: haloScale,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.primary.withOpacity(haloOpacity),
                    ),
                  ),
                ),
                child!,
              ],
            );
          },
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.25)),
              boxShadow: AppShadows.coloredGlow(AppColors.primary, opacity: 0.4),
            ),
            child: const FinoraAiIcon(
              color: Colors.white,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}

// ==========================================================
// CALCULATOR FAB — smaller, secondary floating button stacked under
// the AI assistant button. Gold (not green) to match the app's
// existing convention of gold = financial/wealth tool.
// ==========================================================
class _CalculatorFAB extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return PressableScale(
      onTap: () => Navigator.of(context).push(
        AppRoute(
          builder: (_) => const CalculatorScreen(),
          fullscreenDialog: true,
        ),
      ),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          gradient: AppColors.goldGradient,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withOpacity(0.25)),
          boxShadow: AppShadows.coloredGlow(AppColors.gold, opacity: 0.35),
        ),
        child: const Icon(
          Icons.calculate_rounded,
          color: Colors.white,
          size: 20,
        ),
      ),
    );
  }
}
