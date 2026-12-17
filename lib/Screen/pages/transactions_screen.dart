import 'dart:ui';

import 'package:finance/Constans/constans.dart';
import 'package:finance/Constans/icon_map.dart';

import 'package:finance/database/app_setting.dart';
import 'package:finance/database/database_provider.dart';
import 'package:finance/database/seed_categories.dart';
import 'package:finance/database/transaction_repository.dart';

import 'package:finance/utils/color_utils.dart';
import 'package:finance/utils/farsi_number_extensions.dart';
import 'package:finance/utils/form_widget.dart';
import 'package:finance/widget/app_glow_background.dart';
import 'package:finance/widget/currency_mark.dart';

import 'package:finance/widget/glass_box_widget.dart';
import 'package:flutter/material.dart';

import 'package:finance/widget/app_tour.dart';
import 'package:finance/widget/tab_notifier.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';

enum TxType { income, expense }

enum _TxAction { changeCategory, delete, save }

enum _Period { all, today, week, month }

enum _Sort { newest, oldest, highest, lowest }

/// اسم دسته‌هایی که پیامک‌ها موقع ثبت خودکار می‌گیرن.
/// اگه کاربر دسته رو به چیزی غیر از اینا عوض کنه، آیکون دسته نشون داده می‌شه.
const _smsDefaultCategoryNames = {'سایر', 'سایر درآمدها'};

String _periodLabel(_Period p) {
  switch (p) {
    case _Period.all:
      return 'همه';
    case _Period.today:
      return 'امروز';
    case _Period.week:
      return '۷ روز اخیر';
    case _Period.month:
      return '۳۰ روز اخیر';
  }
}

String _sortLabel(_Sort s) {
  switch (s) {
    case _Sort.newest:
      return 'جدیدترین';
    case _Sort.oldest:
      return 'قدیمی‌ترین';
    case _Sort.highest:
      return 'بیشترین مبلغ';
    case _Sort.lowest:
      return 'کمترین مبلغ';
  }
}

/// برای جستجو: ارقام فارسی/عربی → انگلیسی، ي/ك عربی → ی/ک فارسی،
/// نیم‌فاصله حذف، حروف کوچیک
String _norm(String input) {
  const fa = '۰۱۲۳۴۵۶۷۸۹';
  const ar = '٠١٢٣٤٥٦٧٨٩';
  final b = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final i = fa.indexOf(ch);
    if (i != -1) {
      b.write(i);
      continue;
    }
    final j = ar.indexOf(ch);
    if (j != -1) {
      b.write(j);
      continue;
    }
    if (ch == 'ي') {
      b.write('ی');
    } else if (ch == 'ك') {
      b.write('ک');
    } else if (ch != '\u200c') {
      b.write(ch);
    }
  }
  return b.toString().toLowerCase().trim();
}

class _Tx {
  final int id;
  final String title;
  final String category;
  final int amount; // ریال (همون چیزی که تو دیتابیسه)
  final DateTime date;
  final String time;
  final IconData icon;
  final Color color;
  final TxType type;
  final bool isToday;
  final bool isSms;
  final String bankName;
  final int categoryId;
  final String? detailBank;
  final String? accountLast4;
  final int? balanceAfterRial;
  final String note; // توضیحات خام از دیتابیس

  const _Tx({
    required this.id,
    required this.title,
    required this.category,
    required this.amount,
    required this.date,
    required this.time,
    required this.icon,
    required this.color,
    required this.type,
    required this.isToday,
    required this.isSms,
    required this.bankName,
    required this.categoryId,
    this.detailBank,
    this.accountLast4,
    this.balanceAfterRial,
    required this.note,
  });
}

class Transactionsscreen extends StatefulWidget {
  const Transactionsscreen({super.key});

  @override
  State<Transactionsscreen> createState() => _TransactionsscreenState();
}

class _TransactionsscreenState extends State<Transactionsscreen> {
  static const Color _blue = Color(0xFF4C7DFF);
  static const Color _income = Color(0xFF2ED8A3);
  static const Color _expense = Color(0xFFFF5470);

  final _s = AppSettings.instance;
  final _filterKey = GlobalKey();
  final _searchKey = GlobalKey();
  final _tabsKey = GlobalKey();
  final _firstRowKey = GlobalKey();

