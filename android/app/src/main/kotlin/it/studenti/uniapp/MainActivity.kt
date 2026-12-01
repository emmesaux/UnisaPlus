package it.studenti.uniapp

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Ponte con l'app CieID per il flusso "Entra con CIE" app-to-app.
 *
 * Contratto ufficiale (italia/cieid-android-sdk, RedirectionActivity):
 * la WebView intercetta l'URL dell'IdP CIE, lo passa a
 * `it.ipzs.cieid.BaseActivity` con `startActivityForResult`; a fine
 * autenticazione CieID restituisce l'extra `URL` da ricaricare nella stessa
 * WebView (così la sessione del login prosegue), oppure l'extra `ERROR`.
 * Lanciata dal browser invece, CieID non ha un chiamante a cui restituire il
 * risultato e il login resta fermo sulla pagina "certifica il dispositivo".
 */
class MainActivity : FlutterActivity() {

    private var risultatoInAttesa: MethodChannel.Result? = null
    private var avvioDiRipiego = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CANALE)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "open" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.error("ARG", "url mancante", null)
                        } else {
                            apriCieId(url, result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun apriCieId(url: String, result: MethodChannel.Result) {
        // Una sola richiesta alla volta: se ne resta una appesa la chiudiamo.
        risultatoInAttesa?.success(mapOf("status" to "canceled"))
        risultatoInAttesa = result
        val uri = Uri.parse(url)
        try {
            val intent = Intent(Intent.ACTION_VIEW, uri)
                .setClassName(PACCHETTO_CIEID, CLASSE_CIEID)
            avvioDiRipiego = false
            startActivityForResult(intent, RICHIESTA_CIEID)
        } catch (e: ActivityNotFoundException) {
            risultatoInAttesa = null
            result.success(mapOf("status" to "not_installed"))
        } catch (e: SecurityException) {
            // BaseActivity non avviabile direttamente su questa versione di
            // CieID: si passa dall'App Link registrato dal pacchetto.
            try {
                val intent = Intent(Intent.ACTION_VIEW, uri).setPackage(PACCHETTO_CIEID)
                avvioDiRipiego = true
                startActivityForResult(intent, RICHIESTA_CIEID)
            } catch (e2: ActivityNotFoundException) {
                risultatoInAttesa = null
                result.success(mapOf("status" to "not_installed"))
            }
        }
    }

    @Deprecated("Necessario per ricevere il risultato da CieID")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != RICHIESTA_CIEID) return
        val result = risultatoInAttesa ?: return
        risultatoInAttesa = null
        val esito: Map<String, Any?> = when (resultCode) {
            Activity.RESULT_OK -> {
                val url = data?.getStringExtra("URL")
                if (!url.isNullOrBlank()) {
                    mapOf("status" to "ok", "url" to url)
                } else {
                    mapOf("status" to "error", "code" to (data?.getIntExtra("ERROR", 0) ?: 0))
                }
            }
            Activity.RESULT_CANCELED -> mapOf(
                "status" to "canceled",
                // Con l'avvio di ripiego l'activity di ingresso può chiudersi
                // subito: il ritorno vero arriverà come deep link.
                "fallback" to avvioDiRipiego,
            )
            else -> mapOf("status" to "error", "code" to 0)
        }
        result.success(esito)
    }

    companion object {
        private const val CANALE = "it.unisaplus.app/cieid"
        private const val PACCHETTO_CIEID = "it.ipzs.cieid"
        private const val CLASSE_CIEID = "it.ipzs.cieid.BaseActivity"
        private const val RICHIESTA_CIEID = 4207
    }
}
