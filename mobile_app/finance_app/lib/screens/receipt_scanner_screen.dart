import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../constants/app_colors.dart';
import '../constants/app_spacing.dart';
import '../constants/app_strings.dart';
import '../constants/app_text.dart';
import '../services/api_service.dart';
import '../services/receipt_service.dart';
import '../providers/savings_provider.dart';
import '../providers/subscription_provider.dart';
import '../providers/transaction_provider.dart';
import '../widgets/app_snackbar.dart';
import '../widgets/glass_container.dart';
import '../widgets/glass_icon_button.dart';
import '../widgets/finora_ai_icon.dart';

class ReceiptScannerScreen extends StatefulWidget {
  const ReceiptScannerScreen({super.key});

  @override
  State<ReceiptScannerScreen> createState() => _ReceiptScannerScreenState();
}

class _ReceiptScannerScreenState extends State<ReceiptScannerScreen> {
  final ImagePicker _picker = ImagePicker();
  File? _imageFile;
  bool _isProcessing = false;
  Map<String, dynamic>? _parsedResult;
  String? _errorMessage;

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _picker.pickImage(
        source: source,
        imageQuality: 70,
        maxWidth: 1200,
      );

      if (pickedFile != null && mounted) {
        setState(() {
          _imageFile = File(pickedFile.path);
          _parsedResult = null;
          _errorMessage = null;
        });
        await _processReceipt();
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Failed to open ${source == ImageSource.camera ? "camera" : "gallery"}: $e';
      });
    }
  }

  Future<void> _processReceipt() async {
    if (_imageFile == null) return;

    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final parsed = await ReceiptService.parseReceiptImage(_imageFile!);
      if (mounted) {
        setState(() {
          _parsedResult = parsed;
          _isProcessing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _isProcessing = false;
        });
      }
    }
  }

  Future<void> _saveReceipt() async {
    if (_parsedResult == null) return;

    setState(() => _isProcessing = true);

    try {
      final result = await ReceiptService.saveReceipt(
        merchant: _parsedResult!['merchant'],
        amount: (_parsedResult!['amount'] as num).toDouble(),
        date: _parsedResult!['date'],
      );

      if (mounted) {
        context.read<TransactionProvider>().refresh();
        context.read<SavingsProvider>().fetchAll();

        final roundup = result['roundup'];
        final message = roundup != null && roundup['success'] == true
            ? 'Saved! +₹${roundup['saved']} to savings'
            : 'Saved successfully!';

        AppSnackBar.success(context, message);

        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isProcessing = false);
        AppSnackBar.error(
            context, 'Save failed: ${e.toString().replaceAll('Exception: ', '')}');
      }
    }
  }

  void _reset() {
    setState(() {
      _imageFile = null;
      _parsedResult = null;
      _errorMessage = null;
    });
  }

  Future<void> _importStatement({required bool isPdf}) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: [isPdf ? 'pdf' : 'csv'],
      withData: true,
    );
    if (result == null || result.files.isEmpty || !mounted) return;

    final picked = result.files.single;
    final bytes = picked.bytes;
    if (bytes == null) {
      setState(() => _errorMessage = 'Could not read the selected file');
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ImportProgressDialog(filename: picked.name, isPdf: isPdf),
    );

    try {
      final response = isPdf
          ? await ApiService.importPdf(bytes, picked.name)
          : await ApiService.importCsv(bytes, picked.name);

      if (!mounted) return;
      Navigator.pop(context); // dismiss the loading dialog

      final imported = (response['imported'] ?? 0) as int;
      final duplicates = (response['duplicates_skipped'] ?? 0) as int;
      final failed = (response['failed'] ?? 0) as int;
      final needsReview = (response['needs_review'] ?? 0) as int;

      if (imported > 0) {
        // The import also re-ran subscription detection and savings
        // reconciliation on the server — refresh those views too.
        context.read<TransactionProvider>().refresh();
        context.read<SubscriptionProvider>().fetchAll();
        context.read<SavingsProvider>().fetchAll();
      }

      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => _ImportSummaryDialog(
          imported: imported,
          duplicates: duplicates,
          failed: failed,
          needsReview: needsReview,
        ),
      );

      if (imported > 0 && mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      Navigator.pop(context); // dismiss the loading dialog
      setState(() {
        _errorMessage = e is ApiException ? e.message : 'Import failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.backgroundGlow),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    Spacing.lg, Spacing.md, Spacing.lg, Spacing.sm),
                child: Row(
                  children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_ios_new_rounded,
                      iconSize: 16,
                      onTap: () => Navigator.pop(context),
                    ),
                    Spacing.hMd,
                    const Text('Scan Receipt', style: AppText.h1),
                  ],
                ),
              ),
              Expanded(
                child: _isProcessing
                    ? _buildProcessing()
                    : _parsedResult != null
                        ? _buildResult()
                        : _buildInitial(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInitial() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 20),
          Container(
            width: 120,
            height: 120,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: AppColors.primaryGradient,
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primary.withOpacity(0.3),
                  blurRadius: 24,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: const Icon(
              Icons.receipt_long,
              color: AppColors.textOnPrimary,
              size: 64,
            ),
          ),
          const SizedBox(height: 32),
          const Text(
            'Scan Your Receipt',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'AI will extract merchant, amount, and date automatically. Round-up savings applied instantly!',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 15,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 40),
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: GlassContainer(
              color: AppColors.error,
              borderRadius: Radii.mdAll,
              blurSigma: 12,
              tintOpacityStart: 0.14,
              tintOpacityEnd: 0.05,
              borderOpacity: 0.2,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: AppColors.error),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(color: AppColors.error),
                    ),
                  ),
                ],
              ),
              ),
            ),
          _ActionButton(
            icon: Icons.camera_alt,
            label: 'Take Photo',
            subtitle: 'Use camera to scan receipt',
            color: AppColors.primary,
            onTap: () => _pickImage(ImageSource.camera),
          ),
          const SizedBox(height: 12),
          _ActionButton(
            icon: Icons.photo_library,
            label: 'Choose from Gallery',
            subtitle: 'Upload existing photo',
            color: AppColors.info,
            onTap: () => _pickImage(ImageSource.gallery),
          ),
          const SizedBox(height: 28),
          Text(
            'OR IMPORT A FULL STATEMENT',
            style: AppText.label.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 12),
          _ActionButton(
            customIcon: const _FileTypeBadge(
              label: 'CSV',
              color: AppColors.gold,
              size: 34,
            ),
            label: 'Import CSV',
            subtitle: 'Upload a bank statement (.csv)',
            color: AppColors.gold,
            onTap: () => _importStatement(isPdf: false),
          ),
          const SizedBox(height: 12),
          _ActionButton(
            customIcon: const _FileTypeBadge(
              label: 'PDF',
              color: AppColors.gold,
              size: 34,
            ),
            label: 'Import PDF',
            subtitle: 'Upload a bank statement (.pdf)',
            color: AppColors.gold,
            onTap: () => _importStatement(isPdf: true),
          ),
          const SizedBox(height: 32),
          const GlassContainer(
            color: AppColors.warning,
            borderRadius: Radii.mdAll,
            blurSigma: 14,
            tintOpacityStart: 0.10,
            tintOpacityEnd: 0.03,
            borderOpacity: 0.14,
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    FinoraAiIcon(color: AppColors.warning, size: 20),
                    SizedBox(width: 8),
                    Text(
                      'Powered by Groq AI Vision',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 12),
                Text('• AI reads image directly (no OCR needed)',
                    style: TextStyle(color: AppColors.textSecondary)),
                Text('• Extracts merchant, amount, date',
                    style: TextStyle(color: AppColors.textSecondary)),
                Text('• Auto-triggers round-up savings',
                    style: TextStyle(color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProcessing() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (_imageFile != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.file(
                _imageFile!,
                width: 200,
                height: 200,
                fit: BoxFit.cover,
              ),
            ),
          const SizedBox(height: 32),
          const _AiLoadingSpinner(),
          const SizedBox(height: 24),
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FinoraAiIcon(color: AppColors.primary, size: 18),
              SizedBox(width: 8),
              Text(
                'AI reading receipt...',
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            '${AppStrings.appName} AI',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildResult() {
    final merchant = _parsedResult!['merchant'] as String;
    final amount = (_parsedResult!['amount'] as num).toDouble();
    final dateStr = _parsedResult!['date'] as String;
    final confidence = _parsedResult!['confidence'] as String? ?? 'medium';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_imageFile != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.file(
                _imageFile!,
                height: 200,
                fit: BoxFit.cover,
              ),
            ),
          const SizedBox(height: 24),
          GlassContainer(
            color: AppColors.primary,
            borderRadius: Radii.xlAll,
            blurSigma: 16,
            tintOpacityStart: 0.14,
            tintOpacityEnd: 0.05,
            borderOpacity: 0.3,
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'AI Extracted',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    _ConfidenceBadge(confidence: confidence),
                  ],
                ),
                const SizedBox(height: 20),
                _ResultField(
                  icon: Icons.store,
                  label: 'Merchant',
                  value: merchant,
                ),
                const SizedBox(height: 16),
                _ResultField(
                  icon: Icons.currency_rupee,
                  label: 'Amount',
                  value: '₹${amount.toStringAsFixed(2)}',
                  isLarge: true,
                ),
                const SizedBox(height: 16),
                _ResultField(
                  icon: Icons.calendar_today,
                  label: 'Date',
                  value: dateStr,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const GlassContainer(
            color: AppColors.primary,
            borderRadius: Radii.lgAll,
            blurSigma: 14,
            tintOpacityStart: 0.16,
            tintOpacityEnd: 0.05,
            borderOpacity: 0.2,
            padding: EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.savings, color: Colors.white, size: 32),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Round-up will be applied',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        'Automatic savings from this purchase',
                        style: TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _reset,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.border),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Try Again'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  onPressed: _saveReceipt,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textOnPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.check, size: 20),
                  label: const Text(
                    'Save Receipt',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ImportProgressDialog extends StatefulWidget {
  final String filename;
  final bool isPdf;

  const _ImportProgressDialog({required this.filename, required this.isPdf});

  @override
  State<_ImportProgressDialog> createState() => _ImportProgressDialogState();
}

class _ImportProgressDialogState extends State<_ImportProgressDialog> {
  static const _steps = [
    'Uploading your statement...',
    'AI is reading the transactions...',
    'Matching merchants & categorizing...',
    'Almost done...',
  ];

  int _step = 0;
  double _progress = 0.0;
  Timer? _stepTimer;
  Timer? _progressTimer;

  @override
  void initState() {
    super.initState();
    _stepTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      setState(() {
        if (_step < _steps.length - 1) _step++;
      });
    });
    // There's no real byte/processing progress signal from the backend for
    // this endpoint, so this eases toward (but never reaches) 92% — it
    // jumps to 100% only once the request actually finishes, when the
    // dialog is popped by the caller.
    //
    // Ticking every 16ms (~60fps) instead of every 200ms is what makes the
    // bar glide instead of visibly stepping — LinearProgressIndicator
    // redraws instantly at whatever value it's given, so 5 updates/sec
    // reads as jumps, not motion. The 0.00494 decay constant is 0.06
    // rescaled to a 16ms tick (0.06 per 200ms == 1-0.94^(16/200) per 16ms)
    // so the overall pacing toward 92% is unchanged — only the smoothness
    // of getting there is different.
    _progressTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted) return;
      setState(() {
        _progress += (0.92 - _progress) * 0.00494;
      });
    });
  }

  @override
  void dispose() {
    _stepTimer?.cancel();
    _progressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_progress * 100).round();
    return Dialog(
      backgroundColor: Colors.transparent,
      child: GlassContainer(
        color: AppColors.primary,
        borderRadius: Radii.lgAll,
        blurSigma: 20,
        tintOpacityStart: 0.16,
        tintOpacityEnd: 0.06,
        borderOpacity: 0.25,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _FileTypeBadge(label: widget.isPdf ? 'PDF' : 'CSV'),
            const SizedBox(height: 16),
            Text(
              widget.filename,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.bold,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _steps[_step],
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '$percent%',
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: _progress,
                color: AppColors.primary,
                backgroundColor: AppColors.border,
                minHeight: 8,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportSummaryDialog extends StatelessWidget {
  final int imported;
  final int duplicates;
  final int failed;
  final int needsReview;

  const _ImportSummaryDialog({
    required this.imported,
    required this.duplicates,
    required this.failed,
    this.needsReview = 0,
  });

  @override
  Widget build(BuildContext context) {
    final hasNew = imported > 0;
    final accent = hasNew ? AppColors.primary : AppColors.gold;

    return Dialog(
      backgroundColor: Colors.transparent,
      child: GlassContainer(
        color: accent,
        borderRadius: Radii.lgAll,
        blurSigma: 20,
        tintOpacityStart: 0.16,
        tintOpacityEnd: 0.06,
        borderOpacity: 0.25,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasNew ? Icons.check_circle_rounded : Icons.info_rounded,
              color: accent,
              size: 48,
            ),
            const SizedBox(height: 16),
            Text(
              hasNew ? 'Import complete' : 'Nothing new to import',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 20),
            _SummaryRow(
              icon: Icons.add_circle_outline_rounded,
              label: 'Imported',
              value: imported,
              color: AppColors.primary,
            ),
            if (duplicates > 0) ...[
              const SizedBox(height: 12),
              _SummaryRow(
                icon: Icons.content_copy_rounded,
                label: 'Duplicates skipped',
                value: duplicates,
                color: AppColors.textSecondary,
              ),
            ],
            if (failed > 0) ...[
              const SizedBox(height: 12),
              _SummaryRow(
                icon: Icons.error_outline_rounded,
                label: 'Could not be read',
                value: failed,
                color: AppColors.error,
              ),
            ],
            if (needsReview > 0) ...[
              const SizedBox(height: 12),
              _SummaryRow(
                icon: Icons.flag_outlined,
                label: 'To review in Transactions',
                value: needsReview,
                color: AppColors.warning,
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textOnPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Done',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final int value;
  final Color color;

  const _SummaryRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
            ),
          ),
        ),
        Text(
          '$value',
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ],
    );
  }
}

// ==========================================================
// AI LOADING SPINNER — glowing woven strands, natively recreated in
// Flutter (Canvas paths + blurred strokes) from the "Strands" React
// Bits reference the user provided, recolored to the app's own
// green/gold palette instead of orange/purple/cyan. Verified live
// on-device (screenshotted mid-animation) before landing here —
// replaces the single breathing orb, which this reference made clear
// read as too plain by comparison.
// ==========================================================
class _AiLoadingSpinner extends StatefulWidget {
  const _AiLoadingSpinner();

  @override
  State<_AiLoadingSpinner> createState() => _AiLoadingSpinnerState();
}

class _AiLoadingSpinnerState extends State<_AiLoadingSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const _colors = [AppColors.primary, AppColors.primaryLight, AppColors.gold];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => CustomPaint(
        size: const Size(160, 96),
        painter: _StrandsPainter(
          time: _controller.value * 6,
          colors: _colors,
        ),
      ),
    );
  }
}

