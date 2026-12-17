import 'dart:async';

import 'package:finance/Constans/constans.dart';
import 'package:finance/database/app_setting.dart';
import 'package:finance/security/service/biometrics_service.dart';
import 'package:finance/security/service/pin_service.dart';
import 'package:finance/utils/form_widget.dart';
import 'package:finance/widget/app_glow_background.dart';
import 'package:finance/widget/glass_box_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum PinMode { setup, verify }

class PinScreen extends StatefulWidget {
  final PinMode mode;
  final String title;
  final VoidCallback? onSuccess;
  final Future<void> Function()? onForgot;
  final bool allowBiometric;

  const PinScreen({
    super.key,
    required this.mode,
    required this.title,
    this.onSuccess,
    this.onForgot,
    this.allowBiometric = false,
  });

  @override
  State<PinScreen> createState() => _PinScreenState();
}

class _PinScreenState extends State<PinScreen> {
  static const int _len = 4;

  String _entry = '';
  String? _first;
  String? _error;

  DateTime? _lockedUntil;
  Timer? _lockTimer;

  bool _bioTried = false;
  bool _submitting = false;

  String get _hint {
    if (widget.mode == PinMode.verify) {
      return 'رمز رو وارد کن';
    }

    return _first == null ? 'رمز جدید رو وارد کن' : 'رمز رو دوباره وارد کن';
  }

  bool get _canUseBio =>
      widget.allowBiometric &&
      widget.mode == PinMode.verify &&
      BiometricService.isEnabled;

