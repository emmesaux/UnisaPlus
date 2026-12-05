import 'dart:async';
import 'dart:io' show Platform;
import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../l10n/app_localizations.dart';
import '../services/auth_service.dart';
import '../services/cieid_bridge.dart';
import '../services/cineca_login_service.dart';
import '../theme/app_theme.dart';

/// Login CINECA (SPID, CIE, credenziali di Ateneo) in una WebView, come
/// l'app ufficiale.
///
/// Perché una WebView e non il browser di sistema:
/// - il rientro `unisa-prod://` va intercettato qui dentro: se arrivasse al
///   sistema operativo, sui telefoni con anche MyUniSalerno installata
///   Android chiederebbe con quale app aprirlo;
/// - "Entra con CIE" sullo smartphone richiede di consegnare un URL all'app
///   CieID e di ricaricare nella STESSA sessione l'URL che CieID restituisce
///   (vedi [CieIdBridge]): da un browser esterno non si può fare.
class SpidCieLoginScreen extends StatefulWidget {
  const SpidCieLoginScreen({
    super.key,
    required this.authService,
    required this.onLoggedIn,
  });

  final AuthService authService;
  final VoidCallback onLoggedIn;

  @override
  State<SpidCieLoginScreen> createState() => _SpidCieLoginScreenState();
}

class _SpidCieLoginScreenState extends State<SpidCieLoginScreen> {
  final _cineca = CinecaLoginService();
  WebViewController? _controller;
  String? _initialUrl;
  StreamSubscription<String>? _appLinksSub;
  bool _loading = true;
  bool _completando = false;
  String? _error;
  String? _avviso;
  bool _proponiStoreCieId = false;
  Timer? _bloccoTimer;

  @override
  void initState() {
    super.initState();
    _avvia();
    _ascoltaAppLinks();
  }

  /// Due tipi di link in ingresso mentre questo schermo è aperto:
  /// - iOS: CieID ci riapre con `it.unisaplus.app://https//...` → si ricarica
  ///   l'URL di prosecuzione nella WebView;
  /// - rientro CINECA arrivato dal sistema invece che dalla WebView.
  void _ascoltaAppLinks() {
    _appLinksSub = AppLinks().stringLinkStream.listen((grezzo) {
      final ritornoCieId = CieIdBridge.urlDiRitorno(grezzo);
      if (ritornoCieId != null) {
        _caricaRitornoCieId(ritornoCieId);
        return;
      }
      if (_cineca.isAppHandback(grezzo)) {
        _completaAccesso(grezzo);
      }
    });
  }

  @override
  void dispose() {
    _appLinksSub?.cancel();
    _bloccoTimer?.cancel();
    super.dispose();
  }

