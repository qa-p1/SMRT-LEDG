import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

/// Pure offline vector QR Code painter using `package:qr` for NPCI UPI deep links
/// (`upi://pay?pa=...`) across Android, iOS, macOS, Windows, Linux, and Web (§4 Phase 2 & 3).
class OfflineQrCodeWidget extends StatelessWidget {
  final String data;
  final double size;
  final Color foreground;
  final Color background;

  const OfflineQrCodeWidget({
    super.key,
    required this.data,
    this.size = 160,
    this.foreground = const Color(0xFF0F172A),
    this.background = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final qr = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qr);

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: CustomPaint(
        painter: _QrPainter(qrImage: qrImage, color: foreground),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage qrImage;
  final Color color;

  const _QrPainter({required this.qrImage, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final modules = qrImage.moduleCount;
    if (modules <= 0) return;
    final cell = size.width / modules;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    for (var row = 0; row < modules; row++) {
      for (var col = 0; col < modules; col++) {
        if (qrImage.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(col * cell, row * cell, cell + 0.3, cell + 0.3),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.qrImage != qrImage || oldDelegate.color != color;
}
