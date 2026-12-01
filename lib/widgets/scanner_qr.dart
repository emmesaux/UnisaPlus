import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Scanner QR ottimizzato per codici lontani, come il QR della lezione
/// proiettato in aula.
///
/// Rispetto allo scanner con impostazioni predefinite:
/// - analizza a 1920x1080 (solo Android: il default di CameraX è circa
///   640x480, quindi da lontano il QR occupa troppi pochi pixel per essere
///   decodificato);
/// - cerca solo QR, non tutti i formati: decodifica più rapida e affidabile;
/// - analizza ogni fotogramma invece di uno ogni 250 ms;
/// - aggiunge lo zoom (pizzico a due dita o slider), che da lontano è la
///   leva più efficace.
class ScannerQr extends StatefulWidget {
  const ScannerQr({
    super.key,
    required this.onDetect,
    this.velocita = DetectionSpeed.unrestricted,
  });

  final void Function(BarcodeCapture capture) onDetect;

  /// `unrestricted` di default: chi usa lo scanner gestisce già i doppioni.
  final DetectionSpeed velocita;

  @override
  State<ScannerQr> createState() => _ScannerQrState();
}

class _ScannerQrState extends State<ScannerQr> {
  late final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    cameraResolution: const Size(1920, 1080),
    detectionSpeed: widget.velocita,
  );

  /// Zoom normalizzato 0..1 (minimo..massimo della fotocamera).
  double _zoom = 0;
  double _zoomInizioPizzico = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _impostaZoom(double valore) async {
    final z = valore.clamp(0.0, 1.0);
    setState(() => _zoom = z);
    try {
      await _controller.setZoomScale(z);
    } catch (_) {
      // Fotocamera non ancora avviata: lo zoom si riapplica al prossimo gesto.
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onScaleStart: (_) => _zoomInizioPizzico = _zoom,
      onScaleUpdate: (d) {
        if (d.pointerCount < 2) return;
        _impostaZoom(_zoomInizioPizzico + (d.scale - 1) * 0.5);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: widget.onDetect),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Riduci zoom',
                    onPressed: () => _impostaZoom(_zoom - 0.1),
                    icon: const Icon(Icons.zoom_out, color: Colors.white),
                  ),
                  Expanded(
                    child: Slider(
                      value: _zoom,
                      onChanged: _impostaZoom,
                      activeColor: Colors.white,
                      inactiveColor: Colors.white38,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Aumenta zoom',
                    onPressed: () => _impostaZoom(_zoom + 0.1),
                    icon: const Icon(Icons.zoom_in, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
