import 'package:finance/Constans/constans.dart';
import 'package:finance/subscription/noxa_plus.dart';
import 'package:finance/subscription/noxa_plus_billing_service.dart';
import 'package:finance/widget/glass_box_widget.dart';
import 'package:flutter/material.dart';
import 'package:iran_iap/iran_iap.dart';

class NoxaPlusScreen extends StatefulWidget {
  const NoxaPlusScreen({super.key, this.requestedFeature});

  final String? requestedFeature;

  @override
  State<NoxaPlusScreen> createState() => _NoxaPlusScreenState();
}

class _NoxaPlusScreenState extends State<NoxaPlusScreen> {
  static const _blue = Color(0xFF4C7DFF);
  static const _purple = Color(0xFF7C5CFF);
  static const _mint = Color(0xFF2ED8A3);

  bool _loading = true;
  bool _busy = false;
  String? _error;
  Map<String, IapProduct> _products = const {};

  NoxaPlusAccess get _access => NoxaPlusAccess.instance;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final billing = NoxaPlusBillingService.instance;
      await billing.refreshEntitlement();
      final products = await billing.loadProducts();
      if (!mounted) return;
      setState(() {
        _products = {for (final product in products) product.id: product};
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = _friendlyError(error);
        _loading = false;
      });
    }
  }

  String _friendlyError(Object error) {
    final message = error.toString();
    if (message.contains('NOXA_PLUS_API_BASE_URL')) {
      return 'سرور اشتراک هنوز تنظیم نشده. تا زمان راه‌اندازی سرور، خرید و بازیابی در دسترس نیست.';
    }
    if (message.contains('IRAN_IAP_STORE')) {
      return 'نسخه‌ی بازار یا مایکت هنوز برای پرداخت پیکربندی نشده است.';
    }
    if (message.contains('MYKET_PUBLIC_KEY')) {
      return 'کلید عمومی مایکت در تنظیمات نسخه‌ی برنامه وارد نشده است.';
    }
    if (message.contains('Myket subscription S2S')) {
      return 'اعتبارسنجی امن اشتراک مایکت هنوز روی سرور تنظیم نشده؛ تا آن زمان خرید مایکت غیرفعال است.';
    }
    if (message.contains('Cafe Bazaar subscription verification')) {
      return 'اطلاعات اعتبارسنجی بازار روی سرور تنظیم نشده؛ خرید تا زمان تکمیل تنظیمات غیرفعال است.';
    }
    return 'ارتباط با فروشگاه یا سرور برقرار نشد. اینترنت و تنظیمات پرداخت را بررسی کن و دوباره تلاش کن.';
  }

  Future<void> _buy(String productId) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final active = await NoxaPlusBillingService.instance.purchase(productId);
      if (!mounted) return;
      if (active) {
        _showMessage('اشتراک Noxa Plus با موفقیت تأیید و فعال شد.');
      } else {
        _showMessage('خرید تکمیل شد اما اشتراک هنوز از سرور تأیید نشده است. از بخش بازیابی دوباره تلاش کن.');
      }
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final active =
          await NoxaPlusBillingService.instance.restorePurchases();
      if (!mounted) return;
      _showMessage(
        active
            ? 'خرید قبلی پیدا شد و Noxa Plus فعال است.'
            : 'اشتراک فعالی در حساب فروشگاه پیدا نشد.',
      );
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message, textDirection: TextDirection.rtl)),
    );
  }

  String _expiryLabel(DateTime? date) {
    if (date == null) return 'نامشخص';
    final local = date.toLocal();
    return '${local.year}/${local.month.toString().padLeft(2, '0')}/${local.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final entitlement = _access.entitlement;
    final hasPlus = _access.hasPlus;

    return GlassPage(
      title: 'Noxa Plus',
      children: [
        const SizedBox(height: 8),
        _hero(hasPlus),
        const SizedBox(height: 16),
        if (widget.requestedFeature != null) ...[
          _requestedFeature(),
          const SizedBox(height: 16),
        ],
        _trialSection(),
        const SizedBox(height: 18),
        const SectionLabel('امکانات اشتراک'),
        GlassGroup(
          children: const [
            GlassTile(
              icon: Icons.insights_rounded,
              title: 'تحلیل سالانه',
              subtitle: 'بررسی روند ۱۲ ماه و مقایسه با سال قبل',
            ),
            GlassTile(
              icon: Icons.picture_as_pdf_rounded,
              title: 'گزارش PDF کامل',
              subtitle: 'گزارش‌های بیشتر از یک هفته، سه‌ماهه و کل سوابق',
            ),
            GlassTile(
              icon: Icons.sms_rounded,
              title: 'خواندن خودکار پیامک بانکی',
              subtitle: 'ثبت خودکار تراکنش‌ها بعد از پایان دوره‌ی آزمایشی',
            ),
            GlassTile(
              icon: Icons.calendar_view_month_rounded,
              title: 'تحلیل ماهانه',
              subtitle: 'مقایسه‌ی هزینه‌ها و روند خرج در طول ماه',
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SectionLabel('انتخاب اشتراک'),
        _planCard(
          title: 'ماهانه',
          subtitle: 'دسترسی کامل برای یک ماه',
          productId: NoxaPlusPricing.monthlyProductId,
          fallbackPrice: NoxaPlusPricing.monthlyPriceLabel,
          icon: Icons.calendar_month_rounded,
          highlighted: false,
        ),
        const SizedBox(height: 12),
        _planCard(
          title: 'سالانه',
          subtitle: 'حدود ۲۹٪ مقرون‌به‌صرفه‌تر از پرداخت ماهانه',
          productId: NoxaPlusPricing.yearlyProductId,
          fallbackPrice: NoxaPlusPricing.yearlyPriceLabel,
          icon: Icons.auto_awesome_rounded,
          highlighted: true,
        ),
        const SizedBox(height: 18),
        const SectionLabel('وضعیت خرید'),
        GlassGroup(
          children: [
            GlassTile(
              icon: hasPlus ? Icons.verified_rounded : Icons.lock_outline,
              title: hasPlus ? 'اشتراک فعال' : 'اشتراک فعال نیست',
              subtitle: hasPlus
                  ? 'اعتبار تا ${_expiryLabel(entitlement.expiresAt)}'
                  : 'پس از تأیید فروشگاه، اشتراک فعال می‌شود.',
            ),
            if (hasPlus)
              GlassTile(
                icon: Icons.autorenew_rounded,
                title: 'تمدید خودکار',
                subtitle: entitlement.autoRenewing
                    ? 'برای دوره‌ی بعد تمدید خودکار روشن است.'
                    : 'تمدید خودکار خاموش است؛ دسترسی تا پایان اعتبار باقی می‌ماند.',
              ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _restore,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('بازیابی خریدهای قبلی'),
            style: OutlinedButton.styleFrom(
              foregroundColor: Constans.textPrimary,
              side: BorderSide(color: _blue.withValues(alpha: 0.65)),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton.icon(
            onPressed: _busy || _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('بررسی دوباره‌ی وضعیت اشتراک'),
            style: TextButton.styleFrom(
              foregroundColor: Constans.textSecondary,
            ),
          ),
        ),
        if (_loading || _busy) ...[
          const SizedBox(height: 8),
          const Center(child: CircularProgressIndicator()),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          _notice(_error!, isError: true),
        ],
        const SizedBox(height: 8),
        _notice(
          'قیمت نهایی و تمدید اشتراک از اطلاعات ثبت‌شده در فروشگاه خوانده می‌شود. هیچ پرداختی صرفاً با برگشت از صفحه‌ی فروشگاه فعال نمی‌شود؛ سرور باید رسید را تأیید کند.',
        ),
        const SizedBox(height: 100),
      ],
    );
  }

  Widget _hero(bool hasPlus) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF8A65FF), Color(0xFF4C7DFF), Color(0xFF152C64)],
        ),
        boxShadow: [
          BoxShadow(
            color: _purple.withValues(alpha: 0.28),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
            ),
            child: const Icon(
              Icons.workspace_premium_rounded,
              color: Colors.white,
              size: 38,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            hasPlus ? 'Noxa Plus فعاله!' : 'مدیریت مالی، یک سطح بالاتر',
            textAlign: TextAlign.center,
            style: glassText(25, color: Colors.white),
          ),
          const SizedBox(height: 8),
          Text(
            hasPlus
                ? 'همه‌ی امکانات اشتراک در دسترس توست.'
                : 'تصویر واضح‌تری از پولت داشته باش؛ با تحلیل عمیق‌تر و گزارش‌های کامل.',
            textAlign: TextAlign.center,
            style: glassText(14, color: Colors.white.withValues(alpha: 0.9)),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.verified_user_rounded,
                    color: Colors.white, size: 16),
                const SizedBox(width: 7),
                Text(
                  'تأیید امن خرید از فروشگاه',
                  style: glassText(12, color: Colors.white),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _requestedFeature() {
    return GlassBox(
      color: _blue.withValues(alpha: 0.12),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          const Icon(Icons.lock_open_rounded, color: _blue),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'برای استفاده از «${widget.requestedFeature}» باید دوره‌ی رایگان آن تمام نشده باشد یا Noxa Plus فعال داشته باشی.',
              style: glassText(13, color: Constans.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _trialSection() {
    final smsDays =
        _access.trialDaysRemaining(NoxaPlusFeature.bankSmsImport);
    final monthlyDays =
        _access.trialDaysRemaining(NoxaPlusFeature.monthlyInsights);

    String status(int? days) {
      if (_access.hasPlus) return 'با اشتراک Noxa Plus فعال است.';
      if (days == null) return 'هنوز شروع نشده؛ با اولین استفاده ۳۰ روز رایگان فعال می‌شود.';
      if (days == 0) return 'دوره‌ی رایگان تمام شده است.';
      return '$days روز از دوره‌ی رایگان باقی مانده است.';
    }

    return GlassBox(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.card_giftcard_rounded, color: _mint, size: 22),
              const SizedBox(width: 8),
              Text('دوره‌های رایگان', style: glassText(17)),
            ],
          ),
          const SizedBox(height: 12),
          _trialLine(
            Icons.sms_outlined,
            'خواندن پیامک بانکی',
            status(smsDays),
          ),
          const SizedBox(height: 10),
          _trialLine(
            Icons.insights_outlined,
            'تحلیل ماهانه',
            status(monthlyDays),
          ),
          const SizedBox(height: 10),
          _trialLine(
            Icons.picture_as_pdf_outlined,
            'گزارش PDF یک‌هفته‌ای',
            'همیشه رایگان است؛ بازه‌های طولانی‌تر Plus می‌خواهند.',
          ),
        ],
      ),
    );
  }

  Widget _trialLine(IconData icon, String title, String subtitle) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: _blue),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: glassText(14, color: Constans.textPrimary)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: glassText(12, color: Constans.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _planCard({
    required String title,
    required String subtitle,
    required String productId,
    required String fallbackPrice,
    required IconData icon,
    required bool highlighted,
  }) {
    final product = _products[productId];
    final price = product?.price.isNotEmpty == true
        ? product!.price
        : fallbackPrice;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: highlighted
            ? _purple.withValues(alpha: 0.14)
            : Constans.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: highlighted
              ? _purple.withValues(alpha: 0.75)
              : _blue.withValues(alpha: 0.22),
          width: highlighted ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: (highlighted ? _purple : _blue)
                      .withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: highlighted ? _purple : _blue),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: glassText(17)),
                    Text(
                      subtitle,
                      style: glassText(12, color: Constans.textSecondary),
                    ),
                  ],
                ),
              ),
              if (highlighted)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: _purple.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'به‌صرفه‌تر',
                    style: glassText(10, color: _purple),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  price,
                  style: glassText(21, color: Constans.textPrimary),
                ),
              ),
              ElevatedButton(
                onPressed: _busy || product == null ? null : () => _buy(productId),
                style: ElevatedButton.styleFrom(
                  backgroundColor: highlighted ? _purple : _blue,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor:
                      Constans.textSecondary.withValues(alpha: 0.16),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                child: const Text('خرید اشتراک'),
              ),
            ],
          ),
          if (product == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'قیمت بالا پیشنهاد اولیه است؛ پس از ثبت محصول در فروشگاه، قیمت واقعی اینجا نمایش داده می‌شود.',
                style: glassText(10, color: Constans.textSecondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _notice(String message, {bool isError = false}) {
    final color = isError ? const Color(0xFFFF6B7A) : _blue;
    return GlassBox(
      color: color.withValues(alpha: 0.09),
      padding: const EdgeInsets.all(13),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.info_outline_rounded,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: glassText(
                12,
                color: Constans.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
