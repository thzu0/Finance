import 'dart:io';

import 'package:finance/Constans/constans.dart';
import 'package:finance/Screen/setting/about_us_screen.dart';
import 'package:finance/Screen/setting/account_security_screen.dart';
import 'package:finance/Screen/setting/app_setting.dart';
import 'package:finance/Screen/setting/credit_card_screen.dart';
import 'package:finance/Screen/setting/help_support_screen.dart';
import 'package:finance/Screen/setting/notification_screen.dart';
import 'package:finance/Screen/pages/noxa_plus_screen.dart';
import 'package:finance/database/app_setting.dart';
import 'package:finance/services/avatar/avatar_service.dart';
import 'package:finance/utils/form_widget.dart';
import 'package:finance/widget/app_glow_background.dart';
import 'package:finance/widget/glass_box_widget.dart';
import 'package:finance/widget/app_tour.dart';
import 'package:finance/widget/tab_notifier.dart';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:page_transition/page_transition.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

class _ProfileOption {
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  const _ProfileOption({
    required this.icon,
    required this.title,
    required this.onTap,
  });
}

class Profilescreen extends StatefulWidget {
  final ImageProvider? avatar;

  const Profilescreen({super.key, this.avatar});

  @override
  State<Profilescreen> createState() => _ProfilescreenState();
}

class _ProfilescreenState extends State<Profilescreen> {
  final _s = AppSettings.instance;
  final _settingsKey = GlobalKey();
  final _headerKey = GlobalKey();
  final _optionsKey = GlobalKey();

  late String _name = _s.get<String>('name', 'بدون نام');
  late String _email = _s.get<String>('email', 'email@example.com');

  @override
  void initState() {
    super.initState();
    _s.changes.addListener(_onSettingsChanged);
    activeTab.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    _s.changes.removeListener(_onSettingsChanged);
    activeTab.removeListener(_onTabChanged);
    super.dispose();
  }

