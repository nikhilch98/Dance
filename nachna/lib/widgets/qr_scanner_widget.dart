import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../models/qr_verification.dart';
import '../services/admin_service.dart';
import '../theme/nachna_theme.dart';

class QRScannerWidget extends StatefulWidget {
  const QRScannerWidget({super.key});

  @override
  State<QRScannerWidget> createState() => _QRScannerWidgetState();
}

class _QRScannerWidgetState extends State<QRScannerWidget>
    with WidgetsBindingObserver {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  Barcode? result;
  bool _isScanning = true;
  bool _isVerifying = false;
  QRVerificationResponse? _verificationResult;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (!_disposed) {
      switch (state) {
        case AppLifecycleState.paused:
        case AppLifecycleState.detached:
        case AppLifecycleState.hidden:
          controller.stop();
          break;
        case AppLifecycleState.resumed:
          if (_isScanning) {
            controller.start();
          }
          break;
        case AppLifecycleState.inactive:
          break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: NachnaTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // Camera scanner area
            Expanded(
              flex: 5,
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  color: NachnaTheme.ink,
                  border: Border.all(color: NachnaTheme.border, width: 1.5),
                  boxShadow: NachnaTheme.elevatedShadow,
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    GestureDetector(
                      onLongPress: _performAutoFocus,
                      onTap: _performAutoFocus,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MobileScanner(
                            controller: controller,
                            onDetect: _onDetect,
                          ),
                          Center(
                            child: Container(
                              width: MediaQuery.of(context).size.width * 0.58,
                              height: MediaQuery.of(context).size.width * 0.58,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: NachnaTheme.accent,
                                  width: 3.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Controls
                    Positioned(
                      top: 14,
                      right: 14,
                      child: Column(
                        children: [
                          _buildCompactControlButton(
                            icon: Icons.flash_on_rounded,
                            onPressed: () async => controller.toggleTorch(),
                          ),
                          const SizedBox(height: 10),
                          _buildCompactControlButton(
                            icon: _isScanning
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            onPressed: _toggleScanning,
                          ),
                          const SizedBox(height: 10),
                          _buildCompactControlButton(
                            icon: Icons.flip_camera_ios_rounded,
                            onPressed: () async => controller.switchCamera(),
                          ),
                        ],
                      ),
                    ),

                    // Hint pill
                    Positioned(
                      bottom: 14,
                      left: 14,
                      right: 14,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            vertical: 8, horizontal: 12),
                        decoration: BoxDecoration(
                          color: NachnaTheme.surface.withOpacity(0.94),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: NachnaTheme.border),
                        ),
                        child: const Text(
                          'Tap to focus • Align attendee QR inside the frame',
                          style: TextStyle(
                            color: NachnaTheme.ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Results area
            Expanded(
              flex: 4,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset + 92),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isVerifying)
                      _buildVerificationLoading()
                    else if (_verificationResult != null)
                      _buildVerificationResult()
                    else
                      _buildScanningInstructions(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactControlButton({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: NachnaTheme.surface.withOpacity(0.92),
          border: Border.all(color: NachnaTheme.border),
          boxShadow: NachnaTheme.softShadow,
        ),
        child: Icon(icon, color: NachnaTheme.ink, size: 20),
      ),
    );
  }

  void _showFocusIndicator() {
    if (_disposed || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.center_focus_strong, color: Colors.white, size: 16),
            SizedBox(width: 8),
            Text(
              'Camera auto-focused',
              style: TextStyle(color: Colors.white, fontSize: 13.5),
            ),
          ],
        ),
        backgroundColor: NachnaTheme.ink,
        duration: const Duration(milliseconds: 800),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.only(bottom: 100, left: 20, right: 20),
      ),
    );
  }

  Widget _buildScanningInstructions() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: NachnaTheme.accentSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.qr_code_scanner_rounded,
              color: NachnaTheme.accent,
              size: 28,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Scan Nachna QR Pass',
            style: TextStyle(
              color: NachnaTheme.ink,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 5),
          const Text(
            'Position the attendee QR code inside the frame to verify their workshop pass.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: NachnaTheme.ink2,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationLoading() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: NachnaTheme.border),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: const Column(
        children: [
          CircularProgressIndicator(
            valueColor: AlwaysStoppedAnimation<Color>(NachnaTheme.accent),
            strokeWidth: 2.5,
          ),
          SizedBox(height: 12),
          Text(
            'Verifying QR code...',
            style: TextStyle(
              color: NachnaTheme.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationResult() {
    final result = _verificationResult!;
    final isValid = result.valid;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: NachnaTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isValid
              ? NachnaTheme.emerald.withOpacity(0.45)
              : NachnaTheme.accent.withOpacity(0.45),
          width: 1.5,
        ),
        boxShadow: NachnaTheme.softShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: isValid
                      ? NachnaTheme.emeraldSoft
                      : NachnaTheme.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  isValid ? Icons.verified_rounded : Icons.error_outline_rounded,
                  color: isValid ? NachnaTheme.emerald : NachnaTheme.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                isValid ? 'Valid Registration' : 'Invalid QR Code',
                style: const TextStyle(
                  color: NachnaTheme.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (isValid && result.registrationData != null)
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _markAttendance(result.registrationData!),
                    icon: const Icon(Icons.check_circle_outline, size: 17),
                    label: const Text(
                      'Mark Attendance',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: NachnaTheme.emerald,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _resetScanner,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: NachnaTheme.border),
                      foregroundColor: NachnaTheme.ink,
                      backgroundColor: NachnaTheme.surfaceSubtle,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Scan Another',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            )
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _resetScanner,
                style: ElevatedButton.styleFrom(
                  backgroundColor: NachnaTheme.ink,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Scan Another',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (isValid && result.registrationData != null)
            ..._buildRegistrationDetails(result.registrationData!)
          else if (!isValid)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                result.error ?? 'Unknown error',
                style: const TextStyle(
                  color: NachnaTheme.accent,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _buildRegistrationDetails(RegistrationData data) {
    return [
      const SizedBox(height: 14),
      Container(height: 1, color: NachnaTheme.border),
      const SizedBox(height: 10),
      _buildDetailRow('Order ID', data.formattedOrderId),
      _buildDetailRow('User', data.registration.userName),
      _buildDetailRow('Phone', data.registration.maskedPhone),
      _buildDetailRow('Workshop', data.workshop.title),
      _buildDetailRow('Artist(s)', data.workshop.artistNames),
      _buildDetailRow('Studio', data.workshop.studio),
      _buildDetailRow('Date', data.workshop.date),
      _buildDetailRow('Time', data.workshop.time),
      _buildDetailRow('Amount', data.registration.formattedAmount),
      if (data.payment?.transactionId != null)
        _buildDetailRow('Transaction', data.payment!.transactionId),
      _buildDetailRow('Valid Until', data.verification.timeRemaining),
    ];
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              '$label:',
              style: const TextStyle(
                color: NachnaTheme.ink3,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: NachnaTheme.ink,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onDetect(BarcodeCapture capture) {
    if (_disposed || !_isScanning || _isVerifying) return;
    for (final barcode in capture.barcodes) {
      final code = barcode.rawValue;
      if (code != null && code.isNotEmpty) {
        result = barcode;
        _verifyQRCode(code);
        break;
      }
    }
  }

  void _toggleScanning() {
    if (_disposed) return;
    setState(() => _isScanning = !_isScanning);
    if (_isScanning) {
      controller.start();
    } else {
      controller.stop();
    }
  }

  void _verifyQRCode(String qrData) async {
    if (_disposed) return;

    setState(() {
      _isVerifying = true;
      _isScanning = false;
      _verificationResult = null;
    });

    try {
      final result = await AdminService.verifyQRCode(qrData);
      if (!_disposed && mounted) {
        setState(() {
          _verificationResult = result;
          _isVerifying = false;
        });
      }
    } catch (e) {
      if (!_disposed && mounted) {
        setState(() {
          _verificationResult = QRVerificationResponse(
            valid: false,
            error: 'Verification failed: ${e.toString()}',
          );
          _isVerifying = false;
        });
      }
    }
  }

  void _resetScanner() {
    if (_disposed) return;
    setState(() {
      _verificationResult = null;
      _isScanning = true;
    });
    controller.start();
  }

  void _markAttendance(RegistrationData registrationData) async {
    if (_disposed) return;

    setState(() => _isVerifying = true);

    try {
      await AdminService.markAttendance(registrationData.orderId);

      if (!_disposed && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Row(
              children: [
                Icon(Icons.check_circle, color: Colors.white, size: 20),
                SizedBox(width: 8),
                Text(
                  'Attendance marked successfully!',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            backgroundColor: NachnaTheme.emerald,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 3),
          ),
        );
        _resetScanner();
      }
    } catch (e) {
      if (!_disposed && mounted) {
        String errorMessage = e.toString();
        if (errorMessage.startsWith('Exception: ')) {
          errorMessage = errorMessage.substring('Exception: '.length);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    errorMessage,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            backgroundColor: NachnaTheme.accent,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } finally {
      if (!_disposed && mounted) {
        setState(() => _isVerifying = false);
      }
    }
  }

  Future<void> _performAutoFocus() async {
    if (_disposed) return;
    try {
      await controller.stop();
      await Future.delayed(const Duration(milliseconds: 100));
      await controller.start();
      _showFocusIndicator();
    } catch (e) {
      debugPrint('Error performing auto focus: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    try {
      controller.dispose();
    } catch (e) {
      debugPrint('Error disposing camera controller: $e');
    }
    super.dispose();
  }
}
