import 'package:finance/Screen/pages/pin_screen.dart';
import 'package:finance/database/data_reset.dart';
import 'package:finance/security/service/pin_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// وقتی برنامه قفل است، دکمه‌ی Back نباید به صفحه‌های پشت قفل برسد.
/// باید قبل از runApp ثبت شود تا زودتر از Navigator اصلی خبردار شود.
class LockBackGuard with WidgetsBindingObserver {
  LockBackGuard._();

  static final LockBackGuard _instance = LockBackGuard._();
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  static bool locked = false;

  static void register() {
    WidgetsBinding.instance.addObserver(_instance);
  }

  @override
  Future<bool> didPopRoute() async {
    if (!locked) return false;

    final navigator = navigatorKey.currentState;

    if (navigator != null && navigator.canPop()) {
      navigator.pop(); // بستن دیالوگ روی صفحه‌ی قفل
    } else {
      await SystemNavigator.pop(); // خروج از برنامه
    }

    return true;
  }
}

class AppLockGate extends StatefulWidget {
  final Widget child;

  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  /// مهلت برگشت به برنامه
  static const Duration _grace = Duration(seconds: 30);

  bool _ready = false;
  bool _locked = false;
  bool _initFailed = false;

  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeSecurity();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LockBackGuard.locked = false;
    super.dispose();
  }

  Future<void> _initializeSecurity() async {
    try {
      await PinService.initialize();

      if (!mounted) return;

      setState(() {
        _locked = PinService.isEnabled;
        _ready = true;
        _initFailed = false;
      });
    } catch (e, stackTrace) {
      debugPrint('Security initialization failed: ${e.runtimeType}');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _initFailed = true;
        _ready = false;
      });
    }
  }

  Future<void> _retryInitialization() async {
    setState(() {
      _initFailed = false;
      _ready = false;
    });

    await _initializeSecurity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_ready || _locked) return;

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        _pausedAt ??= DateTime.now();
        break;

      case AppLifecycleState.resumed:
        final pausedAt = _pausedAt;
        _pausedAt = null;

        if (pausedAt == null || !PinService.isEnabled) return;

        if (DateTime.now().difference(pausedAt) >= _grace) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _locked = true);
        }
        break;

      case AppLifecycleState.detached:
        break;
    }
  }

  void _onUnlock() {
    if (!mounted) return;

    setState(() {
      _locked = false;
      _pausedAt = null;
    });
  }

  /// پاک‌سازی داده‌ها در صورت فراموشی PIN
  Future<void> _onForgot() async {
    try {
      await clearAllData();
      await PinService.disable();
    } catch (e, stackTrace) {
      // پاک‌سازی ناقص بود؛ برنامه قفل می‌ماند.
      debugPrint('Reset failed: ${e.runtimeType}');
      debugPrintStack(stackTrace: stackTrace);
      return;
    }

    _onUnlock();
  }

  @override
  Widget build(BuildContext context) {
    LockBackGuard.locked = _ready && _locked;

    if (!_ready && !_initFailed) {
      return const Scaffold(
        backgroundColor: Color(0xFF0E1B3D),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (_initFailed) {
      return Scaffold(
        backgroundColor: const Color(0xFF0E1B3D),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 48, color: Colors.white),
                const SizedBox(height: 16),
                const Text(
                  'بررسی امنیت برنامه ناموفق بود',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _retryInitialization,
                  child: const Text('تلاش مجدد'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Stack(
      children: [
        // پشت قفل، فوکوس و صفحه‌خوان غیرفعال است.
        ExcludeFocus(
          excluding: _locked,
          child: ExcludeSemantics(excluding: _locked, child: widget.child),
        ),
        if (_locked)
          Positioned.fill(
            child: HeroControllerScope.none(
              child: Navigator(
                key: LockBackGuard.navigatorKey,
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => PinScreen(
                    mode: PinMode.verify,
                    title: 'قفل برنامه',
                    allowBiometric: true,
                    onSuccess: _onUnlock,
                    onForgot: _onForgot,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