  Future<void> _avvia() async {
    _bloccoTimer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
      _avviso = null;
      _proponiStoreCieId = false;
      _completando = false;
    });
    try {
      final cookieManager = WebViewCookieManager();
      await cookieManager.clearCookies();
      final url = await _cineca.buildAuthorizeUrl();
      if (!mounted) return;
      _initialUrl = url;
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        // User agent da browser mobile della piattaforma reale: alcune
        // pagine degli identity provider rifiutano la WebView "nuda", ma
        // l'app non deve dichiararsi un sistema diverso da quello su cui
        // gira (su iPhone l'IdP CIE usa così il percorso iOS di CieID).
        ..setUserAgent(Platform.isIOS
            ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1'
            : 'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36')
        ..setNavigationDelegate(
          NavigationDelegate(
            onPageStarted: (_) {
              _bloccoTimer?.cancel();
              if (mounted) setState(() => _loading = true);
            },
            onPageFinished: (url) {
              if (mounted) setState(() => _loading = false);
              _sorvegliaPaginaNascosta(url);
            },
            // Certificato non valido: la connessione viene sempre chiusa
            // (mai proceed), e si spiega cosa è successo invece di lasciare
            // la pagina bianca.
            onSslAuthError: (errore) {
              errore.cancel();
              if (!mounted) return;
              _bloccoTimer?.cancel();
              setState(() {
                _loading = false;
                _avviso = null;
                _error =
                    'Il sito di accesso dell’ateneo non ha presentato un certificato di sicurezza valido. Riprova tra poco.';
              });
            },
            onWebResourceError: (error) {
              if (error.url != null &&
                  error.url!.contains('unisa.openid.cineca.it')) {
                if (_initialUrl != null) {
                  _controller?.loadRequest(Uri.parse(_initialUrl!));
                }
                return;
              }
              if (mounted && (error.isForMainFrame ?? false)) {
                setState(() {
                  _loading = false;
                  _error =
                      'Impossibile caricare la pagina di accesso (${error.description}). Riprova.';
                });
              }
            },
            onNavigationRequest: _onNavigationRequest,
          ),
        )
        ..loadRequest(Uri.parse(url));

      setState(() => _controller = controller);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Impossibile contattare il servizio di accesso dell’ateneo. Riprova.';
      });
    }
  }

  /// La pagina CINECA che smista verso l'accesso UNISA nasce invisibile
  /// (`body{display:none}`) e si inoltra da sola dopo pochi millisecondi.
  /// Se resta lì, l'utente vedrebbe solo bianco: dopo qualche secondo si
  /// mostra un errore con Riprova.
  void _sorvegliaPaginaNascosta(String url) {
    _bloccoTimer?.cancel();
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.host != 'unisa.idp.cineca.it' ||
        !uri.path.contains('/oidc/authorize')) {
      return;
    }
    _bloccoTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted || _completando || _error != null) return;
      setState(() {
        _loading = false;
        _avviso = null;
        _error =
            'La pagina di accesso dell’ateneo non risponde. Riprova.';
      });
    });
  }

  NavigationDecision _onNavigationRequest(NavigationRequest request) {
    final url = request.url;
    if (_cineca.isAppHandback(url)) {
      _completaAccesso(url);
      return NavigationDecision.prevent;
    }
    if (CieIdBridge.isUrlPerCieId(url)) {
      _avviaCieId(url);
      return NavigationDecision.prevent;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && _cineca.isTransientBounce(uri)) {
      if (_initialUrl != null) {
        _controller?.loadRequest(Uri.parse(_initialUrl!));
      }
      return NavigationDecision.prevent;
    }
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return NavigationDecision.navigate;
    }
    if (uri != null) _apriAppEsterna(uri);
    return NavigationDecision.prevent;
  }

  Future<void> _avviaCieId(String url) async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _avviso = 'Completa l’accesso nell’app CieID: tornerai qui in automatico.';
      _proponiStoreCieId = false;
    });
    final esito = await CieIdBridge.apri(url);
    if (!mounted) return;
    switch (esito.stato) {
      case CieIdStato.completato:
        _caricaRitornoCieId(esito.url!);
      case CieIdStato.avviato:
        // iOS: il ritorno arriva come deep link (vedi _ascoltaAppLinks).
        setState(() => _loading = false);
      case CieIdStato.annullato:
        if (esito.ripiego) {
          // Android, avvio tramite App Link: l'activity d'ingresso si chiude
          // subito, il ritorno vero può ancora arrivare.
          setState(() => _loading = false);
        } else {
          setState(() {
            _loading = false;
            _avviso = null;
            _error = esito.messaggio;
          });
        }
      case CieIdStato.nonInstallata:
        setState(() {
          _loading = false;
          _avviso = null;
          _error = esito.messaggio;
          _proponiStoreCieId = true;
        });
      case CieIdStato.errore:
        setState(() {
          _loading = false;
          _avviso = null;
          _error = esito.messaggio;
        });
    }
  }

  void _caricaRitornoCieId(String url) {
    debugPrint('[CIEID] ricarico nella WebView: $url');
    setState(() {
      _avviso = null;
      _loading = true;
    });
    _controller?.loadRequest(Uri.parse(url));
  }

  Future<void> _apriAppEsterna(Uri uri) async {
    try {
      final aperto = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!aperto && mounted) {
        setState(() => _error = 'App richiesta dal login non disponibile.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'App richiesta dal login non disponibile.');
      }
    }
  }

  Future<void> _completaAccesso(String url) async {
    // Un solo completamento per tentativo: lo stesso rientro può arrivare
    // sia dalla WebView sia come deep link.
    if (!mounted || _completando) return;
    _completando = true;
    setState(() {
      _loading = true;
      _avviso = null;
    });
    final header = _cineca.extractBasicAuthHeader(url);
    if (header == null) {
      _completando = false;
      setState(() {
        _loading = false;
        _error = 'Risposta di accesso non valida.';
      });
      return;
    }
    try {
      final profilo = await _cineca.fetchProfilo(header);
      await widget.authService.completaLoginCineca(profilo);
      if (mounted) widget.onLoggedIn();
    } catch (e) {
      debugPrint('[LOGIN] completamento fallito: $e');
      _completando = false;
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Accesso non riuscito. Riprova.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.loginWebTitle),
      ),
      body: Stack(
        children: [
          if (_controller != null)
            Positioned.fill(child: WebViewWidget(controller: _controller!)),
          if (_loading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                color: scheme.secondary,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
          if (_avviso != null && _error == null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: _Pannello(
                icona: Icons.phone_iphone,
                testo: _avviso!,
              ),
            ),
          if (_error != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 24,
              child: _Pannello(
                icona: Icons.error_outline,
                testo: _error!,
                azioni: [
                  if (_proponiStoreCieId)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.pietra,
                        side: BorderSide(color: AppColors.pietra.withValues(alpha: 0.5)),
                      ),
                      onPressed: () => launchUrl(
                        Uri.parse(CieIdBridge.urlStore),
                        mode: LaunchMode.externalApplication,
                      ),
                      child: const Text('Installa CieID'),
                    ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.zolfo,
                      foregroundColor: AppColors.inchiostro,
                    ),
                    onPressed: _avvia,
                    child: const Text('Riprova'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Pannello extends StatelessWidget {
  const _Pannello({required this.icona, required this.testo, this.azioni = const []});
  final IconData icona;
  final String testo;
  final List<Widget> azioni;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.inchiostro,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icona, color: AppColors.zolfo, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(testo, style: TextStyle(color: AppColors.pietra)),
                ),
              ],
            ),
            if (azioni.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < azioni.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(child: azioni[i]),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
