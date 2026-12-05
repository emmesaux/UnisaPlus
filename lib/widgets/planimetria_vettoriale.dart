import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../models/campus_map_data.dart';

/// Geometria vettoriale di un piano: ricalcata offline dalle planimetrie
/// EasyRoom (vedi `assets/planimetrie_vettoriali.json`), in coordinate pixel
/// della mappa originale, le stesse di `coordX/coordY` delle aule.
class PianoVettoriale {
  PianoVettoriale({
    required this.larghezza,
    required this.altezza,
    required this.sagoma,
    required this.muri,
  }) : contenuto = muri.getBounds().expandToInclude(
          sagoma.getBounds().isEmpty ? muri.getBounds() : sagoma.getBounds(),
        );

  final double larghezza;
  final double altezza;
  final Path sagoma;
  final Path muri;

  /// Area effettivamente disegnata (il foglio ha ampi margini bianchi):
  /// è quella da inquadrare all'apertura.
  final Rect contenuto;
}

class PlanimetrieRepository {
  PlanimetrieRepository._();
  static final PlanimetrieRepository instance = PlanimetrieRepository._();

  Map<String, dynamic>? _mappeGrezze;
  final Map<String, List<int>> _stanzeGrezze = {};
  final Map<String, PianoVettoriale> _piani = {};
  final Map<String, Path> _stanze = {};
  Future<void>? _caricamento;

  Future<void> _carica() => _caricamento ??= () async {
        final raw = await rootBundle.loadString(
          'assets/planimetrie_vettoriali.json',
        );
        final json = jsonDecode(raw) as Map<String, dynamic>;
        _mappeGrezze = json['maps'] as Map<String, dynamic>;
        (json['rooms'] as Map<String, dynamic>).forEach((id, v) {
          _stanzeGrezze[id] = (v as List).cast<int>();
        });
      }();

  static Path _path(Iterable<List<int>> poligoni) {
    final p = Path()..fillType = PathFillType.evenOdd;
    for (final pts in poligoni) {
      if (pts.length < 6) continue;
      p.moveTo(pts[0].toDouble(), pts[1].toDouble());
      for (var i = 2; i + 1 < pts.length; i += 2) {
        p.lineTo(pts[i].toDouble(), pts[i + 1].toDouble());
      }
      p.close();
    }
    return p;
  }

  /// Piano vettoriale della mappa [mapId], o null se non è stato ricalcato
  /// (in quel caso si mostra l'immagine originale).
  Future<PianoVettoriale?> piano(String mapId) async {
    if (mapId.isEmpty) return null;
    try {
      await _carica();
    } catch (_) {
      return null;
    }
    final cache = _piani[mapId];
    if (cache != null) return cache;
    final m = _mappeGrezze?[mapId] as Map<String, dynamic>?;
    if (m == null) return null;
    List<List<int>> lista(String k) => (m[k] as List)
        .map((e) => (e as List).cast<int>())
        .toList(growable: false);
    final piano = PianoVettoriale(
      larghezza: (m['w'] as num).toDouble(),
      altezza: (m['h'] as num).toDouble(),
      sagoma: _path(lista('s')),
      muri: _path(lista('m')),
    );
    return _piani[mapId] = piano;
  }

  /// Contorno della stanza ricalcata per l'aula [roomId], se disponibile.
  Path? stanza(String roomId) {
    final cache = _stanze[roomId];
    if (cache != null) return cache;
    final pts = _stanzeGrezze[roomId];
    if (pts == null) return null;
    return _stanze[roomId] = _path([pts]);
  }
}

/// Aula da disegnare sulla pianta, con lo stato già calcolato.
class AulaSuPianta {
  AulaSuPianta({required this.pin, required this.libera, this.contorno});

  final CampusRoomPin pin;
  final bool libera;

  /// Poligono ricalcato; se null si usa un riquadro attorno al punto.
  final Path? contorno;

  static const larghezzaRiquadro = 116.0;
  static const altezzaRiquadro = 52.0;

  Path get forma =>
      contorno ??
      (Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(pin.coordX!, pin.coordY!),
              width: larghezzaRiquadro,
              height: altezzaRiquadro,
            ),
            const Radius.circular(10),
          ),
        ));
}

/// Stanza non-aula da evidenziare (es. sede di un'associazione).
class StanzaEvidenziata {
  StanzaEvidenziata({
    required this.contorno,
    required this.etichetta,
    required this.colore,
    required this.onTap,
  });

  final Path contorno;
  final String etichetta;
  final Color colore;
  final VoidCallback onTap;

  static Path daPunti(List<List<int>> poligoni) =>
      PlanimetrieRepository._path(poligoni);
}

/// Pianta vettoriale con le aule cliccabili. Va messa dentro un
/// `InteractiveViewer`: disegna in coordinate mappa su un'area
/// [PianoVettoriale.larghezza] x [PianoVettoriale.altezza].
class PlanimetriaVettoriale extends StatelessWidget {
  const PlanimetriaVettoriale({
    super.key,
    required this.piano,
    required this.aule,
    required this.onTapAula,
    this.selezionata,
    this.stanzeEvidenziate = const [],
  });

