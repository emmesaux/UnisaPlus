import 'package:flutter/material.dart';
import '../widgets/app_arrow.dart';
import '../models/aula.dart';
import '../models/campus_map_data.dart';
import '../models/punto_interesse.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/dettaglio_aula_sheet.dart';
import '../widgets/planimetria_vettoriale.dart';

/// Planimetria dell'edificio piano per piano, con le aule cliccabili colorate
/// in base alla disponibilità in tempo reale. La pianta è vettoriale (ricalcata
/// dalle planimetrie EasyRoom); se un piano non è stato ricalcato si mostra
/// l'immagine originale con i riquadri delle aule.
class EdificioMapScreen extends StatefulWidget {
  const EdificioMapScreen({
    super.key,
    required this.building,
    this.api,
    this.initialFloorIndex,
  });

  final CampusBuildingData building;
  final ApiService? api;
  /// Piano da mostrare all'apertura; se null il Piano Terra (o il primo).
  final int? initialFloorIndex;

  @override
  State<EdificioMapScreen> createState() => _EdificioMapScreenState();
}

class _EdificioMapScreenState extends State<EdificioMapScreen> {
  late int _selectedFloorIndex;
  final TransformationController _transCtrl = TransformationController();
  final TextEditingController _searchCtrl = TextEditingController();

  PianoVettoriale? _piano;
  String _pianoDi = '';
  bool _caricandoPiano = false;
  String? _aulaSelezionata;
  Size? _vistaAdattataA;

  Map<String, AulaConOrario> _liveAule = {};
  List<PuntoInteresse> _associazioni = const [];
  bool _isLoadingLive = false;
  String _filtroAula = '';

  // Dimensioni standard delle planimetrie EasyRoom (A4 landscape)
  static const double _mapWidth = 1653.0;
  static const double _mapHeight = 1169.0;

  @override
  void initState() {
    super.initState();
    final floors = widget.building.floors;
    final terra = floors.indexWhere((f) => f.floorLabel.startsWith('Piano Terra'));
    _selectedFloorIndex = (widget.initialFloorIndex ?? (terra >= 0 ? terra : 0))
        .clamp(0, floors.isEmpty ? 0 : floors.length - 1);
    _caricaAuleLive();
    _caricaPiano();
    _caricaAssociazioni();
  }

  Future<void> _caricaAssociazioni() async {
    final tutti = await PuntiInteresseRepository.instance.getAll();
    if (!mounted) return;
    setState(() {
      _associazioni = tutti
          .where((p) =>
              p.tipo == TipoPunto.associazione &&
              p.edificio == widget.building.name)
          .toList();
    });
  }

