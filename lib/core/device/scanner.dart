import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/tr.dart';

/// Reading barcodes with the camera, on iPhone, Android and Mac. The reading happens on the device.
///
/// A USB or Bluetooth scanner needs none of this: it types the code into the search field.
class CodeScanner {
  /// Not in a browser: there it would load code from the internet, which this app never does.
  static bool get hasCamera =>
      !kIsWeb && const {TargetPlatform.iOS, TargetPlatform.android, TargetPlatform.macOS}.contains(defaultTargetPlatform);

  /// Shows the camera and returns the first code it sees, or null. Replaceable in tests.
  static Future<String?> Function(BuildContext context) scan = _scan;

  static Future<String?> _scan(BuildContext context) =>
      Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScannerPage()));

  /// Keeps the camera open and calls [onCode] for each code. It returns what to show below the camera.
  static Future<void> scanMany(BuildContext context, String Function(String code) onCode) =>
      Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => _ScannerPage(onCode: onCode)));
}

class _ScannerPage extends StatefulWidget {
  final String Function(String code)? onCode;
  const _ScannerPage({this.onCode});

  @override
  State<_ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<_ScannerPage> {
  final _camera = MobileScannerController();
  bool _done = false;
  String _last = '';
  DateTime _lastAt = DateTime(0);
  String _message = 'Hold the barcode in front of the camera';

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  void _found(BarcodeCapture seen) {
    final code = seen.barcodes.map((b) => b.rawValue ?? '').where((v) => v.isNotEmpty).firstOrNull;
    if (code == null || _done) return;
    final many = widget.onCode;
    if (many == null) {
      _done = true;
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(code);
      return;
    }
    // The camera sees the same label many times a second. It counts again after two seconds.
    final now = DateTime.now();
    if (code == _last && now.difference(_lastAt) < const Duration(seconds: 2)) return;
    _last = code;
    _lastAt = now;
    HapticFeedback.mediumImpact();
    setState(() => _message = many(code));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: IconButton(
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(LucideIcons.x, size: 20),
          ),
          title: Text(tr('Scan a barcode'), style: const TextStyle(color: Colors.white, fontSize: 16)),
          actions: [
            IconButton(
              tooltip: 'Light',
              onPressed: _camera.toggleTorch,
              icon: const Icon(LucideIcons.flashlight, size: 20),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: MobileScanner(
                controller: _camera,
                onDetect: _found,
                errorBuilder: (_, error) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      tr(error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? 'SMRT Ledger may not use the camera. Allow it in the settings of this device.'
                          : 'The camera could not be opened.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Text(
                  tr(_message),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      );
}
