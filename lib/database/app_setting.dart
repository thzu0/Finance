import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class AppSettings {
  AppSettings._();

  static final AppSettings instance = AppSettings._();

  final ValueNotifier<int> changes = ValueNotifier(0);

  Map<String, dynamic> _data = {};
  File? _file;

  bool _loaded = false;
  Future<void>? _loadFuture;

  // آموزش صفحات
  bool tourSeen(String page) {
    return get<bool>('tour_seen_$page', false);
  }

  Future<void> setTourSeen(String page, [bool seen = true]) {
    return set('tour_seen_$page', seen);
  }

  /// بارگذاری تنظیمات
  Future<void> load() {
    if (_loaded) {
      return Future<void>.value();
    }

    return _loadFuture ??= _loadFromDisk();
  }

  Future<void> _loadFromDisk() async {
    try {
      final dir = await getApplicationDocumentsDirectory();

      _file = File('${dir.path}/settings.json');

      if (await _file!.exists()) {
        try {
          final decoded = jsonDecode(await _file!.readAsString());

          if (decoded is Map<String, dynamic>) {
            _data = decoded;
          } else {
            _data = {};
          }
        } catch (_) {
          _data = {};
        }
      } else {
        _data = {};
      }

      _loaded = true;
    } catch (_) {
      _loadFuture = null;
      rethrow;
    }
  }

  /// خواندن تنظیمات
  T get<T>(String key, T fallback) {
    final value = _data[key];

    return value is T ? value : fallback;
  }

  /// ذخیره تنظیمات
  Future<void> set(String key, Object value) async {
    await load();

    _data[key] = value;

    changes.value++;

    await _write();
  }

  /// ذخیره‌ی چند مقدار در یک نوشتن فایل؛ در صورت خطا داده‌ی حافظه‌ای
  /// به وضعیت قبلی برمی‌گردد تا تنظیمات نیمه‌کاره باقی نمانند.
  Future<void> setAll(Map<String, Object> values) async {
    if (values.isEmpty) return;

    await load();

    final previous = Map<String, dynamic>.from(_data);
    _data.addAll(values);
    changes.value++;

    try {
      await _write();
    } catch (_) {
      _data = previous;
      changes.value++;
      rethrow;
    }
  }

  /// حذف یک کلید مشخص
  Future<void> remove(String key) async {
    await load();

    if (!_data.containsKey(key)) return;

    _data.remove(key);

    changes.value++;

    await _write();
  }

  /// نمایش دوباره آموزش
  Future<void> resetAllTours() async {
    await load();

    for (final page in const [
      'home',
      'transactions',
      'budgets',
      'insights',
      'profile',
    ]) {
      _data['tour_seen_$page'] = false;
    }

    changes.value++;

    await _write();
  }

  /// پاک کردن تمام تنظیمات
  Future<void> clearAll() async {
    await load();

    _data = {};

    changes.value++;

    await _write();
  }

  Future<void> _write() async {
    final file = _file;

    if (file == null) {
      throw StateError('Settings file is not initialized.');
    }

    await file.writeAsString(jsonEncode(_data), flush: true);
  }
}
