import 'package:finance/Constans/roots.dart';
import 'package:finance/Onboard/onboarding_page.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/database/card_service.dart';
import 'package:finance/database/seed_categories.dart';

import 'package:finance/security/service/secure_store.dart';
import 'package:finance/security/widget/app_lock_gate.dart';

import 'package:finance/services/background/background_task_dispatcher.dart';
import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_scheduler.dart';

import 'package:finance/services/prefs_service.dart';
import 'package:finance/services/sms/sms_sync_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:persian_datetime_picker/persian_datetime_picker.dart';
import 'package:workmanager/workmanager.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // مرحله ۱: بارگذاری اطلاعات حساس
  await SecureStore.instance.load();

  // مرحله ۲: بارگذاری تنظیمات قدیمی
  await AppSettings.instance.load();

  // مرحله ۳: انتقال اطلاعات کارت بانکی قدیمی
  // از settings.json به Secure Storage
  await CardService.instance.initialize();

  // مرحله ۴: آماده‌سازی دیتابیس رمزگذاری‌شده
  await seedCategoriesIfEmpty();

  // مرحله ۵: راه‌اندازی اعلان‌ها
  await LocalPushService.instance.init();

  // مرحله ۶: راه‌اندازی وظایف پس‌زمینه
  await Workmanager().initialize(callbackDispatcher);

  await Workmanager().registerPeriodicTask(
    taskCheckBudget,
    taskCheckBudget,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.notRequired),
  );

  // مرحله ۷: همگام‌سازی اعلان‌ها
  await NotificationScheduler.instance.syncAll();

  // مرحله ۸: بررسی وضعیت آموزش اولیه
  final hasSeenOnboarding = await PrefsService.hasSeenOnboarding();

  // مرحله ۹: اجرای برنامه
  runApp(MyApp(showOnboarding: !hasSeenOnboarding));
}

class MyApp extends StatefulWidget {
  final bool showOnboarding;

  const MyApp({super.key, this.showOnboarding = true});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      SmsSyncService.sync();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      SmsSyncService.sync();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      builder: (context, child) {
        return AppLockGate(child: child ?? const SizedBox());
      },
      debugShowCheckedModeBanner: false,
      supportedLocales: const [Locale('en', 'US'), Locale('fa', 'IR')],
      localizationsDelegates: const [
        PersianMaterialLocalizations.delegate,
        PersianCupertinoLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        fontFamily: 'Vazirmatn',
        textTheme: Theme.of(
          context,
        ).textTheme.apply(displayColor: Colors.white),
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: widget.showOnboarding ? const OnboardingPage() : const RootPage(),
    );
  }
}
