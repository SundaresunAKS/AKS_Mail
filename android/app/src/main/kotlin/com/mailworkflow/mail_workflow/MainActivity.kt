package com.mailworkflow.mail_workflow

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Shares attachment files kept under files/mail_files with other apps. */
class MailFileProvider : FileProvider()

// A fragment activity is required by the biometric prompt (app lock).
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aksmail/files").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "openFile" -> {
                        val file = File(call.argument<String>("path")!!)
                        val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                        val intent = Intent(Intent.ACTION_VIEW)
                            .setDataAndType(uri, mimeOf(file.name, call.argument<String>("mime")))
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        startActivity(intent)
                        result.success(null)
                    }
                    "openUrl" -> {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.argument<String>("url")!!)))
                        result.success(null)
                    }
                    "saveToDownloads" -> {
                        val source = File(call.argument<String>("path")!!)
                        val name = call.argument<String>("name") ?: source.name
                        val mime = mimeOf(name, call.argument<String>("mime"))
                        Thread {
                            try {
                                val where = saveToDownloads(source, name, mime)
                                runOnUiThread { result.success(where) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("failed", e.message, null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            } catch (e: ActivityNotFoundException) {
                result.error("no_app", "No app on this phone can open this.", null)
            } catch (e: Exception) {
                result.error("failed", e.message, null)
            }
        }
    }

    private fun mimeOf(name: String, given: String?): String {
        if (!given.isNullOrBlank() && given != "application/octet-stream") return given
        val ext = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
    }

    /** Copies the file into the public Downloads folder. Returns where it went. */
    private fun saveToDownloads(source: File, name: String, mime: String): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                if (mime != "*/*") put(MediaStore.Downloads.MIME_TYPE, mime)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Could not create the file in Downloads")
            contentResolver.openOutputStream(uri)!!.use { out -> source.inputStream().use { it.copyTo(out) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return "Downloads"
        }
        // Android 9 and older: the app's own download folder needs no permission.
        val dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: throw IllegalStateException("No storage available")
        val target = File(dir, name)
        source.copyTo(target, overwrite = true)
        return target.path
    }
}
