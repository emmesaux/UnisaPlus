import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    registraPonteCieId()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// Ponte con l'app CieID per "Entra con CIE" app-to-app.
  ///
  /// Contratto ufficiale (italia/cieid-ios-sdk, CieIDWKWebViewController):
  /// all'URL dell'IdP intercettato si aggiunge `&sourceApp=<URL scheme
  /// dell'app>` e lo si apre con il prefisso `CIEID://`. A fine
  /// autenticazione CieID riapre questa app con `<scheme>://https//...`:
  /// il ritorno lo riceve app_links lato Dart, che ricarica l'URL nella WebView.
  private func registraPonteCieId() {
    guard let registrar = self.registrar(forPlugin: "UnisaPlusCieIdBridge") else { return }
    let canale = FlutterMethodChannel(
      name: "it.unisaplus.app/cieid",
      binaryMessenger: registrar.messenger()
    )
    canale.setMethodCallHandler { call, result in
      guard call.method == "open",
            let args = call.arguments as? [String: Any],
            let url = args["url"] as? String, !url.isEmpty else {
        result(FlutterMethodNotImplemented)
        return
      }
      let schema = Bundle.main.bundleIdentifier ?? "it.unisaplus.app"
      let separatore = url.contains("?") ? "&" : "?"
      let completo = "CIEID://" + url + separatore + "sourceApp=" + schema
      guard let destinazione = URL(string: completo) else {
        result(["status": "error", "code": 0])
        return
      }
      DispatchQueue.main.async {
        UIApplication.shared.open(destinazione, options: [:]) { aperto in
          result(["status": aperto ? "launched" : "not_installed"])
        }
      }
    }
  }
}