  void _onTabChanged() {
    if (activeTab.value == 4) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeStartTour();
      });
    }
  }

  Future<void> _maybeStartTour() async {
    if (!mounted || activeTab.value != 4 || _s.tourSeen('profile')) {
      return;
    }

    await Future.delayed(const Duration(milliseconds: 300));

    if (!mounted || activeTab.value != 4) return;

    AppTour.showOnce(
      context,
      page: 'profile',
      seen: _s.tourSeen('profile'),
      isMounted: () => mounted,
      markSeen: () => _s.setTourSeen('profile'),
      steps: [
        TourStep(
          _settingsKey,
          'تنظیمات برنامه',
          'واحد پول، نوع ارقام، مخفی کردن مبالغ، خواندن خودکار پیامک و خروجی PDF اینجاست. گزینه‌ی «نمایش دوباره‌ی آموزش» هم همین‌جاست.',
        ),
        TourStep(
          _headerKey,
          'پروفایل تو',
          'اسم و ایمیلی که توی بخش «حساب کاربری و امنیت» وارد کردی اینجا نمایش داده می‌شه.',
        ),
        TourStep(
          _optionsKey,
          'بخش‌های دیگه',
          'امنیت حساب، اعلان‌ها، کارت‌های بانکی (برای خواندن پیامک لازمه)، راهنما و درباره‌ی ما.',
          align: ContentAlign.top,
        ),
      ],
    );
  }

  void _onSettingsChanged() {
    if (!mounted) return;

    setState(() {
      _name = _s.get<String>('name', 'بدون نام');
      _email = _s.get<String>('email', 'email@example.com');
    });
  }

  Future<void> _changeAvatar() async {
    final hasPhoto = AvatarService.path != null;

    final i = await showGlassOptionSheet(
      context,
      title: 'عکس پروفایل',
      options: [
        const GlassOption(Icons.photo_library_outlined, 'انتخاب از گالری'),
        const GlassOption(Icons.photo_camera_outlined, 'گرفتن عکس'),
        if (hasPhoto) const GlassOption(Icons.delete_outline, 'حذف عکس'),
      ],
    );

    if (i == null || !mounted) return;

    try {
      if (i == 0) {
        final success = await AvatarService.pick(ImageSource.gallery);
        if (!success) return;
      } else if (i == 1) {
        final success = await AvatarService.pick(ImageSource.camera);
        if (!success) return;
      } else if (i == 2) {
        await AvatarService.remove();
      }

      if (!mounted) return;

      setState(() {});
    } catch (e) {
      debugPrint('avatar failed: $e');

      if (!mounted) return;

      showGlassSnack(context, 'انتخاب عکس ناموفق بود');
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = <_ProfileOption>[
      _ProfileOption(
        icon: Icons.workspace_premium_outlined,
        title: 'Noxa Plus',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(
              type: PageTransitionType.fade,
              child: const NoxaPlusScreen(),
            ),
          );
        },
      ),
      _ProfileOption(
        icon: Icons.shield_outlined,
        title: 'حساب کاربری و امنیت',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(
              type: PageTransitionType.fade,
              child: Accountsecurityscreen(),
            ),
          );
        },
      ),
      _ProfileOption(
        icon: Icons.notifications_none,
        title: 'اعلان‌ها',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(
              type: PageTransitionType.fade,
              child: Notificationsscreen(),
            ),
          );
        },
      ),
      _ProfileOption(
        icon: Icons.credit_card,
        title: 'کارت ها ',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(
              type: PageTransitionType.fade,
              child: CreditCardScreen(),
            ),
          );
        },
      ),
      _ProfileOption(
        icon: Icons.help_outline,
        title: 'راهنما و پشتیبانی',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(
              type: PageTransitionType.fade,
              child: Helpsupportscreen(),
            ),
          );
        },
      ),
      _ProfileOption(
        icon: Icons.info_outline,
        title: 'درباره ی ما',
        onTap: () {
          Navigator.push(
            context,
            PageTransition(type: PageTransitionType.fade, child: Aboutscreen()),
          );
        },
      ),
    ];

    return Scaffold(
      backgroundColor: Constans.background,
      extendBodyBehindAppBar: true,
      extendBody: true,
      appBar: AppBar(
        toolbarHeight: 80,
        backgroundColor: Colors.transparent,
        elevation: 0.0,
        leadingWidth: 72,
        leading: Padding(
          padding: const EdgeInsets.only(left: 16),
          child: IconButton(
            key: _settingsKey,
            onPressed: () {
              Navigator.push(
                context,
                PageTransition(
                  type: PageTransitionType.fade,
                  child: Appsettingsscreen(),
                ),
              );
            },
            icon: const Icon(
              Icons.settings_outlined,
              color: Constans.textPrimary,
              size: 28,
            ),
          ),
        ),
        actions: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              Padding(
                padding: EdgeInsets.only(right: 15),
                child: Text(
                  'پروفایل',
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    color: Constans.textPrimary,
                    fontFamily: 'Lalezar',
                    fontSize: 28,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      body: AppGlowBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                children: <Widget>[
                  KeyedSubtree(key: _headerKey, child: _buildHeader()),
                  const SizedBox(height: 40),
                  KeyedSubtree(
                    key: _optionsKey,
                    child: _buildOptionsCard(options),
                  ),
                  const SizedBox(height: 110),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // عکس + اسم + ایمیل
  Widget _buildHeader() {
    final path = AvatarService.path;

    final ImageProvider? img = path != null
        ? FileImage(File(path))
        : widget.avatar;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4C7DFF), Color(0xFF7C5CFF)],
              ),
            ),
            child: GestureDetector(
              onTap: _changeAvatar,
              child: Stack(
                children: [
                  CircleAvatar(
                    radius: 45,
                    backgroundColor: const Color(0xFF0B1B4A),
                    backgroundImage: img,
                    child: img == null
                        ? Icon(
                            Icons.person,
                            size: 40,
                            color: Constans.textSecondary,
                          )
                        : null,
                  ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF4C7DFF),
                      ),
                      child: const Icon(
                        Icons.camera_alt,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name,
                  style: const TextStyle(
                    fontFamily: 'Lalezar',
                    fontSize: 30,
                    color: Constans.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _email,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: 'Vazirmatn',
                    fontSize: 15,
                    color: Constans.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // کارت گزینه‌ها
  Widget _buildOptionsCard(List<_ProfileOption> options) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassBox(
        padding: const EdgeInsets.symmetric(),
        child: Column(
          children: [
            for (int i = 0; i < options.length; i++) ...[
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: options[i].onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          options[i].icon,
                          color: Constans.textSecondary,
                          size: 26,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            options[i].title,
                            style: const TextStyle(
                              fontFamily: 'Lalezar',
                              fontSize: 18,
                              color: Constans.textPrimary,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.chevron_right,
                          color: Constans.textSecondary,
                          size: 24,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (i != options.length - 1)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 18,
                  endIndent: 18,
                  color: const Color(0xFF4C7DFF).withValues(alpha: 0.18),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