/// Draws a handful of wavy, glowing strands weaving across the
/// canvas — each strand is a sampled sine-combination path (matching
/// the reference component's wave math), stroked twice: a wide
/// blurred pass for glow, then a thin crisp pass for the bright core.
///
/// The taper fades each strand's own paint (a gradient baked directly
/// into the stroke), rather than a separate outer mask layered on
/// top — two independently-tuned fades didn't line up, so the
/// strands' converging, overlapping ends "popped into view" right as
/// the outer mask finished opening, showing up as a bright detached
/// dot at each edge instead of a clean continuous taper.
class _StrandsPainter extends CustomPainter {
  final double time;
  final List<Color> colors;

  _StrandsPainter({required this.time, required this.colors});

  static const int strandCount = 3;
  static const double speed = 0.6;
  static const double waviness = 1.1;
  static const double taper = 2.2;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cy = h / 2;
    final aspect = w / h;
    final fadeRect = Rect.fromLTWH(0, 0, w, h);

    for (int i = 0; i < strandCount; i++) {
      final fi = i.toDouble();
      final ph = fi * 1.7;
      final freq = (2.0 + fi * 0.35) * waviness;
      final spd = 1.4 + fi * 1.2;
      final tt = time * speed;

      final path = Path();
      const steps = 72;
      for (int s = 0; s <= steps; s++) {
        final nx = (s / steps) * 2 - 1; // -1..1
        final px = nx * (aspect / 2);
        final wave = math.sin(px * freq + tt * spd + ph) * 0.6 +
            math.sin(px * freq * 1.1 - tt * spd * 0.7 + ph * 1.7) * 0.4;
        final env = math
            .pow(math.cos(px * math.pi * 0.65).clamp(0.0, 1.0), taper)
            .toDouble();
        final amp = 0.30 * env;
        final ny = wave * amp;

        final x = s / steps * w;
        final y = cy - ny * h;
        if (s == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }

      final color = colors[i % colors.length];
      final fadeShader = LinearGradient(
        colors: [
          color.withOpacity(0.0),
          color,
          color,
          color.withOpacity(0.0),
        ],
        stops: const [0.0, 0.4, 0.6, 1.0],
      ).createShader(fadeRect);

      final glowPaint = Paint()
        ..shader = fadeShader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 9
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
      canvas.drawPath(path, glowPaint);

      final linePaint = Paint()
        ..shader = fadeShader
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round;
      canvas.drawPath(path, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrandsPainter oldDelegate) => true;
}

class _FileTypeBadge extends StatelessWidget {
  final String label;
  final Color color;
  final double size;

  const _FileTypeBadge({
    required this.label,
    this.color = AppColors.primary,
    this.size = 64,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.insert_drive_file_rounded,
            size: size,
            color: Colors.white.withOpacity(0.92),
          ),
          Positioned(
            bottom: size * 0.16,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: size * 0.09,
                vertical: size * 0.03,
              ),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.16,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData? icon;
  final Widget? customIcon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  const _ActionButton({
    this.icon,
    this.customIcon,
    required this.label,
    required this.subtitle,
    required this.color,
    required this.onTap,
  }) : assert(icon != null || customIcon != null);

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: GlassContainer(
        color: color,
        borderRadius: Radii.lgAll,
        blurSigma: 14,
        tintOpacityStart: 0.12,
        tintOpacityEnd: 0.04,
        borderOpacity: 0.2,
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withOpacity(0.15),
                borderRadius: BorderRadius.circular(14),
              ),
              child: customIcon ?? Icon(icon, color: color, size: 32),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_ios,
                color: AppColors.textSecondary, size: 16),
          ],
        ),
      ),
    );
  }
}

class _ResultField extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool isLarge;

  const _ResultField({
    required this.icon,
    required this.label,
    required this.value,
    this.isLarge = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.primary.withOpacity(0.15),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: AppColors.primary, size: 20),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: isLarge ? 24 : 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ConfidenceBadge extends StatelessWidget {
  final String confidence;

  const _ConfidenceBadge({required this.confidence});

  Color get _color {
    switch (confidence) {
      case 'high': return AppColors.success;
      case 'medium': return AppColors.warning;
      case 'low': return AppColors.error;
      default: return AppColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: _color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: _color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            confidence.toUpperCase(),
            style: TextStyle(
              color: _color,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