  void _mostraAssociazioni(List<PuntoInteresse> lista, CampusFloorData floor) {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.7,
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Associazioni · ${floor.floorLabel}',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            for (final a in lista)
              ListTile(
                leading: a.avatar(40),
                title: Text(a.nome),
                subtitle: Text(
                  '${a.dove} · stanza ${a.stanza}\n'
                  '${a.stanzaPoligono.isEmpty ? 'Stanza non individuata sulla pianta' : a.stanzaCertezza == 'alta' ? 'Sulla pianta: posizione stimata dalla numerazione delle stanze' : 'Sulla pianta: posizione stimata, da verificare'}',
                ),
                isThreeLine: true,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(
                'Le stanze delle associazioni non sono nei dati EasyRoom: '
                'sono collocate in base al codice stanza (es. PTE017) tra le '
                'aule vicine. In caso di dubbio vale il codice sulla porta.',
                style: Theme.of(ctx)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _associazioniDelPiano(ColorScheme scheme, CampusFloorData floor) {
    final qui = _associazioni.where((a) => a.mapId == floor.mapId).toList();
    if (qui.isEmpty) return const SizedBox.shrink();
    final testo = qui.length == 1
        ? qui.first.nome
        : '${qui.length} associazioni su questo piano';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: TipoPunto.associazione.colore.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _mostraAssociazioni(qui, floor),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(TipoPunto.associazione.icon,
                    size: 20, color: TipoPunto.associazione.colore),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(testo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }

  CampusFloorData? get _pianoCorrente {
    final floors = widget.building.floors;
    return _selectedFloorIndex < floors.length ? floors[_selectedFloorIndex] : null;
  }

  Future<void> _caricaPiano() async {
    final floor = _pianoCorrente;
    final mapId = floor?.mapId ?? '';
    setState(() {
      _pianoDi = mapId;
      _piano = null;
      _caricandoPiano = mapId.isNotEmpty;
      _vistaAdattataA = null;
    });
    final piano = await PlanimetrieRepository.instance.piano(mapId);
    if (!mounted || _pianoDi != mapId) return;
    setState(() {
      _piano = piano;
      _caricandoPiano = false;
    });
  }

  /// Adatta il disegno allo spazio disponibile, centrato. In basso resta
  /// libera la barra con l'elenco delle aule.
  void _adattaVista(Size vista) {
    final piano = _piano;
    if (piano == null || vista.isEmpty) return;
    const margine = 16.0;
    const barraAule = 84.0;
    const legenda = 48.0;
    final area = Rect.fromLTRB(
      margine,
      legenda,
      vista.width - margine,
      vista.height - barraAule,
    );
    final c = piano.contenuto.isEmpty
        ? Rect.fromLTWH(0, 0, piano.larghezza, piano.altezza)
        : piano.contenuto;
    final scala = (area.width / c.width < area.height / c.height
            ? area.width / c.width
            : area.height / c.height)
        .clamp(0.05, 4.0)
        .toDouble();
    final dx = area.center.dx - c.center.dx * scala;
    final dy = area.center.dy - c.center.dy * scala;
    _transCtrl.value = Matrix4.identity()
      ..translateByDouble(dx, dy, 0, 1)
      ..scaleByDouble(scala, scala, 1, 1);
    _vistaAdattataA = vista;
  }

  @override
  void dispose() {
    _transCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _caricaAuleLive() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _isLoadingLive = true);
    try {
      final auleList = await api.getAuleLibere();
      final map = <String, AulaConOrario>{};
      for (final ed in auleList) {
        for (final a in ed.aule) {
          map[a.id] = a;
          map[a.nome.toLowerCase().trim()] = a;
        }
      }
      if (mounted) {
        setState(() {
          _liveAule = map;
          _isLoadingLive = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingLive = false);
      }
    }
  }

  AulaConOrario _trovaAula(CampusRoomPin pin) {
    // Cerca prima per id esatto
    if (_liveAule.containsKey(pin.id)) {
      return _liveAule[pin.id]!;
    }
    // Poi per nome
    final nomeLower = pin.name.toLowerCase().trim();
    if (_liveAule.containsKey(nomeLower)) {
      return _liveAule[nomeLower]!;
    }
    // Altrimenti genera modello aula sintetico con disponibilità base
    return AulaConOrario(
      id: pin.id,
      nome: pin.name,
      capacity: pin.capacity.isNotEmpty ? pin.capacity : null,
      coordX: pin.coordX,
      coordY: pin.coordY,
      lezioni: const [],
    );
  }

  void _apriDettaglioAula(CampusRoomPin pin) {
    final aula = _trovaAula(pin);
    DettaglioAulaSheet.mostra(
      context,
      nomeEdificio: widget.building.name,
      aula: aula,
    );
  }

  void _resetZoom() {
    final vista = _vistaAdattataA;
    if (_piano != null && vista != null) {
      _adattaVista(vista);
    } else {
      _transCtrl.value = Matrix4.identity();
    }
  }


  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final floors = widget.building.floors;
    final currentFloor = floors.isNotEmpty && _selectedFloorIndex < floors.length
        ? floors[_selectedFloorIndex]
        : null;

    final roomsOnFloor = currentFloor?.rooms ?? [];
    final roomsFiltered = roomsOnFloor.where((r) {
      if (_filtroAula.isEmpty) return true;
      final q = _filtroAula.toLowerCase();
      return r.name.toLowerCase().contains(q) ||
          r.code.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.building.name, style: const TextStyle(fontSize: 16)),
            Text(
              widget.building.address.isNotEmpty
                  ? widget.building.address
                  : 'Mappa edificio e aule',
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.normal,
              ),
            ),
          ],
        ),
        actions: [
          if (_isLoadingLive)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Aggiorna orari aule',
              onPressed: _caricaAuleLive,
            ),
        ],
      ),
      body: Column(
        children: [
          // Selettore piano: − scende, + sale, al centro il piano corrente.
          if (floors.length > 1) _selettorePiano(scheme, floors),
          if (currentFloor != null) _associazioniDelPiano(scheme, currentFloor),

          // Area Planimetria Interattiva
          Expanded(
            child: currentFloor == null || !currentFloor.hasMapImage
                ? _buildNessunaMappa(scheme, roomsFiltered)
                : Stack(
                    children: [
                      // Pianta vettoriale (o immagine originale) con le aule cliccabili
                      Positioned.fill(child: _buildPianta(scheme, currentFloor)),

                      // Solo "ricentra": lo zoom si fa con le dita, e altri
                      // tasti + / − si confonderebbero con quelli del piano.
                      Positioned(
                        right: 16,
                        bottom: 96,
                        child: Column(
                          children: [
                            FloatingActionButton.small(
                              heroTag: 'zoom_reset_edificio',
                              onPressed: _resetZoom,
                              tooltip: 'Reimposta vista',
                              child: const Icon(Icons.center_focus_strong),
                            ),
                          ],
                        ),
                      ),

                      // Legenda floating in alto a sinistra
                      Positioned(
                        left: 16,
                        top: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: scheme.outlineVariant),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black12,
                                blurRadius: 4,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _DotLegenda(color: Color(0xFF2E7D5B), label: 'Libera'),
                              SizedBox(width: 10),
                              _DotLegenda(color: AppColors.corallo, label: 'In corso'),
                            ],
                          ),
                        ),
                      ),

                      // Barra inferiore espandibile con lista rapida aule del piano
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: _buildElencoRapidoAule(
                          scheme,
                          roomsFiltered,
                          currentFloor.floorLabel,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  void _vaiAlPiano(int idx) {
    final floors = widget.building.floors;
    if (idx < 0 || idx >= floors.length || idx == _selectedFloorIndex) return;
    setState(() {
      _selectedFloorIndex = idx;
      _aulaSelezionata = null;
    });
    _caricaPiano();
  }

  Widget _selettorePiano(ColorScheme scheme, List<CampusFloorData> floors) {
    final idx = _selectedFloorIndex;
    final floor = floors[idx];
    final textTheme = Theme.of(context).textTheme;
    final n = floor.rooms.length;
    Widget tasto(IconData icona, String tooltip, int verso) {
      final attivo = idx + verso >= 0 && idx + verso < floors.length;
      return IconButton.filledTonal(
        onPressed: attivo ? () => _vaiAlPiano(idx + verso) : null,
        tooltip: tooltip,
        iconSize: 22,
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        icon: Icon(icona),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            tasto(Icons.remove, 'Piano sotto', -1),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _sceltaPiano(floors),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: SlideTransition(
                        position: Tween(
                          begin: const Offset(0, 0.25),
                          end: Offset.zero,
                        ).animate(anim),
                        child: child,
                      ),
                    ),
                    child: Column(
                      key: ValueKey(idx),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          floor.floorLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${n == 1 ? '1 aula' : '$n aule'} · ${idx + 1} di ${floors.length}',
                          style: textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            tasto(Icons.add, 'Piano sopra', 1),
          ],
        ),
      ),
    );
  }

