import 'package:finance/Screen/pages/pin_screen.dart';
import 'package:finance/database/data_reset.dart';
import 'package:finance/security/service/pin_service.dart';
import 'package:flutter/material.dart';

class AppLockGate extends StatefulWidget {
  final Widget child;

  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  /// مهلت برگشت به برنامه
  static const Duration _grace = Duration(seconds: 30);

  bool _locked = false;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    // isEnabled یک getter استاتیک است.
    _locked = PinService.isEnabled;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // هنگام نمایش صفحه قفل، تغییرات lifecycle نادیده گرفته می‌شوند.
    if (_locked) return;

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        _pausedAt ??= DateTime.now();
        break;

      case AppLifecycleState.resumed:
        final pausedAt = _pausedAt;
        _pausedAt = null;

        if (pausedAt == null) return;

        if (!PinService.isEnabled) return;

        final awayDuration = DateTime.now().difference(pausedAt);

        if (awayDuration > _grace) {
          setState(() {
            _locked = true;
          });
        }
        break;

      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // صفحه اصلی زیر قفل باقی می‌ماند.
        widget.child,

        if (_locked)
          Positioned.fill(
            child: PinScreen(
              key: const ValueKey('lock'),
              mode: PinMode.verify,
              title: 'قفل برنامه',
              allowBiometric: true,
              onSuccess: () {
                if (!mounted) return;

                setState(() {
                  _locked = false;
                });
              },
              onForgot: () async {
                await clearAllData();
                await PinService.disable();

                if (!mounted) return;

                setState(() {
                  _locked = false;
                });
              },
            ),
          ),
      ],
    );
  }
}
