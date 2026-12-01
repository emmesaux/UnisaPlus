import 'dart:async';
import 'dart:convert';
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../services/adisurc_service.dart';
import '../services/cieid_bridge.dart';

/// Login mensa ADiSURC. La pagina ufficiale è una SPA Vue: il suo HTML è
/// un template (`v-if=...`) che da solo mostra una pagina bianca. Per
/// questo si estraggono i link dei provider SPID/CIE dal contenuto e si
/// mostrano come pulsanti nativi; al tocco, la WebView apre l'SSO reale
/// del provider (pagina che si renderizza normalmente). A login completato
/// si legge la sessione dal sessionStorage, come fa l'app campus.
class AdisurcLoginScreen extends StatefulWidget {
  const AdisurcLoginScreen({super.key, required this.service, required this.onLoggedIn});

  final AdisurcService service;
  final ValueChanged<AdisurcLoginSession> onLoggedIn;

  @override
  State<AdisurcLoginScreen> createState() => _AdisurcLoginScreenState();
}

class _ProviderSpid {
  final String nome;
  final String url;
  _ProviderSpid(this.nome, this.url);
}

class _AdisurcLoginScreenState extends State<AdisurcLoginScreen> {
  static const _homeUrl =
      'https://adisurc-ol.dirittoallostudio.it/apps/V3.1/sol/public/index.php/load-page?p_code=Homepage&p_folder=homepage';

  WebViewController? _controller;
  List<_ProviderSpid> _providers = [];
  bool _loading = true;
  bool _mostraWebView = false;
  bool _completing = false;
  bool _checkingSession = false;
  String? _error;
  StreamSubscription<String>? _appLinksSub;

  @override
  void initState() {
    super.initState();
    _caricaProviders();
    // iOS: l'app CieID ci riapre con l'URL di prosecuzione del login CIE.
    _appLinksSub = AppLinks().stringLinkStream.listen((grezzo) {
      final ritorno = CieIdBridge.urlDiRitorno(grezzo);
      if (ritorno != null) _controller?.loadRequest(Uri.parse(ritorno));
    });
  }

  @override
  void dispose() {
    _appLinksSub?.cancel();
    super.dispose();
  }

  Future<void> _caricaProviders() async {
    try {
      final resp = await http.get(Uri.parse(_homeUrl)).timeout(const Duration(seconds: 12));
      final json = jsonDecode(resp.body);
      final content = (json is Map && json['data'] is Map) ? (json['data'] as Map)['content']?.toString() : null;
      if (content == null || content.isEmpty) throw Exception('contenuto assente');
      final providers = _estraiProviders(content);
      if (!mounted) return;
      setState(() {
        _providers = providers;
        _loading = false;
        if (providers.isEmpty) {
          _error = 'Nessun provider di accesso trovato. Riprova piu tardi.';
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Impossibile caricare l’accesso ADiSURC. Riprova.';
        });
      }
    }
  }

  /// Estrae i link SSO (cerbero) dei provider SPID/CIE dal contenuto HTML.
  List<_ProviderSpid> _estraiProviders(String html) {
    final out = <_ProviderSpid>[];
    final visti = <String>{};
    final re = RegExp(r'href="(https://cerbero\.dirittoallostudio\.it[^"]*?(?:initsso|sso)[^"]*)"', caseSensitive: false);
    for (final m in re.allMatches(html)) {
      final url = m.group(1)!.replaceAll('&amp;', '&');
      if (!visti.add(url)) continue;
      final idp = RegExp(r'IDP=([^"&]+)', caseSensitive: false).firstMatch(url)?.group(1) ?? '';
      out.add(_ProviderSpid(_nomeProvider(idp, url), url));
    }
    return out;
  }

  String _nomeProvider(String idp, String url) {
    final decoded = Uri.decodeComponent(idp);
    final i = decoded.toLowerCase();
    if (i.contains('cie') || url.toLowerCase().contains('/cie/')) {
      return 'CIE — Carta d’Identità Elettronica';
    }
    const nomi = {
      'aruba': 'Aruba ID',
      'poste': 'Poste ID',
      'infocert': 'InfoCert ID',
      'sielte': 'Sielte ID',
      'tim': 'TIM id',
      'namirial': 'Namirial ID',
      'spiditalia': 'SpidItalia',
      'lepida': 'Lepida ID',
      'teamsystem': 'TeamSystem ID',
      'intesa': 'Intesa ID',
      'ehealth': 'etnaHitech',
      'etnahitech': 'etnaHitech',
      'infocamere': 'InfoCamere ID',
    };
    for (final e in nomi.entries) {
      if (i.contains(e.key)) return e.value;
    }
    final cleaned = decoded
        .replaceAll(RegExp(r'^https?://'), '')
        .replaceAll(RegExp(r'/.*$'), '')
        .trim();
    return cleaned.isEmpty ? 'Accedi con SPID' : cleaned;
  }