  // وقتی تنظیمات (واحد پول، مخفی‌کردن مبالغ) عوض بشه، صفحه دوباره ساخته میشه
  void _onSettings() {
    if (mounted) setState(() {});
  }

  void _onTabChanged() {
    if (activeTab.value == 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartTour());
    }
  }

  Future<void> _maybeStartTour() async {
    if (!mounted || activeTab.value != 1 || _s.tourSeen('transactions')) return;
    // صبر کن لود تموم بشه و ویجت‌ها ساخته بشن
    for (var i = 0; i < 20 && _loading; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
    }
    if (!mounted || activeTab.value != 1) return;

    AppTour.showOnce(
      context,
      page: 'transactions',
      seen: _s.tourSeen('transactions'),
      isMounted: () => mounted,
      markSeen: () => _s.setTourSeen('transactions'),
      steps: [
        TourStep(
          _filterKey,
          'فیلتر و مرتب‌سازی',
          'تراکنش‌ها رو بر اساس بازه‌ی زمانی، دسته‌بندی و مبلغ فیلتر یا مرتب کن. عدد روی دکمه تعداد فیلترهای فعاله.',
        ),
        TourStep(
          _searchKey,
          'جستجو',
          'توی عنوان، دسته یا مبلغ تراکنش‌ها جستجو کن.',
        ),
        TourStep(
          _tabsKey,
          'همه، درآمد، هزینه',
          'با این تب‌ها فقط درآمدها یا فقط هزینه‌ها رو ببین.',
        ),
        if (_items.isNotEmpty)
          TourStep(
            _firstRowKey,
            'ردیف تراکنش',
            'برای دیدن جزئیات، تغییر دسته‌بندی یا نوشتن توضیحات روش بزن. برای حذف، نگه‌دار.',
            align: ContentAlign.top,
          ),
      ],
    );
  }

  // 0 = همه ، 1 = درآمد ، 2 = هزینه
  int _selectedTab = 0;

  // ─── جستجو و فیلتر ───
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  _Period _period = _Period.all;
  _Sort _sort = _Sort.newest;
  final Set<String> _cats = {};

  List<_Tx> _items = [];
  bool _loading = true;

  String get _query => _searchCtrl.text;

  int get _activeFilterCount =>
      (_period != _Period.all ? 1 : 0) +
      (_sort != _Sort.newest ? 1 : 0) +
      (_cats.isNotEmpty ? 1 : 0);

  bool get _hasQueryOrFilter =>
      _query.trim().isNotEmpty || _activeFilterCount > 0;

  @override
  void initState() {
    super.initState();
    _loadTransactions();
    // هر وقت تراکنشی جای دیگه‌ای از اپ اضافه/حذف بشه، این صفحه
    // خودکار دوباره از دیتابیس می‌خونه.
    transactionsTicker.addListener(_loadTransactions);
    _s.changes.addListener(_onSettings);
    activeTab.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    transactionsTicker.removeListener(_loadTransactions);
    _s.changes.removeListener(_onSettings);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    activeTab.removeListener(_onTabChanged);
    super.dispose();
  }

  Future<void> _loadTransactions() async {
    final rows = await getAllTransactions();
    final now = DateTime.now();

    final list = rows.map((r) {
      final t = r.transaction;
      final c = r.category;
      final isToday =
          t.date.year == now.year &&
          t.date.month == now.month &&
          t.date.day == now.day;

      final note = t.note;
      final isSms = note.startsWith('پیامک');
      final isIncome = t.type == 'income';

      // عنوان
      final String title;
      if (isSms) {
        title = isIncome ? 'واریز' : 'برداشت';
      } else if (note.isNotEmpty) {
        title = note;
      } else {
        title = c.name;
      }

      // آیکون و رنگ
      // تراکنش پیامکی که دسته‌ش هنوز پیش‌فرضه، فلش واریز/برداشت داره.
      // بعد از اینکه کاربر دسته رو عوض کرد، آیکون دسته‌ی جدید میاد.
      final bool defaultSmsCat =
          isSms && _smsDefaultCategoryNames.contains(c.name);

      final IconData icon;
      final Color iconColor;
      if (defaultSmsCat) {
        icon = isIncome ? Icons.south_west_rounded : Icons.north_east_rounded;
        iconColor = isIncome ? _income : _expense;
      } else {
        icon = iconFromName(c.icon);
        iconColor = hexToColor(c.color);
      }

      return _Tx(
        id: t.id,
        title: title,
        category: c.name,
        amount: t.amount.toInt(),
        date: t.date,
        note: note,
        time:
            '${t.date.hour.toString().padLeft(2, '0')}:${t.date.minute.toString().padLeft(2, '0')}',
        icon: icon,
        color: iconColor,
        type: isIncome ? TxType.income : TxType.expense,
        isToday: isToday,
        isSms: isSms,
        bankName: isSms ? note.replaceFirst('پیامک', '').trim() : '',
        categoryId: c.id,
        detailBank: t.bankName,
        accountLast4: t.accountLast4,
        balanceAfterRial: t.balanceAfterRial,
      );
    }).toList();

    if (mounted) {
      setState(() {
        _items = list;
        _loading = false;
        // دسته‌هایی که دیگه وجود ندارن از فیلتر حذف بشن
        final names = list.map((t) => t.category).toSet();
        _cats.removeWhere((c) => !names.contains(c));
      });
    }
  }

  // ═════════════════════════════════════════════
  // منطق جستجو / فیلتر / مرتب‌سازی
  // ═════════════════════════════════════════════
  bool _tabOk(_Tx t) {
    if (_selectedTab == 1) return t.type == TxType.income;
    if (_selectedTab == 2) return t.type == TxType.expense;
    return true;
  }

  /// هر کلمه‌ی جستجو باید توی عنوان/دسته باشه؛ کلمه‌ی عددی می‌تونه
  /// با مبلغ (همون عددی که کاربر روی صفحه می‌بینه) هم جور بشه.
  bool _matchesQuery(_Tx t) {
    final q = _norm(_query);
    if (q.isEmpty) return true;

    final haystack = _norm('${t.title} ${t.category}');
    final amountDigits = _norm(
      showAmount(t.amount),
    ).replaceAll(RegExp(r'\D'), '');

    for (final token in q.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final inText = haystack.contains(token);
      final isNumber = RegExp(r'^\d+$').hasMatch(token);
      final inAmount =
          isNumber && amountDigits.isNotEmpty && amountDigits.contains(token);
      if (!inText && !inAmount) return false;
    }
    return true;
  }

  bool _passesFilters(_Tx t, _Period period, Set<String> cats) {
    if (cats.isNotEmpty && !cats.contains(t.category)) return false;
    if (period != _Period.all) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final start = switch (period) {
        _Period.today => today,
        _Period.week => today.subtract(const Duration(days: 6)),
        _Period.month => today.subtract(const Duration(days: 29)),
        _Period.all => today,
      };
      if (t.date.isBefore(start)) return false;
    }
    return true;
  }

  List<_Tx> _filtered(bool today) {
    final list = _items.where((t) {
      if (t.isToday != today) return false;
      return _tabOk(t) && _matchesQuery(t) && _passesFilters(t, _period, _cats);
    }).toList();

    switch (_sort) {
      case _Sort.newest:
        list.sort((a, b) => b.date.compareTo(a.date));
        break;
      case _Sort.oldest:
        list.sort((a, b) => a.date.compareTo(b.date));
        break;
      case _Sort.highest:
        list.sort((a, b) => b.amount.compareTo(a.amount));
        break;
      case _Sort.lowest:
        list.sort((a, b) => a.amount.compareTo(b.amount));
        break;
    }
    return list;
  }

  /// اولین ردیفی که روی صفحه نشون داده می‌شه (برای تور)
  bool _isFirstVisible(_Tx t) {
    final today = _filtered(true);
    final first = today.isNotEmpty ? today.first : _filtered(false).firstOrNull;
    return first != null && first.id == t.id;
  }

  void _clearSearchAndFilters() {
    _searchCtrl.clear();
    FocusScope.of(context).unfocus();
    setState(() {
      _period = _Period.all;
      _sort = _Sort.newest;
      _cats.clear();
    });
  }

  // ═════════════════════════════════════════════
  // شیت فیلتر
  // ═════════════════════════════════════════════
  Future<void> _openFilterSheet() async {
    FocusScope.of(context).unfocus();

    var period = _period;
    var sort = _sort;
    final cats = {..._cats};

    // دسته‌ها از خود تراکنش‌ها در میان (با آیکون و رنگ)
    final meta = <String, _Tx>{};
    for (final t in _items) {
      meta.putIfAbsent(t.category, () => t);
    }
    final names = meta.keys.toList()..sort();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final count = _items
              .where(
                (t) =>
                    _tabOk(t) &&
                    _matchesQuery(t) &&
                    _passesFilters(t, period, cats),
              )
              .length;
          final dirty =
              period != _Period.all || sort != _Sort.newest || cats.isNotEmpty;

          return Directionality(
            textDirection: TextDirection.rtl,
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.82,
                  ),
                  decoration: BoxDecoration(
                    color: Constans.surface.withValues(alpha: 0.82),
                    border: Border(
                      top: BorderSide(
                        color: Constans.border.withValues(alpha: 0.5),
                        width: 1.2,
                      ),
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 10),
                        Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 12, 0),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'فیلتر و مرتب‌سازی',
                                  style: TextStyle(
                                    fontFamily: 'Lalezar',
                                    fontSize: 22,
                                    color: Constans.textPrimary,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: dirty
                                    ? () => setSheet(() {
                                        period = _Period.all;
                                        sort = _Sort.newest;
                                        cats.clear();
                                      })
                                    : null,
                                child: Text(
                                  'پاک کردن',
                                  style: TextStyle(
                                    fontFamily: 'Lalezar',
                                    fontSize: 16,
                                    color: dirty
                                        ? _expense
                                        : Constans.textSecondary.withValues(
                                            alpha: 0.5,
                                          ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                            child: SizedBox(
                              width: double.infinity,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _sheetTitle('بازه‌ی زمانی'),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final p in _Period.values)
                                        _FilterChip(
                                          label: _periodLabel(p),
                                          selected: period == p,
                                          onTap: () =>
                                              setSheet(() => period = p),
                                        ),
                                    ],
                                  ),
                                  _sheetTitle('مرتب‌سازی'),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final s in _Sort.values)
                                        _FilterChip(
                                          label: _sortLabel(s),
                                          selected: sort == s,
                                          onTap: () => setSheet(() => sort = s),
                                        ),
                                    ],
                                  ),
                                  if (names.isNotEmpty) ...[
                                    _sheetTitle('دسته‌بندی'),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final n in names)
                                          _FilterChip(
                                            label: n,
                                            icon: meta[n]!.icon,
                                            iconColor: meta[n]!.color,
                                            selected: cats.contains(n),
                                            onTap: () => setSheet(() {
                                              if (!cats.remove(n)) cats.add(n);
                                            }),
                                          ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                          child: GestureDetector(
                            onTap: () {
                              setState(() {
                                _period = period;
                                _sort = sort;
                                _cats
                                  ..clear()
                                  ..addAll(cats);
                              });
                              Navigator.pop(ctx);
                            },
                            child: Container(
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFF4C7DFF),
                                    Color(0xFF7C5CFF),
                                  ],
                                ),
                              ),
                              child: Text(
                                count == 0
                                    ? 'نتیجه‌ای پیدا نشد'
                                    : 'نمایش $count تراکنش'.farsiNumber,
                                style: const TextStyle(
                                  fontFamily: 'Lalezar',
                                  fontSize: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sheetTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 18, 2, 10),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: 'Lalezar',
          fontSize: 17,
          color: Color(0xFF7FB2FF),
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════
  // حذف
  // ═════════════════════════════════════════════
  Future<void> _confirmDelete(_Tx t) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 32),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
              decoration: BoxDecoration(
                color: Constans.surface.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Constans.border.withValues(alpha: 0.5),
                  width: 1.2,
                ),
              ),
              child: Directionality(
                textDirection: TextDirection.rtl,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: _expense.withValues(alpha: 0.18),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.delete_outline_rounded,
                        color: _expense,
                        size: 26,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'حذف تراکنش',
                      style: TextStyle(
                        fontFamily: 'Lalezar',
                        fontSize: 20,
                        color: Constans.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'مطمئنی می‌خوای این تراکنش حذف بشه؟',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Vazirmatn',
                        fontSize: 14,
                        color: Constans.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: () => Navigator.pop(ctx, false),
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: Constans.border.withValues(alpha: 0.6),
                                ),
                              ),
                              child: Text(
                                'انصراف',
                                style: TextStyle(
                                  fontFamily: 'Vazirmatn',
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                  color: Constans.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => Navigator.pop(ctx, true),
                            child: Container(
                              height: 46,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _expense,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: const Text(
                                'حذف',
                                style: TextStyle(
                                  fontFamily: 'Vazirmatn',
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (ok == true) {
      await deleteTransaction(t.id);
      if (mounted) {
        setState(() {
          _items.removeWhere((x) => x.id == t.id);
        });
      }
    }
  }

  // ═════════════════════════════════════════════
  // جزئیات تراکنش
  // ═════════════════════════════════════════════
  Future<void> _openDetailSheet(_Tx t) async {
    FocusScope.of(context).unfocus();

    final noteCtrl = TextEditingController(text: t.isSms ? '' : t.note);

    final action = await showModalBottomSheet<_TxAction>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (ctx) => _buildDetailSheet(ctx, t, noteCtrl),
    );

    final newNote = noteCtrl.text.trim();

    // dispose رو بعد از تموم شدن انیمیشن بسته شدن شیت انجام بده
    WidgetsBinding.instance.addPostFrameCallback((_) => noteCtrl.dispose());

    if (!mounted || action == null) return;
    switch (action) {
      case _TxAction.save:
        if (newNote != t.note.trim()) {
          await updateTransactionNote(t.id, newNote);
        }
      case _TxAction.changeCategory:
        await _changeCategory(t);
      case _TxAction.delete:
        await _confirmDelete(t);
    }
  }

  Future<void> _changeCategory(_Tx t) async {
    final isIncome = t.type == TxType.income;
    final cats = await getCategoriesByType(isIncome ? 'income' : 'expense');
    if (!mounted || cats.isEmpty) return;

    final current = cats.indexWhere((c) => c.id == t.categoryId);
    final i = await showGlassOptionSheet(
      context,
      title: isIncome ? 'انتخاب منبع درآمد' : 'انتخاب دسته',
      options: [
        for (final c in cats) GlassOption(iconFromName(c.icon), c.name),
      ],
      selected: current < 0 ? null : current,
    );
    if (i == null || !mounted || cats[i].id == t.categoryId) return;

    await updateTransactionCategory(t.id, cats[i].id);
    await _loadTransactions();
    if (!mounted) return;
    showGlassSnack(context, 'دسته‌بندی تغییر کرد');
  }

  Widget _buildDetailSheet(
    BuildContext ctx,
    _Tx t,
    TextEditingController noteCtrl,
  ) {
    final isIncome = t.type == TxType.income;
    final color = isIncome ? _income : _expense;
    final bank = t.detailBank?.trim() ?? '';
    final last4 = t.accountLast4?.trim() ?? '';
    final balance = t.balanceAfterRial;

    final rows = <Widget>[
      _detailRow('دسته‌بندی', t.category),
      _detailRow('تاریخ', formatJalali(t.date)),

      _detailRow('ساعت', t.time.farsiNumber, ltr: true),
      if (last4.isNotEmpty)
        _detailRow('کارت', '•••• $last4'.farsiNumber, ltr: true),
      if (bank.isNotEmpty) _detailRow('بانک', bank),
      if (balance != null)
        _detailRow(
          'مانده بعد از تراکنش',
          '${balance < 0 && !amountsHidden ? '−' : ''}'
              '${showAmount(balance.abs())} $currencyName',
        ),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.82,
            ),
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ), // 👈 جدید
            decoration: BoxDecoration(
              color: Constans.surface.withValues(alpha: 0.82),
              border: Border(
                top: BorderSide(
                  color: Constans.border.withValues(alpha: 0.5),
                  width: 1.2,
                ),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: t.color.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Icon(
                                t.icon,
                                color: Colors.white,
                                size: 30,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            isIncome ? 'واریز' : 'برداشت',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Lalezar',
                              fontSize: 16,
                              color: color,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '${isIncome ? '+' : '−'}${showAmount(t.amount)}',
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  fontFamily: 'Lalezar',
                                  fontSize: 36,
                                  color: color,
                                ),
                              ),
                              const SizedBox(width: 8),
                              CurrencyMark(
                                color: isIncome ? 'green' : 'red',
                                height: 30,
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            t.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Lalezar',
                              fontSize: 20,
                              color: Constans.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 20),
                          GlassBox(
                            child: Column(
                              children: [
                                for (int i = 0; i < rows.length; i++) ...[
                                  rows[i],
                                  if (i != rows.length - 1)
                                    Divider(
                                      height: 1,
                                      thickness: 1,
                                      indent: 16,
                                      endIndent: 16,
                                      color: _blue.withValues(alpha: 0.18),
                                    ),
                                ],
                              ],
                            ),
                          ),

                          const SizedBox(height: 14),
                          GlassBox(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 6,
                              ),
                              child: TextField(
                                controller: noteCtrl,
                                maxLines: 4,
                                minLines: 3,
                                cursorColor: _blue,
                                style: TextStyle(
                                  fontFamily: 'Lalezar',
                                  fontSize: 16,
                                  color: Constans.textPrimary,
                                ),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  icon: Icon(
                                    Icons.edit_note_rounded,
                                    color: Constans.textSecondary,
                                  ),
                                  hintText: 'توضیحات (اختیاری)',

                                  hintStyle: TextStyle(
                                    fontFamily: 'Lalezar',
                                    fontSize: 16,
                                    color: Constans.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: GestureDetector(
                            onTap: () =>
                                Navigator.pop(ctx, _TxAction.changeCategory),
                            child: Container(
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFF4C7DFF),
                                    Color(0xFF7C5CFF),
                                  ],
                                ),
                              ),
                              child: const Text(
                                'تغییر دسته‌بندی',
                                style: TextStyle(
                                  fontFamily: 'Lalezar',
                                  fontSize: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: GestureDetector(
                            onTap: () => Navigator.pop(ctx, _TxAction.save),
                            child: Container(
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: _income.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: _income.withValues(alpha: 0.6),
                                ),
                              ),
                              child: const Text(
                                'ذخیره',
                                style: TextStyle(
                                  fontFamily: 'Lalezar',
                                  fontSize: 18,
                                  color: _income,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value, {bool ltr = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Lalezar',
              fontSize: 15,
              color: Constans.textSecondary,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.left,
              textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
              style: TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 17,
                color: Constans.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todayList = _loading ? <_Tx>[] : _filtered(true);
    final prevList = _loading ? <_Tx>[] : _filtered(false);

    return Scaffold(
      backgroundColor: Constans.background,
      extendBodyBehindAppBar: true,
      extendBody: true,
      appBar: AppBar(
        toolbarHeight: 80,
        backgroundColor: Colors.transparent,
        elevation: 0.0,
        actions: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 15),
                child: Text(
                  'تراکنش ها',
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
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: Column(
                    children: <Widget>[
                      _buildSearchRow(),
                      const SizedBox(height: 25),
                      KeyedSubtree(key: _tabsKey, child: _buildTabBar()),
                      _buildActiveFilters(),
                      const SizedBox(height: 5),
                      if (_items.isEmpty)
                        _buildEmptyState()
                      else if (todayList.isEmpty && prevList.isEmpty)
                        _buildNoResults()
                      else ...[
                        _buildSection('امروز', todayList),
                        const SizedBox(height: 10),
                        _buildSection('قبلی', prevList),
                      ],
                      const SizedBox(height: 110),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  // ───────────── وضعیت خالی، وسط صفحه ─────────────
  Widget _buildEmptyState() {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.45,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.receipt_long_outlined,
              size: 64,
              color: Constans.textSecondary.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 16),
            Text(
              'هنوز هیچ تراکنشی ثبت نکردی',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 16,
                color: Constans.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────── وقتی جستجو/فیلتر چیزی پیدا نکرد ─────────────
  Widget _buildNoResults() {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.45,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 64,
              color: Constans.textSecondary.withValues(alpha: 0.35),
            ),
            const SizedBox(height: 16),
            Text(
              'تراکنشی با این مشخصات پیدا نشد',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 16,
                color: Constans.textSecondary,
              ),
            ),
            if (_hasQueryOrFilter) ...[
              const SizedBox(height: 14),
              TextButton(
                onPressed: _clearSearchAndFilters,
                child: const Text(
                  'پاک کردن جستجو و فیلترها',
                  style: TextStyle(
                    fontFamily: 'Lalezar',
                    fontSize: 16,
                    color: _blue,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ───────────── سرچ + فیلتر ─────────────
  Widget _buildSearchRow() {
    final active = _activeFilterCount;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          // دکمه‌ی فیلتر، با نقطه‌ی نشانگر وقتی فیلتری فعاله
          Stack(
            clipBehavior: Clip.none,
            children: [
              KeyedSubtree(
                key: _filterKey,
                child: GlassBox(
                  height: 52,
                  width: 52,
                  child: IconButton(
                    onPressed: _openFilterSheet,
                    tooltip: 'فیلتر',
                    icon: Icon(
                      Icons.tune,
                      color: active > 0
                          ? _blue
                          : Constans.textPrimary.withValues(alpha: 0.9),
                    ),
                  ),
                ),
              ),
              if (active > 0)
                Positioned(
                  top: -4,
                  right: -4,
                  child: IgnorePointer(
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        color: _blue,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '$active'.farsiNumber,
                        style: const TextStyle(
                          fontFamily: 'Lalezar',
                          fontSize: 12,
                          color: Colors.white,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: KeyedSubtree(
              key: _searchKey,
              child: GlassBox(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: <Widget>[
                    // دکمه‌ی پاک کردن متن
                    if (_query.isNotEmpty)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() {});
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: Constans.textSecondary,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Directionality(
                        textDirection: TextDirection.rtl,
                        child: TextField(
                          controller: _searchCtrl,
                          focusNode: _searchFocus,
                          textAlign: TextAlign.start,
                          cursorColor: _blue,
                          textInputAction: TextInputAction.search,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => _searchFocus.unfocus(),
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.only(right: 5.0),
                            hintText: 'جستجو در عنوان، دسته یا مبلغ...',
                            border: InputBorder.none,
                            hintStyle: TextStyle(
                              fontFamily: 'Lalezar',
                              fontSize: 15,
                              color: Constans.textSecondary.withValues(
                                alpha: 0.8,
                              ),
                            ),
                          ),
                          style: TextStyle(
                            fontFamily: 'Lalezar',
                            fontWeight: FontWeight.w500,
                            fontSize: 18.0,
                            color: Constans.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Icon(
                      Icons.search,
                      color: Constans.textPrimary.withValues(alpha: 0.8),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ───────────── چیپ‌های فیلتر فعال (با ✕ برای برداشتن تکی) ─────────────
  Widget _buildActiveFilters() {
    final chips = <Widget>[];
    if (_period != _Period.all) {
      chips.add(
        _activeChip(
          _periodLabel(_period),
          () => setState(() => _period = _Period.all),
        ),
      );
    }
    if (_sort != _Sort.newest) {
      chips.add(
        _activeChip(
          _sortLabel(_sort),
          () => setState(() => _sort = _Sort.newest),
        ),
      );
    }
    for (final c in _cats) {
      chips.add(_activeChip(c, () => setState(() => _cats.remove(c))));
    }
    if (chips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: SizedBox(
          width: double.infinity,
          child: Wrap(spacing: 8, runSpacing: 8, children: chips),
        ),
      ),
    );
  }

  Widget _activeChip(String label, VoidCallback onRemove) {
    return GestureDetector(
      onTap: onRemove,
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
        decoration: BoxDecoration(
          color: _blue.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _blue.withValues(alpha: 0.45)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.close_rounded, size: 16, color: Constans.textSecondary),
            const SizedBox(width: 6),
            Text(
              label.farsiNumber,
              style: TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 14,
                color: Constans.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────── تب‌بار شیشه‌ای ─────────────
  Widget _buildTabBar() {
    const labels = ['همه', 'درآمد', 'هزینه'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassBox(
        height: 52,
        padding: const EdgeInsets.all(4),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Row(
            children: List.generate(labels.length, (i) {
              final selected = _selectedTab == i;
              return Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _selectedTab = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOut,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      gradient: selected
                          ? const LinearGradient(
                              colors: [Color(0xFF4C7DFF), Color(0xFF7C5CFF)],
                            )
                          : null,
                    ),
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontFamily: 'Lalezar',
                        fontSize: 17,
                        color: selected ? Colors.white : Constans.textSecondary,
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  // ───────────── هر بخش (امروز / قبلی) ─────────────
  Widget _buildSection(String title, List<_Tx> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              title,
              style: const TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 25,
                color: Color(0xFF7FB2FF),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: GlassBox(
            child: Column(
              children: [
                for (int i = 0; i < items.length; i++) ...[
                  _buildTxRow(items[i]),
                  if (i != items.length - 1)
                    Divider(
                      height: 1,
                      thickness: 1,
                      indent: 16,
                      endIndent: 16,
                      color: _blue.withValues(alpha: 0.18),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ───────────── یک ردیف تراکنش (تپ = جزئیات، نگه‌داشتن = حذف) ─────────────
  Widget _buildTxRow(_Tx t) {
    final isIncome = t.type == TxType.income;
    final amountColor = isIncome ? _income : _expense;

    // چیپ دسته: برای دستی‌ها همیشه، برای پیامکی‌ها فقط بعد از تغییر دسته
    final showCategoryChip =
        !t.isSms || !_smsDefaultCategoryNames.contains(t.category);

    return GestureDetector(
      key: _isFirstVisible(t) ? _firstRowKey : null,
      behavior: HitTestBehavior.opaque,
      onTap: () => _openDetailSheet(t),
      onLongPress: () => _confirmDelete(t),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Row(
            children: [
              // آیکون
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: t.color.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(t.icon, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 12),

              // عنوان + زیرعنوان
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Lalezar',
                        fontSize: 19,
                        color: Constans.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        // چیپ دسته
                        if (showCategoryChip)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                              ),
                            ),
                            child: Text(
                              t.category,
                              style: TextStyle(
                                fontFamily: 'Lalezar',
                                fontSize: 12,
                                color: Constans.textSecondary,
                              ),
                            ),
                          ),
                        // برچسب منبع پیامکی
                        if (t.isSms && t.bankName.isNotEmpty) ...[
                          if (showCategoryChip) const SizedBox(width: 8),
                          Icon(
                            Icons.sms_outlined,
                            size: 14,
                            color: Constans.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              t.bankName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Lalezar',
                                fontSize: 13,
                                color: Constans.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),

              // مبلغ و ساعت
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${isIncome ? '+' : '−'}${showAmount(t.amount)}',
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontFamily: 'Lalezar',
                          fontSize: 17,
                          color: amountColor,
                        ),
                      ),
                      const SizedBox(width: 5),
                      CurrencyMark(
                        color: isIncome ? 'green' : 'red',
                        width: 25,
                        height: 26,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    t.time.farsiNumber,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: 'Lalezar',
                      fontSize: 13,
                      color: Constans.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════
// چیپ انتخاب توی شیت فیلتر
// ═════════════════════════════════════════════
class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final Color? iconColor;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: selected
              ? const LinearGradient(
                  colors: [Color(0xFF4C7DFF), Color(0xFF7C5CFF)],
                )
              : null,
          color: selected ? null : Colors.white.withValues(alpha: 0.06),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 16,
                color: selected
                    ? Colors.white
                    : (iconColor ?? Constans.textSecondary),
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontFamily: 'Lalezar',
                fontSize: 15,
                color: selected ? Colors.white : Constans.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// نگه‌دارنده‌ی کنترلر توضیحات + ذخیره موقع بسته شدن شیت (با هر روشی)
class _DetailSheetBody extends StatefulWidget {
  final Widget Function(BuildContext, TextEditingController) buildSheet;
  final String initialNote;
  final Future<void> Function(String)? onSaveNote;

  const _DetailSheetBody({
    required this.buildSheet,
    required this.initialNote,
    required this.onSaveNote,
  });

  @override
  State<_DetailSheetBody> createState() => _DetailSheetBodyState();
}

class _DetailSheetBodyState extends State<_DetailSheetBody> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialNote,
  );

  @override
  void dispose() {
    final text = _ctrl.text.trim();
    final save = widget.onSaveNote;
    final changed = save != null && text != widget.initialNote.trim();

    _ctrl.dispose();

    if (changed) {
      // setState وسط dispose مجاز نیست، پس بعد از فریم اجرا می‌شه
      WidgetsBinding.instance.addPostFrameCallback((_) => save(text));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.buildSheet(context, _ctrl);
}
