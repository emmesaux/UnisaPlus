import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_localizations.dart';
import '../services/auth_service.dart';
import '../services/settings_service.dart';
import '../theme/app_theme.dart';
import 'agenda_esami_screen.dart';
import 'bacheca_esiti_screen.dart';
import 'libretto_screen.dart';
import 'mappa_reale_screen.dart';
import 'mensa_screen.dart';
import 'messaggi_screen.dart';
import 'piano_studi_screen.dart';
import 'selezione_corso_screen.dart';
import 'servizi_utili_screen.dart';
import 'tasse_screen.dart';

/// Raccoglie le funzioni di carriera, campus e servizi in un'unica
/// voce di navigazione strutturata per sezioni.
class AltroScreen extends StatelessWidget {
  const AltroScreen({super.key, required this.authService});
  final AuthService authService;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final en = l10n.isEnglish;
    void go(Widget page) => Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => page));
    Scaffold sc(String titolo, Widget body) =>
        Scaffold(appBar: AppBar(title: Text(titolo)), body: body);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
      children: [
        _SezioneHeader(titolo: l10n.secCarriera),
        const SizedBox(height: 8),
        _TileGrid(tiles: [
          _TileData(Icons.auto_stories_outlined, 'Libretto', AppColors.mare,
              () => go(sc(l10n.librettoAppBar,
                  LibrettoScreen(authService: authService)))),
          _TileData(Icons.account_tree_outlined, en ? 'Study plan' : 'Piano studi',
              const Color(0xFF2E5EAA),
              () => go(PianoStudiScreen(authService: authService))),
          _TileData(Icons.fact_check_outlined, en ? 'Results' : 'Esiti',
              AppColors.smeraldo,
              () => go(sc(l10n.bachecaEsitiTitolo,
                  BachecaEsitiScreen(authService: authService)))),
          _TileData(Icons.menu_book_outlined, en ? 'Exams' : 'Esami',
              AppColors.corallo,
              () => go(sc(l10n.agendaEsamiTitolo,
                  AgendaEsamiScreen(authService: authService)))),
          _TileData(Icons.account_balance_wallet_outlined, en ? 'Fees' : 'Tasse',
              AppColors.mareChiaro,
              () => go(sc(l10n.tasseAppBar,
                  TasseScreen(authService: authService)))),
        ]),
        const SizedBox(height: 24),
        _SezioneHeader(titolo: l10n.secCampus),
        const SizedBox(height: 8),
        _TileGrid(tiles: [
          _TileData(Icons.map_outlined, en ? 'Map' : 'Mappa', AppColors.arancio,
              () => go(MappaRealeScreen(api: authService.api))),
          _TileData(Icons.hub_outlined, en ? 'Services' : 'Servizi',
              const Color(0xFF7B5EA7), () => go(const ServiziUtiliScreen())),
          _TileData(Icons.restaurant_outlined, en ? 'Canteen' : 'Mensa',
              AppColors.corallo,
              () => go(sc(l10n.mensaTitolo, MensaScreen(authService: authService)))),
          _TileData(Icons.mail_outline, en ? 'Messages' : 'Messaggi',
              const Color(0xFF158A8A),
              () => go(sc(l10n.messaggiTitolo,
                  MessaggiScreen(authService: authService)))),
        ]),
        const SizedBox(height: 24),

        // --- SEZIONE: IMPOSTAZIONI ---
        _SezioneHeader(titolo: l10n.secImpostazioni),
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: Listenable.merge(
              [authService.preferenzeCorso, SettingsService.instance]),
          builder: (context, _) {
            final pref = authService.preferenzeCorso.value;
            final mode = SettingsService.instance.themeMode;
            final themeLabel = mode == ThemeMode.light
                ? l10n.temaSubChiaro
                : mode == ThemeMode.dark
                    ? l10n.temaSubScuro
                    : l10n.temaSubSistema;
            final loc = SettingsService.instance.locale;
            final langLabel = loc == null
                ? l10n.linguaSubSistema
                : loc.languageCode == 'en'
                    ? 'English'
                    : 'Italiano';
            return _TileGrid(tiles: [
              _TileData(Icons.school_outlined, en ? 'Course' : 'Corso',
                  AppColors.mare,
                  () => go(SelezioneCorsoScreen(authService: authService)),
                  subtitle: pref == null ? l10n.corsoAnnoNonImpostato : pref.annoLabel),
              _TileData(Icons.palette_outlined, en ? 'Theme' : 'Tema',
                  const Color(0xFF7B5EA7), () => _mostraSelettoreTema(context),
                  subtitle: themeLabel),
              _TileData(Icons.language_outlined, en ? 'Language' : 'Lingua',
                  const Color(0xFF158A8A), () => _mostraSelettoreLingua(context),
                  subtitle: langLabel),
              _TileData(Icons.info_outline, en ? 'Info' : 'Informazioni',
                  const Color(0xFF5E6676), () => _mostraInfo(context),
                  subtitle: en ? 'Unofficial app' : 'App non ufficiale'),
            ]);
          },
        )
      ],
    );
  }

  void _mostraInfo(BuildContext context) {
    final en = context.l10n.isEnglish;
    Future<void> apri(String url) async {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(en ? 'About Unisa Plus' : 'Informazioni su Unisa Plus'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                en
                    ? 'Unisa Plus is an independent, unofficial app made by students, for '
                        'students. It is not developed, endorsed by, or affiliated with the '
                        'University of Salerno (UNISA), ADiSURC or CINECA. All names, '
                        'trademarks and data belong to their respective owners. The app '
                        'only accesses the official university services on your behalf, '
                        'with your own login.'
                    : 'Unisa Plus è un\'app indipendente e non ufficiale, fatta da studenti '
                        'per studenti. Non è sviluppata, approvata o affiliata all\'Università '
                        'degli Studi di Salerno (UNISA), ad ADiSURC o a CINECA. Nomi, marchi e '
                        'dati appartengono ai rispettivi proprietari. L\'app accede ai servizi '
                        'ufficiali dell\'ateneo solo per tuo conto, con il tuo accesso.',
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Text('Versione 1.2.7',
                  style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => apri('https://github.com/emmesaux/UnisaPlus'),
                icon: const Icon(Icons.code, size: 18),
                label: Text(en ? 'Source code on GitHub' : 'Codice sorgente su GitHub'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
              ),
              TextButton.icon(
                onPressed: () =>
                    apri('https://emmesaux.github.io/UnisaPlus/privacy.html'),
                icon: const Icon(Icons.privacy_tip_outlined, size: 18),
                label: Text(en ? 'Privacy Policy' : 'Informativa privacy'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(en ? 'Close' : 'Chiudi'),
          ),
        ],
      ),
    );
  }

  void _mostraSelettoreTema(BuildContext context) {
    final l10n = context.l10n;
    final current = SettingsService.instance.themeMode;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  l10n.temaDialogTitle,
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              RadioListTile<ThemeMode>(
                secondary: const Icon(Icons.brightness_auto_outlined),
                title: Text(l10n.temaOpzioneSistema),
                subtitle: Text(l10n.temaSubSistema),
                value: ThemeMode.system,
                groupValue: current,
                onChanged: (mode) {
                  if (mode != null) {
                    SettingsService.instance.setThemeMode(mode);
                  }
                  Navigator.of(sheetContext).pop();
                },
              ),
              RadioListTile<ThemeMode>(
                secondary: const Icon(Icons.light_mode_outlined),
                title: Text(l10n.temaOpzioneChiaro),
                subtitle: Text(l10n.temaSubChiaro),
                value: ThemeMode.light,
                groupValue: current,
                onChanged: (mode) {
                  if (mode != null) {
                    SettingsService.instance.setThemeMode(mode);
                  }
                  Navigator.of(sheetContext).pop();
                },
              ),
              RadioListTile<ThemeMode>(
                secondary: const Icon(Icons.dark_mode_outlined),
                title: Text(l10n.temaOpzioneScuro),
                subtitle: Text(l10n.temaSubScuro),
                value: ThemeMode.dark,
                groupValue: current,
                onChanged: (mode) {
                  if (mode != null) {
                    SettingsService.instance.setThemeMode(mode);
                  }
                  Navigator.of(sheetContext).pop();
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }

  void _mostraSelettoreLingua(BuildContext context) {
    final l10n = context.l10n;
    final current = SettingsService.instance.locale;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  l10n.linguaDialogTitle,
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              RadioListTile<String>(
                secondary: const Icon(Icons.phonelink_setup_outlined),
                title: Text(l10n.linguaOpzioneSistema),
                subtitle: Text(l10n.linguaSubSistema),
                value: 'system',
                groupValue: current == null ? 'system' : current.languageCode,
                onChanged: (_) {
                  SettingsService.instance.setLocale(null);
                  Navigator.of(sheetContext).pop();
                },
              ),
              RadioListTile<String>(
                secondary: Text('IT', style: AppTheme.codice(size: 13)),
                title: const Text('Italiano'),
                value: 'it',
                groupValue: current == null ? 'system' : current.languageCode,
                onChanged: (_) {
                  SettingsService.instance.setLocale(const Locale('it'));
                  Navigator.of(sheetContext).pop();
                },
              ),
              RadioListTile<String>(
                secondary: Text('EN', style: AppTheme.codice(size: 13)),
                title: const Text('English'),
                value: 'en',
                groupValue: current == null ? 'system' : current.languageCode,
                onChanged: (_) {
                  SettingsService.instance.setLocale(const Locale('en'));
                  Navigator.of(sheetContext).pop();
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }
}

class _SezioneHeader extends StatelessWidget {
  const _SezioneHeader({required this.titolo});
  final String titolo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        titolo,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _TileData {
  const _TileData(this.icon, this.label, this.colore, this.onTap,
      {this.subtitle});
  final IconData icon;
  final String label;
  final Color colore;
  final VoidCallback onTap;
  final String? subtitle;
}

/// Griglia di quadretti (3 per riga) tramite Wrap: l'ultima riga incompleta
/// non lascia celle vuote, niente spazi inutili.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});
  final List<_TileData> tiles;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        const spacing = 12.0;
        final w = (c.maxWidth - spacing * 2) / 3;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final t in tiles) SizedBox(width: w, child: _Tile(data: t)),
          ],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.data});
  final _TileData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Schiarisce i toni scuri su tema dark per mantenere il contrasto >= 4.5:1.
    final accent = isDark && data.colore.computeLuminance() < 0.25
        ? Color.lerp(data.colore, Colors.white, 0.36)!
        : data.colore;

    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: data.onTap,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: scheme.outlineVariant),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(data.icon, color: accent, size: 20),
              ),
              const SizedBox(height: 8),
              Text(
                data.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context)
                    .textTheme
                    .labelMedium
                    ?.copyWith(fontWeight: FontWeight.w500),
              ),
              if (data.subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  data.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 11,
                      ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
