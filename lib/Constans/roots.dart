import 'package:finance/Constans/constans.dart';
import 'package:finance/Screen/pages/budget_screen.dart';
import 'package:finance/Screen/pages/insights_screen.dart';
import 'package:finance/Screen/pages/profile_screen.dart';
import 'package:finance/Screen/pages/transactions_screen.dart';
import 'package:finance/Screen/pages/home_screen.dart';
import 'package:finance/widget/custom_bottm_nav_widget.dart';
import 'package:finance/widget/tab_notifier.dart';
import 'package:flutter/material.dart';

class RootPage extends StatelessWidget {
  const RootPage({super.key});

  static final List<Widget> _screens = [
    HomeScreen(),
    Transactionsscreen(),
    Budgetsscreen(),
    Insightsscreen(),
    Profilescreen(),
  ];

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: activeTab,
      builder: (context, index, _) {
        final safeIndex = index >= 0 && index < _screens.length ? index : 0;

        return Scaffold(
          backgroundColor: Constans.background,
          extendBody: true,
          body: IndexedStack(index: safeIndex, children: _screens),
          bottomNavigationBar: const CustomBottomNav(),
        );
      },
    );
  }
}