  bool get _isLocked {
    final until = _lockedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  String get _displayError {
    final until = _lockedUntil;

    if (until != null && DateTime.now().isBefore(until)) {
      final seconds = until.difference(DateTime.now()).inSeconds + 1;

      return 'تلاش‌های زیاد؛ $seconds ثانیه صبر کن';
    }

    return _error ?? '';
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeScreen();
    });
  }

  /// بررسی وضعیت قفل ذخیره‌شده
  Future<void> _initializeScreen() async {
    await _refreshLockState();

    if (!mounted) return;

    if (_canUseBio && !_isLocked) {
      await _tryBiometric();
    }
  }

  /// دریافت وضعیت قفل از Secure Storage
  Future<void> _refreshLockState() async {
    if (widget.mode != PinMode.verify) return;

    final remaining = await PinService.getLockRemaining();

    if (!mounted) return;

    if (remaining == null) {
      _lockTimer?.cancel();

      setState(() {
        _lockedUntil = null;
        _error = null;
      });

      return;
    }

    setState(() {
      _lockedUntil = DateTime.now().add(remaining);
      _entry = '';
      _error = null;
    });

    _startLockTimer();
  }

  /// نمایش زمان باقی‌مانده قفل
  void _startLockTimer() {
    _lockTimer?.cancel();

    _lockTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }

      final until = _lockedUntil;

      if (until == null) {
        timer.cancel();
        return;
      }

      if (DateTime.now().isBefore(until)) {
        setState(() {});
        return;
      }

      timer.cancel();

      await _refreshLockState();
    });
  }

  void _buzz([bool heavy = false]) {
    if (!AppSettings.instance.get<bool>('haptic', true)) {
      return;
    }

    if (heavy) {
      HapticFeedback.heavyImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  void _done() {
    if (widget.onSuccess != null) {
      widget.onSuccess!();
    } else {
      Navigator.pop(context, true);
    }
  }

  /// احراز هویت بیومتریک
  Future<void> _tryBiometric() async {
    // جلوگیری از دور زدن قفل موقت با اثر انگشت
    if (_bioTried || !_canUseBio || _isLocked) {
      return;
    }

    _bioTried = true;

    final ok = await BiometricService.authenticate();

    if (!mounted) return;

    if (ok) {
      await PinService.resetFailedAttempts();

      if (!mounted) return;

      _done();
    } else {
      setState(() {});
    }
  }

  void _press(String digit) {
    if (_isLocked || _submitting) return;

    if (_entry.length >= _len) return;

    _buzz();

    setState(() {
      _entry += digit;
      _error = null;
    });

    if (_entry.length == _len) {
      _submit();
    }
  }

  void _backspace() {
    if (_isLocked || _submitting || _entry.isEmpty) {
      return;
    }

    setState(() {
      _entry = _entry.substring(0, _entry.length - 1);
    });
  }

  /// بررسی یا ثبت PIN
  Future<void> _submit() async {
    if (_submitting || _isLocked) return;

    _submitting = true;

    final enteredPin = _entry;

    await Future.delayed(const Duration(milliseconds: 120));

    if (!mounted) return;

    try {
      if (widget.mode == PinMode.verify) {
        final valid = await PinService.verify(enteredPin);

        if (!mounted) return;

        if (valid) {
          await PinService.resetFailedAttempts();

          if (!mounted) return;

          _done();
          return;
        }

        // ثبت تلاش ناموفق در Secure Storage
        final remaining = await PinService.recordFailedAttempt();

        if (!mounted) return;

        _buzz(true);

        setState(() {
          _entry = '';
          _submitting = false;

          if (remaining != null) {
            _lockedUntil = DateTime.now().add(remaining);
            _error = null;
          } else {
            _error = 'رمز اشتباهه';
          }
        });

        if (remaining != null) {
          _startLockTimer();
        }

        return;
      }

      // حالت تنظیم PIN جدید
      if (_first == null) {
        setState(() {
          _first = enteredPin;
          _entry = '';
          _error = null;
          _submitting = false;
        });

        return;
      }

      if (_first == enteredPin) {
        await PinService.setPin(enteredPin);

        if (!mounted) return;

        _done();
      } else {
        _buzz(true);

        setState(() {
          _first = null;
          _entry = '';
          _error = 'دو رمز یکی نبودن؛ از اول وارد کن';
          _submitting = false;
        });
      }
    } catch (e, stackTrace) {
      debugPrint('PIN verification failed: $e');
      debugPrintStack(stackTrace: stackTrace);

      if (!mounted) return;

      setState(() {
        _entry = '';
        _submitting = false;
        _error = 'بررسی رمز ناموفق بود؛ دوباره تلاش کن';
      });
    }
  }

  /// فراموشی PIN
  Future<void> _forgot() async {
    if (widget.onForgot == null) return;

    final ok = await showGlassConfirm(
      context,
      title: 'فراموشی رمز',
      message:
          'راهی برای بازیابی رمز نیست. برای ادامه باید همه‌ی داده‌های برنامه پاک بشه. ادامه می‌دی؟',
      confirmText: 'پاک کن و ادامه',
      danger: true,
    );

    if (!ok || !mounted) return;

    await widget.onForgot!();
  }

  Widget _key(String key) {
    if (key.isEmpty) {
      return const SizedBox(width: 76, height: 76);
    }

    final isBack = key == '<';

    return GestureDetector(
      onTap: isBack ? _backspace : () => _press(key),
      child: Container(
        width: 76,
        height: 76,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: isBack ? 0 : 0.07),
          border: isBack
              ? null
              : Border.all(color: kAccent.withValues(alpha: 0.25)),
        ),
        child: isBack
            ? Icon(Icons.backspace_outlined, color: Constans.textSecondary)
            : Text(
                toPersianDigits(key),
                style: const TextStyle(
                  fontFamily: 'Vazirmatn',
                  fontSize: 26,
                  fontWeight: FontWeight.w600,
                  color: Constans.textPrimary,
                ),
              ),
      ),
    );
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const rows = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['', '0', '<'],
    ];

    return PopScope(
      canPop: widget.onSuccess == null,
      child: Scaffold(
        backgroundColor: Constans.background,
        body: AppGlowBackground(
          child: SafeArea(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                children: [
                  SizedBox(
                    height: 56,
                    child: Stack(
                      children: [
                        if (widget.onSuccess == null)
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: IconButton(
                              onPressed: () => Navigator.pop(context),
                              icon: Icon(
                                Icons.arrow_forward,
                                color: Constans.textPrimary,
                              ),
                            ),
                          ),

                        // دکمه اثر انگشت هنگام قفل موقت نمایش داده نمی‌شود.
                        if (_canUseBio && !_isLocked)
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: IconButton(
                              onPressed: _tryBiometric,
                              icon: const Icon(
                                Icons.fingerprint,
                                size: 30,
                                color: kAccent,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  const Spacer(),

                  Icon(
                    _canUseBio ? Icons.fingerprint : Icons.lock_outline,
                    size: 40,
                    color: kSectionBlue,
                  ),

                  const SizedBox(height: 14),

                  Text(widget.title, style: glassText(22)),

                  const SizedBox(height: 6),

                  Text(
                    _hint,
                    style: glassText(15, color: Constans.textSecondary),
                  ),

                  const SizedBox(height: 26),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_len, (i) {
                      final filled = i < _entry.length;

                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        margin: const EdgeInsets.symmetric(horizontal: 9),
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: filled ? kAccent : Colors.transparent,
                          border: Border.all(
                            color: filled
                                ? kAccent
                                : Constans.textSecondary.withValues(alpha: 0.6),
                            width: 1.5,
                          ),
                        ),
                      );
                    }),
                  ),

                  SizedBox(
                    height: 34,
                    child: Center(
                      child: Text(
                        _displayError,
                        textAlign: TextAlign.center,
                        style: glassText(14, color: kDanger),
                      ),
                    ),
                  ),

                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Column(
                      children: [
                        for (final row in rows)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final key in row)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                    child: _key(key),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 8),

                  if (widget.mode == PinMode.verify && widget.onForgot != null)
                    TextButton(
                      onPressed: _forgot,
                      child: Text(
                        'رمز رو فراموش کردم',
                        style: glassText(14, color: Constans.textSecondary),
                      ),
                    ),

                  const Spacer(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
