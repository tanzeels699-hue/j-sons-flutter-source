package com.jandsons.enterprises

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity : FlutterActivity() {

    private val channelName = "com.jandsons.enterprises/pdf_downloads"
    private val permissionRequestCode = 7314

    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingFileName: String? = null
    private var pendingBytes: ByteArray? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        configureTailscaleChannel(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->

            when (call.method) {
                "savePdfToDownloads" -> {
                    val fileName = call.argument<String>("fileName")
                    val bytes = call.argument<ByteArray>("bytes")

                    if (fileName.isNullOrBlank() || bytes == null || bytes.isEmpty()) {
                        result.error("INVALID_ARGUMENT", "PDF filename or data is missing.", null)
                        return@setMethodCallHandler
                    }

                    savePdf(fileName, bytes, result)
                }

                "openPdfUri" -> {
                    val uriString = call.argument<String>("uri")

                    if (uriString.isNullOrBlank()) {
                        result.error("INVALID_URI", "PDF URI is missing.", null)
                        return@setMethodCallHandler
                    }

                    openPdf(uriString, result)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun configureTailscaleChannel(flutterEngine: FlutterEngine) {
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.jandsons.enterprises/tailscale"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> {
                    try {
                        result.success(
                            mapOf(
                                "installed" to com.jandsons.enterprises.tailscale.TailscaleAppDetector.isInstalled(this),
                                // Android package presence is not evidence that a VPN is connected.
                                "connectionStatus" to "unknown"
                            )
                        )
                    } catch (e: Exception) {
                        result.error(
                            "STATUS_FAILED",
                            e.message ?: "Unable to check Tailscale status.",
                            null
                        )
                    }
                }

                "openTailscale" -> {
                    try {
                        val launchIntent = packageManager.getLaunchIntentForPackage("com.tailscale.ipn")

                        if (launchIntent == null) {
                            result.error("APP_NOT_FOUND", "Tailscale cannot be opened.", null)
                        } else {
                            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(launchIntent)
                            result.success(true)
                        }
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.message ?: "Unable to open Tailscale.", null)
                    }
                }

                "requestConnect" -> {
                    try {
                        if (!com.jandsons.enterprises.tailscale.TailscaleAppDetector.isInstalled(this)) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        val connectIntent = Intent("com.tailscale.ipn.CONNECT_VPN")
                            .setPackage("com.tailscale.ipn")
                        sendBroadcast(connectIntent)
                        // This only indicates that the request was sent, not that VPN is connected.
                        result.success(true)
                    } catch (e: Exception) {
                        result.error(
                            "CONNECT_FAILED",
                            e.message ?: "Unable to request Tailscale connection.",
                            null
                        )
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun savePdf(
        fileName: String,
        bytes: ByteArray,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveUsingMediaStore(fileName, bytes, result)
            return
        }

        if (checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            == PackageManager.PERMISSION_GRANTED
        ) {
            saveLegacy(fileName, bytes, result)
            return
        }

        if (pendingSaveResult != null) {
            result.error("SAVE_BUSY", "Another PDF save is awaiting permission.", null)
            return
        }

        pendingSaveResult = result
        pendingFileName = fileName
        pendingBytes = bytes

        requestPermissions(
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            permissionRequestCode
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)

        if (requestCode != permissionRequestCode) return

        val result = pendingSaveResult ?: return
        val fileName = pendingFileName
        val bytes = pendingBytes

        pendingSaveResult = null
        pendingFileName = null
        pendingBytes = null

        if (grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED &&
            fileName != null &&
            bytes != null
        ) {
            saveLegacy(fileName, bytes, result)
        } else {
            result.error(
                "STORAGE_PERMISSION_DENIED",
                "Storage permission is required to save PDFs on Android 7–9.",
                null
            )
        }
    }

    private fun saveUsingMediaStore(
        fileName: String,
        bytes: ByteArray,
        result: MethodChannel.Result
    ) {
        val resolver = contentResolver
        var insertedUri: Uri? = null

        try {
            val safeName = uniqueDisplayName(fileName)

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/pdf")
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    Environment.DIRECTORY_DOWNLOADS
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            insertedUri = resolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IOException("Android could not create the Downloads entry.")

            resolver.openOutputStream(insertedUri, "w")?.use { output ->
                output.write(bytes)
                output.flush()
            } ?: throw IOException("Could not open the PDF output stream.")

            val completedValues = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }

            if (resolver.update(insertedUri, completedValues, null, null) == 0) {
                throw IOException("Android could not finish saving the PDF.")
            }

            result.success(
                mapOf(
                    "uri" to insertedUri.toString(),
                    "displayName" to safeName,
                    "location" to "Downloads/$safeName"
                )
            )
        } catch (e: Exception) {
            insertedUri?.let {
                try {
                    resolver.delete(it, null, null)
                } catch (_: Exception) {
                }
            }

            result.error("PDF_SAVE_FAILED", e.message ?: "Unable to save PDF.", null)
        }
    }

    private fun saveLegacy(
        fileName: String,
        bytes: ByteArray,
        result: MethodChannel.Result
    ) {
        var outputFile: File? = null

        try {
            val downloads = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )

            if (!downloads.exists() && !downloads.mkdirs()) {
                throw IOException("Could not create the Downloads folder.")
            }

            val safeName = uniqueLegacyFileName(downloads, fileName)
            outputFile = File(downloads, safeName)

            outputFile.writeBytes(bytes)

            result.success(
                mapOf(
                    "uri" to outputFile.absolutePath,
                    "displayName" to safeName,
                    "location" to "Downloads/$safeName"
                )
            )
        } catch (e: Exception) {
            outputFile?.let {
                if (it.exists()) it.delete()
            }

            result.error("PDF_SAVE_FAILED", e.message ?: "Unable to save PDF.", null)
        }
    }

    private fun uniqueDisplayName(fileName: String): String {
        val base = fileName.removeSuffix(".pdf")
        var candidate = "$base.pdf"
        var index = 1

        val projection = arrayOf(MediaStore.MediaColumns.DISPLAY_NAME)
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI

        while (true) {
            val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ?"
            val exists = contentResolver.query(
                collection,
                projection,
                selection,
                arrayOf(candidate),
                null
            )?.use { it.moveToFirst() } ?: false

            if (!exists) return candidate

            candidate = "$base ($index).pdf"
            index++
        }
    }

    private fun uniqueLegacyFileName(directory: File, fileName: String): String {
        val base = fileName.removeSuffix(".pdf")
        var candidate = "$base.pdf"
        var index = 1

        while (File(directory, candidate).exists()) {
            candidate = "$base ($index).pdf"
            index++
        }

        return candidate
    }

    private fun openPdf(uriString: String, result: MethodChannel.Result) {
        try {
            val uri: Uri
            val isLegacyFile = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q

            if (isLegacyFile) {
                val file = File(uriString)

                if (!file.isFile || !file.canRead()) {
                    result.error("PDF_NOT_FOUND", "The saved PDF no longer exists.", null)
                    return
                }

                uri = FileProvider.getUriForFile(
                    this,
                    "$packageName.fileprovider",
                    file
                )
            } else {
                uri = Uri.parse(uriString)

                if (uri.scheme != "content" ||
                    uri.authority.isNullOrBlank() ||
                    uri.path.isNullOrBlank()
                ) {
                    result.error("INVALID_URI", "The saved PDF URI is invalid.", null)
                    return
                }

                contentResolver.openFileDescriptor(uri, "r")?.use { }
                    ?: throw IOException("The saved PDF is no longer accessible.")
            }

            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/pdf")
                clipData = ClipData.newRawUri("PDF", uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            startActivity(intent)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.error(
                "NO_PDF_VIEWER",
                "No compatible application is available to open PDF files.",
                null
            )
        } catch (e: Exception) {
            result.error("PDF_OPEN_FAILED", e.message ?: "Unable to open PDF.", null)
        }
    }
}