  void _apriProvider(_ProviderSpid p) {
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) async {
            if (mounted) setState(() => _loading = false);
            await _readWebSession();
          },
          onNavigationRequest: _onNavigationRequest,
        ),
      )
      ..loadRequest(Uri.parse(p.url));
    setState(() => _mostraWebView = true);
  }

  /// - URL dell'IdP CIE da consegnare all'app CieID: va passato con il
  ///   ponte ufficiale e il risultato ricaricato in questa WebView, altrimenti
  ///   il login CIE resta fermo su "certifica il dispositivo" (vedi
  ///   [CieIdBridge]);
  /// - schemi personalizzati (alcuni provider SPID per la conferma via app):
  ///   una WebView non li apre da sola, si girano al sistema operativo.
  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    if (CieIdBridge.isUrlPerCieId(request.url)) {
      _avviaCieId(request.url);
      return NavigationDecision.prevent;
    }
    final uri = Uri.tryParse(request.url);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return NavigationDecision.navigate;
    }
    if (uri != null) _apriAppEsterna(uri);
    return NavigationDecision.prevent;
  }

  Future<void> _avviaCieId(String url) async {
    final esito = await CieIdBridge.apri(url);
    if (!mounted) return;
    switch (esito.stato) {
      case CieIdStato.completato:
        _controller?.loadRequest(Uri.parse(esito.url!));
      case CieIdStato.avviato:
        break; // iOS: il ritorno arriva come deep link.
      case CieIdStato.annullato:
        if (!esito.ripiego) _mostraMessaggio(esito.messaggio);
      case CieIdStato.nonInstallata:
        _mostraMessaggio(esito.messaggio, store: true);
      case CieIdStato.errore:
        _mostraMessaggio(esito.messaggio);
    }
  }

  void _mostraMessaggio(String? testo, {bool store = false}) {
    if (testo == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(testo),
          duration: const Duration(seconds: 6),
          action: store
              ? SnackBarAction(
                  label: 'Installa',
                  onPressed: () => launchUrl(
                    Uri.parse(CieIdBridge.urlStore),
                    mode: LaunchMode.externalApplication,
                  ),
                )
              : null,
        ),
      );
  }

  Future<void> _apriAppEsterna(Uri uri) async {
    try {
      final aperto = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!aperto && mounted) {
        setState(() => _error = 'App richiesta dal provider non disponibile.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'App richiesta dal provider non disponibile.');
      }
    }
  }

  Future<void> _readWebSession() async {
    if (_completing || _checkingSession || _controller == null) return;
    _checkingSession = true;
    try {
      final tokens = await _estraiTokenDallaPagina();
      final accessToken = tokens['accessToken'];
      final flag0 = tokens['p_flag0'];
      if (accessToken == null ||
          accessToken.isEmpty ||
          flag0 == null ||
          flag0.isEmpty) {
        _checkingSession = false;
        // La pagina coi token è intermedia e può comparire dopo un
        // redirect: si riprova finché la schermata resta aperta.
        if (mounted && !_completing) {
          Future<void>.delayed(
            const Duration(milliseconds: 800),
            _readWebSession,
          );
        }
        return;
      }
      _completing = true;
      if (mounted) setState(() => _loading = true);
      final session = await widget.service.completaLoginWeb(
        accessToken: accessToken,
        flag0: flag0,
        accessTokenSRM: tokens['accessTokenSRM'],
        sidSRM: tokens['sidSRM'],
      );
      if (mounted) widget.onLoggedIn(session);
    } catch (_) {
      _completing = false;
      _checkingSession = false;
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Login ADiSURC non riuscito. Riprova.';
        });
      }
    }
  }

  void _estraiSetItemDaHtml(String html, Map<String, String> mappa) {
    final patterns = [
      RegExp(
        r'''sessionStorage\.setItem\(\s*['"](.*?)['"]\s*,\s*"(.*?)"\s*\)''',
        dotAll: true,
      ),
      RegExp(
        r"""sessionStorage\.setItem\(\s*['"](.*?)['"]\s*,\s*'(.*?)'\s*\)""",
        dotAll: true,
      ),
    ];
    for (final p in patterns) {
      for (final m in p.allMatches(html)) {
        final k = m.group(1);
        final v = m.group(2);
        if (k != null && v != null && v.isNotEmpty) mappa[k] = v;
      }
    }
  }

  /// Estrae i token esattamente come fa Campus (`SelectSpidFragment`):
  /// 1) legge il `sessionStorage` vivo della WebView;
  /// 2) legge l'HTML della pagina e cerca `sessionStorage.setItem('...', '...')`;
  /// 3) se la WebView si trova sulla pagina intermedia SAML
  ///    `cerbero.dirittoallostudio.it/.../assertion/index.php`, intercetta
  ///    il `<form>` con `DATA` e `CHK` e invia la POST per ottenere i token.
  Future<Map<String, String>> _estraiTokenDallaPagina() async {
    final mappa = <String, String>{};

    // 1) sessionStorage vivo.
    try {
      final raw = await _controller!.runJavaScriptReturningResult('''
        (function() {
          var v = {};
          try { for (var i=0;i<sessionStorage.length;i++){var k=sessionStorage.key(i);v[k]=sessionStorage.getItem(k);} } catch(e){}
          return JSON.stringify(v);
        })()
      ''');
      var decoded = raw is String ? jsonDecode(raw) : null;
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is Map) {
        decoded.forEach((k, val) {
          if (val != null && val.toString().isNotEmpty) {
            mappa[k.toString()] = val.toString();
          }
        });
      }
    } catch (_) {}

    // 2) HTML della pagina → regex sulle setItem inline + eventuale form SAML DATA/CHK.
    try {
      final rawHtml = await _controller!.runJavaScriptReturningResult(
        'document.documentElement.outerHTML',
      );
      var html = rawHtml is String ? rawHtml : rawHtml.toString();
      if (html.startsWith('"')) {
        try {
          html = jsonDecode(html) as String;
        } catch (_) {}
      }
      _estraiSetItemDaHtml(html, mappa);

      // 3) Se siamo su assertion/index.php e non abbiamo ancora i token,
      // estraiamo action + DATA + CHK come fa SelectSpidFragment in Campus.
      final currentUrl = await _controller!.currentUrl() ?? '';
      if (mappa['accessToken'] == null &&
          currentUrl.contains('/assertion/index.php')) {
        final actionMatch = RegExp(
          r'<form[^>]*action=["\x27]([^"\x27]+)["\x27]',
          caseSensitive: false,
        ).firstMatch(html);
        final dataMatch = RegExp(
          r'name=["\x27]DATA["\x27][^>]*value=["\x27]([^"\x27]*)["\x27]',
          caseSensitive: false,
        ).firstMatch(html);
        final chkMatch = RegExp(
          r'name=["\x27]CHK["\x27][^>]*value=["\x27]([^"\x27]*)["\x27]',
          caseSensitive: false,
        ).firstMatch(html);
        final actionUrl = actionMatch?.group(1)?.replaceAll('&amp;', '&');
        final dataVal = dataMatch?.group(1);
        final chkVal = chkMatch?.group(1);
        if (actionUrl != null &&
            actionUrl.isNotEmpty &&
            dataVal != null &&
            chkVal != null) {
          final resp = await http
              .post(
                Uri.parse(actionUrl),
                headers: const {
                  'Content-Type': 'application/x-www-form-urlencoded',
                },
                body: {'DATA': dataVal, 'CHK': chkVal},
              )
              .timeout(const Duration(seconds: 12));
          if (resp.statusCode >= 200 && resp.statusCode < 300) {
            _estraiSetItemDaHtml(resp.body, mappa);
          }
        }
      }
    } catch (_) {}

    // Normalizza: trova le chiavi attese anche se con nome leggermente diverso.
    String? trova(List<String> candidati) {
      for (final c in candidati) {
        if (mappa[c] != null && mappa[c]!.isNotEmpty) return mappa[c];
      }
      for (final e in mappa.entries) {
        final key = e.key.toLowerCase();
        if (candidati.any((c) => key == c.toLowerCase()) &&
            e.value.isNotEmpty) {
          return e.value;
        }
      }
      return null;
    }

    final access = trova(['accessToken', 'access_token']);
    final flag = trova(['flag0', 'p_flag0']);
    final accessSrm = trova(['accessTokenSRM']);
    final sidSrm = trova(['sidSRM']);
    debugPrint('[ADISURC] url=${await _controller!.currentUrl()}');
    debugPrint(
      '[ADISURC] chiavi trovate=${mappa.keys.toList()} access=${access != null} flag=${flag != null}',
    );
    return {
      'accessToken': ?access,
      'p_flag0': ?flag,
      'accessTokenSRM': ?accessSrm,
      'sidSRM': ?sidSrm,
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Login mensa ADiSURC')),
      body: Stack(
        children: [
          if (_mostraWebView && _controller != null)
            WebViewWidget(controller: _controller!)
          else
            _pickerProviders(context),
          if (_loading)
            LinearProgressIndicator(color: scheme.secondary, backgroundColor: scheme.surfaceContainerHighest),
          if (_error != null && !_mostraWebView)
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!, style: TextStyle(color: scheme.error), textAlign: TextAlign.center),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pickerProviders(BuildContext context) {
    if (_loading && _providers.isEmpty) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Accedi al servizio mensa', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(
          'Scegli il tuo gestore di identità SPID o la CIE. L’accesso avviene sul sito ufficiale ADiSURC.',
          style: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        for (final p in _providers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _apriProvider(p),
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 24,
                        child: Icon(
                          p.nome.startsWith('CIE')
                              ? Icons.credit_card_outlined
                              : Icons.badge_outlined,
                          size: 18,
                          color: p.nome.startsWith('CIE')
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          p.nome,
                          style: textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
