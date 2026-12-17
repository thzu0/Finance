import 'dart:io';

import 'package:finance/Constans/constans.dart';
import 'package:finance/Screen/setting/notification_history_screen.dart';
import 'package:finance/database/app_setting.dart';
import 'package:finance/services/avatar/avatar_service.dart';
import 'package:finance/services/notification/notification_service.dart';
import 'package:finance/widget/app_glow_background.dart';
import 'package:finance/widget/build_home_page_container_widget.dart';
import 'package:finance/widget/glass_box_widget.dart';
import 'package:finance/widget/glowAvatar.dart';
import 'package:flutter/material.dart';
import 'package:page_transition/page_transition.dart';
import 'package:finance/widget/app_tour.dart';
import 'package:finance/widget/tab_notifier.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _s = AppSettings.instance;

  final _bellKey = GlobalKey();
  final _balanceKey = GlobalKey();
  final _actionsKey = GlobalKey();
  final _monthKey = GlobalKey();
  final _spendingKey = GlobalKey();

  late String _name = _s.get<String>('name', 'بدون نام');

  @override
  void initState() {
    super.initState();

    _s.changes.addListener(_onSettingsChanged);
    activeTab.addListener(_onTabChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeStartTour();
    });
  }

  @override
  void dispose() {
    _s.changes.removeListener(_onSettingsChanged);
    activeTab.removeListener(_onTabChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (!mounted) return;

    setState(() {
      _name = _s.get<String>('name', 'بدون نام');
    });
  }

  void _onTabChanged() {
    if (activeTab.value == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeStartTour();
      });
    }
  }

  Future<void> _maybeStartTour() async {
    if (!mounted || activeTab.value != 0 || _s.tourSeen('home')) {
      return;
    }

    await Future.delayed(const Duration(milliseconds: 300));

    if (!mounted || activeTab.value != 0) return;

    AppTour.showOnce(
      context,
      page: 'home',
      seen: _s.tourSeen('home'),
      isMounted: () => mounted,
      markSeen: () => _s.setTourSeen('home'),
      steps: [
        TourStep(
          _bellKey,
          'اعلان‌ها',
          'از این قسمت می‌تونی اعلان‌ها و یادآوری‌های برنامه رو ببینی.',
        ),
        TourStep(
          _balanceKey,
          'موجودی حساب',
          'موجودی و وضعیت مالی خودت رو اینجا مشاهده می‌کنی.',
        ),
        TourStep(
          _actionsKey,
          'عملیات سریع',
          'برای ثبت تراکنش و دسترسی به بخش‌های اصلی از این قسمت استفاده کن.',
        ),
        TourStep(
          _monthKey,
          'گزارش ماهانه',
          'خلاصه وضعیت مالی ماه جاری اینجا نمایش داده می‌شه.',
        ),
        TourStep(
          _spendingKey,
          'هزینه‌ها',
          'می‌تونی روند هزینه‌ها و مخارجت رو بررسی کنی.',
          align: ContentAlign.top,
        ),
      ],
    );
  }

  String _greeting() {
    final now = DateTime.now().toUtc().add(
      const Duration(hours: 3, minutes: 30),
    );

    if (now.hour >= 5 && now.hour < 12) {
      return 'صبح بخیر';
    } else if (now.hour >= 12 && now.hour < 17) {
      return 'ظهر بخیر';
    } else if (now.hour >= 17 && now.hour < 21) {
      return 'عصر بخیر';
    } else {
      return 'شب بخیر';
    }
  }

  @override
  Widget build(BuildContext context) {
    final avatarPath = AvatarService.path;

    return Scaffold(
      backgroundColor: Constans.background,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  avatarPath != null
                      ? GlowAvatar(imageProvider: FileImage(File(avatarPath)))
                      : Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xFF1B2A55),
                          ),
                          child: const Icon(
                            Icons.person,
                            color: Constans.textSecondary,
                          ),
                        ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _greeting(),
                          style: const TextStyle(
                            fontFamily: 'Vazirmatn',
                            fontSize: 12,
                            color: Constans.textSecondary,
                          ),
                        ),
                        Text(
                          _name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Lalezar',
                            fontSize: 20,
                            color: Constans.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            _NotificationBell(key: _bellKey),
          ],
        ),
      ),
      body: AppGlowBackground(
        child: SafeArea(
          child: BuildHomePage(
            size: MediaQuery.sizeOf(context),
            balanceKey: _balanceKey,
            actionsKey: _actionsKey,
            monthKey: _monthKey,
            spendingKey: _spendingKey,
          ),
        ),
      ),
    );
  }
}

class _NotificationBell extends StatelessWidget {
  const _NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: NotificationService.watchUnreadCount(),
      builder: (context, snapshot) {
        final count = snapshot.data ?? 0;

        return IconButton(
          onPressed: () {
            Navigator.push(
              context,
              PageTransition(
                type: PageTransitionType.fade,
                child: NotificationsHistoryScreen(),
              ),
            );
          },
          icon: Stack(
            clipBehavior: Clip.none,
            children: [
              const Icon(
                Icons.notifications_none,
                color: Constans.textPrimary,
                size: 28,
              ),
              if (count > 0)
                Positioned(
                  top: -5,
                  right: -5,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: Colors.red,
                      shape: BoxShape.circle,
                    ),
                    constraints: const BoxConstraints(
                      minWidth: 17,
                      minHeight: 17,
                    ),
                    child: Text(
                      count > 99 ? '99+' : '$count',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
