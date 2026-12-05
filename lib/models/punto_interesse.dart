import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

/// Tipi di punto di interesse mostrati sulla mappa, oltre agli edifici.
enum TipoPunto {
  bar('Bar', Icons.local_cafe_outlined, Color(0xFFB7791F)),
  associazione('Associazioni', Icons.groups_outlined, Color(0xFF7B5EA7)),
  dae('Defibrillatori', Icons.monitor_heart_outlined, Color(0xFFC1443C));

  const TipoPunto(this.label, this.icon, this.colore);
  final String label;
  final IconData icon;
  final Color colore;

  static TipoPunto? daNome(String? n) {
    for (final t in values) {
      if (t.name == n) return t;
    }
    return null;
  }
}

/// Punto di interesse (bar, defibrillatore…) da `assets/punti_interesse.json`.
/// Fonti: pagina "Residenze, mensa e punti ristoro" di web.unisa.it per i bar,
/// la Campus Map UNISA per i defibrillatori e l'assegnazione delle sedi
/// 2026–2028 per le associazioni studentesche.
class PuntoInteresse {
  const PuntoInteresse({
    required this.tipo,
    required this.nome,
    required this.dove,
    required this.piano,
    required this.orario,
    required this.telefono,
    required this.posizione,
    required this.polo,
    required this.fonte,
    required this.indicativa,
    this.nota = '',
    this.stanza = '',
    this.edificio = '',
    this.mapId = '',
    this.logo = '',
    this.stanzaPoligono = const [],
    this.stanzaCertezza = '',
    this.breve = '',
  });

  final TipoPunto tipo;
  final String nome;
  final String dove;
  final String piano;
  final String orario;
  final String telefono;
  final LatLng posizione;
  final String polo;
  final String fonte;

  /// Vero quando la posizione è quella dell'edificio e non il punto esatto.
  final bool indicativa;
  final String nota;

  /// Codice ARCHIBUS della stanza (associazioni), es. FSTEC-01PTE017.
  final String stanza;

  /// Chiave dell'edificio in `campus_easyrooms.json` e mappa EasyRoom del
  /// piano, per aprire la planimetria giusta.
  final String edificio;
  final String mapId;

  /// Contorni delle stanze sulla planimetria EasyRoom (una o più, in
  /// coordinate pixel della mappa, x,y,x,y…). Ricavato dalla numerazione ARCHIBUS tra aule note:
  /// è una posizione stimata, non ufficiale.
  final List<List<int>> stanzaPoligono;

  /// "alta" o "media": quanto è affidabile la stima della stanza.
  final String stanzaCertezza;

  /// Nome corto per le etichette sulla pianta (stanze piccole).
  final String breve;
  String get nomeBreve => breve.isNotEmpty ? breve : nome;

  /// Logo ufficiale (asset), quando disponibile da una fonte pubblica
  /// dell'associazione; altrimenti si usa l'icona del tipo.
  final String logo;

  /// Avatar circolare: logo se presente, altrimenti icona colorata.
  Widget avatar(double size) {
    if (logo.isEmpty) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: tipo.colore,
        child: Icon(tipo.icon, size: size * 0.55, color: Colors.white),
      );
    }
    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        padding: EdgeInsets.all(size * 0.08),
        child: Image.asset(logo, fit: BoxFit.contain),
      ),
    );
  }

  static PuntoInteresse? fromJson(Map<String, dynamic> j) {
    final tipo = TipoPunto.daNome(j['tipo']?.toString());
    final pos = j['pos'] as List?;
    if (tipo == null || pos == null || pos.length != 2) return null;
    return PuntoInteresse(
      tipo: tipo,
      nome: j['nome']?.toString() ?? '',
      dove: j['dove']?.toString() ?? '',
      piano: j['piano']?.toString() ?? '',
      orario: j['orario']?.toString() ?? '',
      telefono: j['tel']?.toString() ?? '',
      posizione: LatLng((pos[0] as num).toDouble(), (pos[1] as num).toDouble()),
      polo: j['polo']?.toString() ?? 'fisciano',
      fonte: j['fonte']?.toString() ?? '',
      indicativa: j['indicativa'] == true,
      nota: j['nota']?.toString() ?? '',
      stanza: j['stanza']?.toString() ?? '',
      edificio: j['edificio']?.toString() ?? '',
      mapId: j['map_id']?.toString() ?? '',
      logo: j['logo']?.toString() ?? '',
      stanzaPoligono: [
        for (final poly in (j['stanza_poly'] as List? ?? const []))
          (poly as List).cast<int>(),
      ],
      stanzaCertezza: j['stanza_certezza']?.toString() ?? '',
      breve: j['breve']?.toString() ?? '',
    );
  }
}

class PuntiInteresseRepository {
  PuntiInteresseRepository._();
  static final PuntiInteresseRepository instance = PuntiInteresseRepository._();

  List<PuntoInteresse>? _cache;

  Future<List<PuntoInteresse>> getAll() async {
    if (_cache != null) return _cache!;
    try {
      final raw = await rootBundle.loadString('assets/punti_interesse.json');
      final list = jsonDecode(raw) as List;
      return _cache = [
        for (final e in list) ?PuntoInteresse.fromJson(e as Map<String, dynamic>),
      ];
    } catch (_) {
      return const [];
    }
  }
}