  Future<void> _sceltaPiano(List<CampusFloorData> floors) async {
    final scelto = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            // Dall'alto verso il basso, come in un ascensore.
            for (var i = floors.length - 1; i >= 0; i--)
              ListTile(
                selected: i == _selectedFloorIndex,
                leading: Icon(
                  floors[i].hasMapImage ? Icons.layers_outlined : Icons.list_alt,
                ),
                title: Text(floors[i].floorLabel),
                trailing: Text(
                  floors[i].rooms.length == 1
                      ? '1 aula'
                      : '${floors[i].rooms.length} aule',
                ),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (scelto != null) _vaiAlPiano(scelto);
  }

  Widget _buildPianta(ColorScheme scheme, CampusFloorData floor) {
    if (_caricandoPiano) {
      return const Center(child: CircularProgressIndicator());
    }
    final piano = _piano;
    if (piano == null) return _buildPiantaImmagine(scheme, floor);

    final now = DateTime.now();
    final aule = [
      for (final pin in floor.rooms)
        if (pin.hasCoordinates)
          AulaSuPianta(
            pin: pin,
            libera: _trovaAula(pin).liberaOra(now),
            contorno: PlanimetrieRepository.instance.stanza(pin.id),
          ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final vista = constraints.biggest;
        if (_vistaAdattataA != vista) {
          // Prima apertura del piano o rotazione: pianta intera e centrata.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _vistaAdattataA != vista) {
              setState(() => _adattaVista(vista));
            }
          });
        }
        return InteractiveViewer(
          transformationController: _transCtrl,
          constrained: false,
          minScale: 0.05,
          maxScale: 4,
          boundaryMargin: const EdgeInsets.all(400),
          child: PlanimetriaVettoriale(
            piano: piano,
            aule: aule,
            selezionata: _aulaSelezionata,
            stanzeEvidenziate: [
              for (final a in _associazioni)
                if (a.mapId == floor.mapId && a.stanzaPoligono.isNotEmpty)
                  StanzaEvidenziata(
                    contorno: StanzaEvidenziata.daPunti(a.stanzaPoligono),
                    etichetta: a.nomeBreve,
                    colore: TipoPunto.associazione.colore,
                    onTap: () => _mostraAssociazioni([a], floor),
                  ),
            ],
            onTapAula: (pin) {
              setState(() => _aulaSelezionata = pin.id);
              _apriDettaglioAula(pin);
            },
          ),
        );
      },
    );
  }

  /// Ripiego per i piani non ricalcati: immagine EasyRoom e riquadri.
  Widget _buildPiantaImmagine(ColorScheme scheme, CampusFloorData floor) {
    return InteractiveViewer(
      transformationController: _transCtrl,
      minScale: 0.2,
      maxScale: 4.5,
      boundaryMargin: const EdgeInsets.all(300),
      child: Center(
        child: SizedBox(
          width: _mapWidth,
          height: _mapHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: Image.network(
                  floor.fullImageUrl,
                  fit: BoxFit.fill,
                  errorBuilder: (ctx, err, stack) => Container(
                    color: scheme.surfaceContainerHighest,
                    alignment: Alignment.center,
                    child: Text(
                      'Planimetria temporaneamente non disponibile.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ),
              ),
              for (final pin in floor.rooms)
                if (pin.hasCoordinates) _buildRoomPin(pin, scheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRoomPin(CampusRoomPin pin, ColorScheme scheme) {
    final aula = _trovaAula(pin);
    final now = DateTime.now();
    final bool isLibera = aula.liberaOra(now);
    final Color badgeColor =
        isLibera ? const Color(0xFF2E7D5B) : AppColors.corallo;

    // Blocco "stanza" centrato sulle coordinate (canvas 1653x1169), in stile
    // planimetria: rettangolo pieno colorato per disponibilità con l'etichetta.
    const double w = 116;
    const double h = 52;
    final double left = pin.coordX! - w / 2;
    final double top = pin.coordY! - h / 2;

    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        onTap: () => _apriDettaglioAula(pin),
        child: Container(
          width: w,
          height: h,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: badgeColor.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black38,
                blurRadius: 4,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Center(
            child: Text(
              pin.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                fontSize: 10.5,
                height: 1.05,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildElencoRapidoAule(
    ColorScheme scheme,
    List<CampusRoomPin> rooms,
    String floorName,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 8,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: ExpansionTile(
        initiallyExpanded: false,
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        leading: Icon(Icons.meeting_room_outlined, color: scheme.primary),
        title: Text(
          'Aule $floorName (${rooms.length})',
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        subtitle: const Text(
          'Tocca per orario, capienza e fasce libere',
          style: TextStyle(fontSize: 11),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText: 'Filtra aula per nome o codice...',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                suffixIcon: _filtroAula.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _filtroAula = '');
                        },
                      )
                    : null,
              ),
              onChanged: (v) => setState(() => _filtroAula = v.trim()),
            ),
          ),
          SizedBox(
            height: 180,
            child: rooms.isEmpty
                ? const Center(
                    child: Text('Nessuna aula trovata con questo filtro.'),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    itemCount: rooms.length,
                    itemBuilder: (context, idx) {
                      final r = rooms[idx];
                      final aula = _trovaAula(r);
                      final isLibera = aula.liberaOra(DateTime.now());
                      final color = isLibera
                          ? const Color(0xFF2E7D5B)
                          : AppColors.corallo;

                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 5,
                          backgroundColor: color,
                        ),
                        title: Text(
                          r.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          r.capacity.isNotEmpty
                              ? 'Capienza: ${r.capacity} posti'
                              : r.code,
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isLibera ? 'LIBERA' : 'IN CORSO',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: color,
                            ),
                          ),
                        ),
                        onTap: () => _apriDettaglioAula(r),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildNessunaMappa(ColorScheme scheme, List<CampusRoomPin> rooms) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.map_outlined, size: 48, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              'Nessuna planimetria grafica disponibile per questo piano.',
              style: Theme.of(context).textTheme.titleSmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Puoi consultare le aule dell\'edificio direttamente dall\'elenco:',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                itemCount: rooms.length,
                itemBuilder: (ctx, idx) {
                  final r = rooms[idx];
                  return Card(
                    child: ListTile(
                      title: Text(r.name),
                      subtitle: Text(r.code),
                      trailing: const AppArrow(),
                      onTap: () => _apriDettaglioAula(r),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DotLegenda extends StatelessWidget {
  const _DotLegenda({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