  final PianoVettoriale piano;
  final List<AulaSuPianta> aule;
  final ValueChanged<CampusRoomPin> onTapAula;
  final String? selezionata;
  final List<StanzaEvidenziata> stanzeEvidenziate;

  static const coloreLibera = Color(0xFF2E7D5B);
  static const coloreOccupata = Color(0xFFC1443C);

  AulaSuPianta? _aulaIn(Offset p) {
    // Dall'ultima disegnata (in cima) alla prima.
    for (final a in aule.reversed) {
      if (a.forma.contains(p)) return a;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final scuro = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: piano.larghezza,
      height: piano.altezza,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final a = _aulaIn(d.localPosition);
          if (a != null) {
            onTapAula(a.pin);
            return;
          }
          for (final s in stanzeEvidenziate) {
            if (s.contorno.contains(d.localPosition)) {
              s.onTap();
              return;
            }
          }
        },
        child: CustomPaint(
          painter: _PlanimetriaPainter(
            piano: piano,
            aule: aule,
            selezionata: selezionata,
            stanzeEvidenziate: stanzeEvidenziate,
            pavimento: scuro
                ? scheme.surfaceContainerHigh
                : scheme.surfaceContainerHighest,
            muro: scheme.onSurface.withValues(alpha: scuro ? 0.92 : 0.9),
            testo: scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _PlanimetriaPainter extends CustomPainter {
  _PlanimetriaPainter({
    required this.piano,
    required this.aule,
    required this.selezionata,
    required this.stanzeEvidenziate,
    required this.pavimento,
    required this.muro,
    required this.testo,
  });

  final PianoVettoriale piano;
  final List<AulaSuPianta> aule;
  final String? selezionata;
  final List<StanzaEvidenziata> stanzeEvidenziate;
  final Color pavimento;
  final Color muro;
  final Color testo;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(piano.sagoma, Paint()..color = pavimento);

    for (final s in stanzeEvidenziate) {
      canvas.drawPath(s.contorno, Paint()..color = s.colore.withValues(alpha: 0.45));
      canvas.drawPath(
        s.contorno,
        Paint()
          ..color = s.colore
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
    }

    for (final a in aule) {
      final colore = a.libera
          ? PlanimetriaVettoriale.coloreLibera
          : PlanimetriaVettoriale.coloreOccupata;
      final sel = a.pin.id == selezionata;
      final forma = a.forma;
      canvas.drawPath(
        forma,
        Paint()..color = colore.withValues(alpha: sel ? 0.6 : 0.42),
      );
      canvas.drawPath(
        forma,
        Paint()
          ..color = colore
          ..style = PaintingStyle.stroke
          ..strokeWidth = sel ? 6 : 3,
      );
    }

    // Riempimento + contorno sottile: a zoom ridotto i muri di 2-3 px del
    // disegno originale resterebbero quasi invisibili.
    canvas.drawPath(piano.muri, Paint()..color = muro);
    canvas.drawPath(
      piano.muri,
      Paint()
        ..color = muro
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    for (final a in aule) {
      _etichetta(canvas, a);
    }
    for (final s in stanzeEvidenziate) {
      _testo(canvas, s.etichetta, s.contorno.getBounds());
    }
  }

  void _testo(Canvas canvas, String testo, Rect box) {
    final tp = TextPainter(
      text: TextSpan(
        text: testo,
        style: TextStyle(
          color: this.testo,
          fontSize: (box.shortestSide / 5).clamp(13.0, 24.0),
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 4,
      ellipsis: '…',
    )..layout(maxWidth: (box.width - 12).clamp(50.0, 300.0));
    final pos = box.center - Offset(tp.width / 2, tp.height / 2);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(pos.dx - 5, pos.dy - 3, tp.width + 10, tp.height + 6),
        const Radius.circular(6),
      ),
      Paint()..color = pavimento.withValues(alpha: 0.85),
    );
    tp.paint(canvas, pos);
  }

  void _etichetta(Canvas canvas, AulaSuPianta a) {
    final box = a.forma.getBounds();
    final centro = Offset(a.pin.coordX!, a.pin.coordY!);
    // Il testo sta nella stanza: dimensione in base al lato più corto.
    final maxW = (box.width - 16).clamp(60.0, 360.0);
    final font = (box.shortestSide / 5).clamp(13.0, 30.0);
    final tp = TextPainter(
      text: TextSpan(
        text: a.pin.name,
        style: TextStyle(
          color: testo,
          fontSize: font,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      maxLines: 3,
      ellipsis: '…',
    )..layout(maxWidth: maxW);
    final pos = centro - Offset(tp.width / 2, tp.height / 2);
    final sfondo = RRect.fromRectAndRadius(
      Rect.fromLTWH(pos.dx - 6, pos.dy - 3, tp.width + 12, tp.height + 6),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      sfondo,
      Paint()..color = pavimento.withValues(alpha: 0.82),
    );
    tp.paint(canvas, pos);
  }

  @override
  bool shouldRepaint(_PlanimetriaPainter old) =>
      old.piano != piano ||
      old.aule != aule ||
      old.selezionata != selezionata ||
      old.stanzeEvidenziate != stanzeEvidenziate ||
      old.pavimento != pavimento ||
      old.muro != muro;
}
