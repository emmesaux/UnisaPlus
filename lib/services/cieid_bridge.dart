import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Esito dell'apertura dell'app CieID dal flusso "Entra con CIE".
enum CieIdStato {
  /// Android: CieID ha restituito l'URL da ricaricare nella WebView.
  completato,

  /// iOS: CieID è stata aperta; il ritorno arriverà come deep link.
  avviato,

  /// App CieID non installata.
  nonInstallata,

  /// L'utente ha chiuso CieID senza completare.
  annullato,

  /// CieID ha restituito un errore.
  errore,
}

class CieIdEsito {
  const CieIdEsito(this.stato, {this.url, this.messaggio, this.ripiego = false});
  final CieIdStato stato;

  /// URL da ricaricare nella WebView (solo con [CieIdStato.completato]).
  final String? url;
  final String? messaggio;

  /// Android: avvio passato dall'App Link invece che da BaseActivity; un
  /// "annullato" in questo caso non è definitivo (il ritorno può arrivare
  /// come deep link).
  final bool ripiego;
}

/// Flusso app-to-app di "Entra con CIE", secondo gli SDK ufficiali
/// (github.com/italia/cieid-android-sdk e cieid-ios-sdk).
///
/// L'IdP CIE, su smartphone, porta la WebView su un URL che va consegnato
/// all'app CieID invece di essere aperto: se lo apre il browser, CieID
/// autentica ma non sa a chi restituire il risultato, e il login resta
/// fermo sulla pagina "certifica il tuo dispositivo nell'App CieID".
/// Qui lo si intercetta, lo si passa a CieID e si ricarica nella stessa
/// WebView l'URL di prosecuzione che CieID restituisce.
class CieIdBridge {
  CieIdBridge._();

  static const _canale = MethodChannel('it.unisaplus.app/cieid');

  /// URL dello store da proporre se CieID non è installata.
  static String get urlStore => Platform.isIOS
      ? 'https://apps.apple.com/it/app/cieid/id1504644677'
      : 'https://play.google.com/store/apps/details?id=it.ipzs.cieid';

  /// True se l'URL è quello da consegnare all'app CieID.
  ///
  /// - `/idp/login/app` su `ios.idserver` / `ios.oidc.idserver`: è l'App
  ///   Link che CieID registra (verificato sul dispositivo, CieID 1.7.29) e
  ///   l'URL effettivamente raggiunto nel login UNISA;
  /// - `OpenApp` e `nextUrl`: i marcatori usati dagli SDK ufficiali.
  static bool isUrlPerCieId(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    if (!host.endsWith('idserver.servizicie.interno.gov.it')) return false;
    if (uri.path.toLowerCase() == '/idp/login/app') return true;
    if (url.contains('OpenApp')) return true;
    if (host.startsWith('ios.') && url.contains('nextUrl')) return true;
    return false;
  }

  /// Momento in cui l'app ha passato la richiesta a CieID: un ritorno è
  /// accettato solo se arriva entro [_finestraRitorno] da qui, una volta.
  static DateTime? _richiestaAperta;
  static const _finestraRitorno = Duration(minutes: 10);

  /// True se [url] è una pagina di prosecuzione dell'IdP CIE ufficiale:
  /// solo https e solo host `idserver.servizicie.interno.gov.it` (o suoi
  /// sottodomini, es. `ios.`). Qualsiasi altro indirizzo viene rifiutato,
  /// così un link esterno non può caricare una pagina estranea dentro la
  /// finestra di login.
  static bool _isRitornoAmmesso(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.hasPort && uri.port != 443) {
      return false;
    }
    final host = uri.host.toLowerCase();
    const base = 'idserver.servizicie.interno.gov.it';
    return host == base || host.endsWith('.$base');
  }

  /// Consuma la richiesta in attesa: true solo se ce n'era una ancora valida.
  static bool _consumaRichiesta() {
    final aperta = _richiestaAperta;
    _richiestaAperta = null;
    return aperta != null &&
        DateTime.now().difference(aperta) <= _finestraRitorno;
  }

  /// Consegna [url] all'app CieID.
  static Future<CieIdEsito> apri(String url) async {
    _richiestaAperta = DateTime.now();
    try {
      final res = await _canale.invokeMapMethod<String, dynamic>('open', {
        'url': url,
      });
      final stato = res?['status']?.toString();
      debugPrint('[CIEID] esito apertura: $res');
      switch (stato) {
        case 'ok':
          final ritorno = res?['url']?.toString();
          if (ritorno != null && _isRitornoAmmesso(ritorno) && _consumaRichiesta()) {
            return CieIdEsito(CieIdStato.completato, url: ritorno);
          }
          _richiestaAperta = null;
          return const CieIdEsito(CieIdStato.errore,
              messaggio: 'CieID non ha restituito la pagina di prosecuzione.');
        case 'launched':
          return const CieIdEsito(CieIdStato.avviato);
        case 'not_installed':
          return const CieIdEsito(CieIdStato.nonInstallata,
              messaggio:
                  'Per accedere con la CIE da questo telefono serve l\'app CieID.');
        case 'canceled':
          return CieIdEsito(CieIdStato.annullato,
              ripiego: res?['fallback'] == true,
              messaggio: 'Accesso con CieID annullato.');
        default:
          final codice = (res?['code'] as num?)?.toInt() ?? 0;
          return CieIdEsito(CieIdStato.errore, messaggio: _messaggioErrore(codice));
      }
    } on PlatformException catch (e) {
      debugPrint('[CIEID] errore piattaforma: $e');
      return const CieIdEsito(CieIdStato.errore,
          messaggio: 'Impossibile aprire l\'app CieID.');
    } on MissingPluginException {
      return const CieIdEsito(CieIdStato.errore,
          messaggio: 'Accesso con CieID non supportato su questo dispositivo.');
    }
  }

  /// iOS: dal deep link con cui CieID riapre l'app
  /// (`it.unisaplus.app://https//...`) ricava l'URL https da ricaricare nella
  /// WebView, come fa la SceneDelegate dell'SDK ufficiale. Null se il link
  /// non è un ritorno da CieID, se nessuna richiesta a CieID è in attesa o
  /// se punta fuori dall'IdP CIE ufficiale.
  static String? urlDiRitorno(String grezzo) {
    if (!grezzo.toLowerCase().startsWith('it.unisaplus.app:')) return null;
    final s = grezzo.replaceFirst('https//', 'https://');
    final i = s.indexOf('https://');
    if (i < 0) return null;
    final url = s.substring(i);
    if (!_isRitornoAmmesso(url)) {
      debugPrint('[CIEID] ritorno rifiutato: host non ammesso');
      return null;
    }
    if (!_consumaRichiesta()) {
      debugPrint('[CIEID] ritorno rifiutato: nessuna richiesta CieID in attesa');
      return null;
    }
    return url;
  }

  /// Codici `ERROR` restituiti da CieID (RedirectionError dell'SDK Android).
  static String _messaggioErrore(int codice) {
    switch (codice) {
      case 1:
        return 'La tua CIE non è ancora registrata nell\'app CieID: aprila e '
            'completa la registrazione, poi riprova.';
      case 2:
        return 'Autenticazione CIE non riuscita. Riprova.';
      case 3:
        return 'Il telefono non ha un blocco schermo sicuro: CieID lo '
            'richiede per autenticarti.';
      default:
        return 'Errore dell\'app CieID. Riprova.';
    }
  }
}
