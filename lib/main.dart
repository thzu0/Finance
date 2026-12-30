import 'package:finance/Constans/roots.dart';
import 'package:finance/Onboard/onboarding_page.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/database/card_service.dart';
import 'package:finance/database/data_reset.dart';
import 'package:finance/database/seed_categories.dart';

import 'package:finance/security/service/secure_store.dart';
import 'package:finance/security/widget/app_lock_gate.dart';

import 'package:finance/services/background/background_task_dispatcher.dart';
import 'package:finance/services/notification/notification_history.dart';
import 'package:finance/services/notification/notification_scheduler.dart';

import 'package:finance/services/prefs_service.dart';
import 'package:finance/services/sms/sms_sync_service.dart';
import 'package:finance/subscription/noxa_plus_billing_service.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:persian_datetime_picker/persian_datetime_picker.dart';
import 'package:workmanager/workmanager.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LockBackGuard.register();

  late final bool hasSeenOnboarding;

  // مراحل ضروری
  try {
    await SecureStore.instance.load();
    await AppSettings.instance.load();

    // بازیابی پاک‌سازی نیمه‌تمام، پیش از راه‌اندازی سرویس‌ها
    await recoverPendingDataReset();

    await CardService.instance.initialize();
    await seedCategoriesIfEmpty();

    hasSeenOnboarding = await PrefsService.hasSeenOnboarding();
  } catch (e, stackTrace) {
    debugPrint('Startup failed: ${e.runtimeType}');
    debugPrintStack(stackTrace: stackTrace);

    runApp(const StartupErrorApp());
    return;
  }

  // مراحل غیرضروری
  try {
    await LocalPushService.instance.init();

    // بررسی کلیک روی اعلان هنگام بسته بودن برنامه
    try {
      await LocalPushService.instance.handleInitialNotification();
    } catch (e, stackTrace) {
      debugPrint('Initial notification handling failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }

    // درخواست مجوز فقط در اجرای اصلی برنامه
    try {
      await LocalPushService.instance.requestPermissions();
    } catch (e, stackTrace) {
      debugPrint('Notification permission request failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }

    await Workmanager().initialize(callbackDispatcher);

    // تسک اصلی دوره‌ای، هر ۱۵ دقیقه
    final budgetWorkerEnabled =
        AppSettings.instance.get<bool>('notif_enabled', true) &&
        AppSettings.instance.get<bool>('notif_budget_alert', true);

    try {
      if (budgetWorkerEnabled) {
        await Workmanager().registerPeriodicTask(
          taskCheckBudget,
          taskCheckBudget,
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.notRequired),
        );
      } else {
        await Workmanager().cancelByUniqueName(taskCheckBudget);
      }
    } catch (e, stackTrace) {
      debugPrint('Budget Worker startup setup failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    }

    await NotificationScheduler.instance.syncAll();
  } catch (e, stackTrace) {
    debugPrint('Notification setup failed: ${e.runtimeType}');
    debugPrintStack(stackTrace: stackTrace);
  }

  runApp(MyApp(showOnboarding: !hasSeenOnboarding));
}

class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Color(0xFF0E1B3D),
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'باز کردن اطلاعات برنامه ناموفق بود.\n'
              'برنامه را کامل ببند و دوباره باز کن.\n'
              'برنامه را حذف نکن و داده‌هایش را پاک نکن.',
              textAlign: TextAlign.center,
              textDirection: TextDirection.rtl,
              style: TextStyle(color: Colors.white, fontSize: 16),
            ),
          ),
        ),
      ),
    );
  }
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

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await NoxaPlusBillingService.instance.refreshEntitlement();
      } catch (e) {
        debugPrint('Noxa Plus entitlement refresh failed: ${e.runtimeType}');
      }
      await SmsSyncService.sync();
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
      NoxaPlusBillingService.instance.refreshEntitlement().catchError((error) {
        debugPrint('Noxa Plus entitlement refresh failed: ${error.runtimeType}');
      });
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
