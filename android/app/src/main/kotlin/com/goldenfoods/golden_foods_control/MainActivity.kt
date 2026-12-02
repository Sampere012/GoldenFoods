package com.goldenfoods.golden_foods_control

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL =
            "com.goldenfoods.golden_foods_control/incoming_backup"
        private const val MAX_BYTES = 60L * 1024L * 1024L
        private var pendingBackupPath: String? = null
        private var channel: MethodChannel? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                // El lado Dart consume la ruta; aquí se limpia para no
                // restaurar dos veces la misma copia.
                "takePendingIncomingBackup" -> {
                    result.success(pendingBackupPath)
                    pendingBackupPath = null
                }
                else -> result.notImplemented()
            }
        }
        // Arranque en frío: el ACTION_VIEW viene en el intent de creación.
        captureIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Con launchMode="singleTop", si la app ya estaba abierta el archivo
        // llega por aquí en lugar de por configureFlutterEngine.
        captureIntent(intent)
    }

    private fun captureIntent(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        val uri = intent.data ?: return
        val path = copyToCache(uri) ?: return
        pendingBackupPath = path
        // Sólo avisamos: Dart recuperará la ruta con takePendingIncomingBackup
        // para que el evento no se pierda si aún no hay handler registrado.
        channel?.invokeMethod("onIncomingBackupReceived", null)
    }

    /** Copia el contenido (content:// o file://) a la caché de la app: el
     * preflight de SQLite necesita una ruta real del sistema de archivos. */
    private fun copyToCache(uri: Uri): String? {
        val target = File(cacheDir, "incoming_backup.db")
        return try {
            val input = when (uri.scheme) {
                "content" -> contentResolver.openInputStream(uri)
                "file" -> uri.path?.let { File(it).inputStream() }
                else -> null
            } ?: return null
            var total = 0L
            input.use { source ->
                FileOutputStream(target, false).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = source.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > MAX_BYTES) {
                            target.delete()
                            return null
                        }
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }
            if (total == 0L) {
                target.delete()
                null
            } else {
                target.absolutePath
            }
        } catch (_: Exception) {
            target.delete()
            null
        }
    }
}
