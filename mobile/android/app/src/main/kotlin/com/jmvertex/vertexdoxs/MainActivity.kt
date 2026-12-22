package com.jmvertex.vertexdoxs

import android.content.ContentResolver
import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.UUID

class MainActivity : FlutterFragmentActivity() {
    private val storageChannelName = "com.jmvertex.vertexdoxs/device_storage"
    private val pdfMethodChannelName = "com.jmvertex.vertexdoxs/external_pdf_intent"
    private val pdfEventChannelName = "com.jmvertex.vertexdoxs/external_pdf_intent_events"
    private val downloadsChannelName = "com.jmvertex.vertexdoxs/downloads"

    private var pdfEventSink: EventChannel.EventSink? = null
    private var pendingInitialPdf: Map<String, Any?>? = null
    private var lastHandledKey: String? = null
    private var lastHandledTimestamp: Long = 0L

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractPdfFromIntent(intent)?.let { payload ->
            pendingInitialPdf = payload
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractPdfFromIntent(intent)?.let { payload ->
            val sink = pdfEventSink
            if (sink != null) {
                sink.success(payload)
            } else {
                pendingInitialPdf = payload
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Existing device storage channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, storageChannelName)
            .setMethodCallHandler { call, result ->
                if (call.method == "getDeviceStorage") {
                    try {
                        val dataDir = Environment.getDataDirectory()
                        val stat = StatFs(dataDir.path)
                        val totalBytes = stat.totalBytes
                        val availableBytes = stat.availableBytes
                        val usedBytes = totalBytes - availableBytes

                        val data = mapOf(
                            "totalBytes" to totalBytes,
                            "availableBytes" to availableBytes,
                            "usedBytes" to usedBytes
                        )
                        result.success(data)
                    } catch (e: Exception) {
                        result.error("STORAGE_ERROR", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        // External PDF intent method channel (cold start + cleanup)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pdfMethodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialExternalPdf" -> {
                        val initial = pendingInitialPdf
                        pendingInitialPdf = null
                        result.success(initial)
                    }
                    "clearTempExternalPdfs" -> {
                        try {
                            val dir = File(cacheDir, "external_pdfs")
                            if (dir.exists()) {
                                dir.listFiles()?.forEach { it.delete() }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Downloads bridge: saves generated documents into the public Downloads
        // folder using MediaStore (Android 10+) or legacy file access (7–9).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, downloadsChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val path = call.argument<String>("path")
                        val fileName = call.argument<String>("fileName")
                        val mimeType = call.argument<String>("mimeType")
                            ?: "application/octet-stream"
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "Missing source path.", null)
                            return@setMethodCallHandler
                        }
                        val source = File(path)
                        if (!source.exists() || !source.isFile) {
                            result.error(
                                "NOT_FOUND",
                                "Source file does not exist: $path",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        try {
                            result.success(saveToDownloads(source, fileName, mimeType))
                        } catch (e: Exception) {
                            result.error(
                                "SAVE_FAILED",
                                e.message ?: "Unable to save file to Downloads.",
                                null
                            )
                        }
                    }
                    "openDownloadedFile" -> {
                        val uriStr = call.argument<String>("uri")
                        val mimeType = call.argument<String>("mimeType") ?: "*/*"
                        if (uriStr.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            val parsed = Uri.parse(uriStr)
                            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(parsed, mimeType)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(viewIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // External PDF intent event channel (warm start stream)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, pdfEventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    pdfEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    pdfEventSink = null
                }
            })
    }

    private fun saveToDownloads(
        source: File,
        requestedName: String?,
        mimeType: String
    ): Map<String, Any?> {
        val safeName = sanitizeDownloadName(requestedName ?: source.name)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveWithMediaStore(source, safeName, mimeType)
        } else {
            saveWithLegacyStorage(source, safeName, mimeType)
        }
    }

    /** Android 10+: scoped-storage safe save through MediaStore.Downloads. */
    private fun saveWithMediaStore(
        source: File,
        safeName: String,
        mimeType: String
    ): Map<String, Any?> {
        val resolver = contentResolver
        val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
        val displayName = uniqueMediaStoreName(resolver, safeName)

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val uri = resolver.insert(collection, values)
            ?: throw IOException("Unable to create a Downloads entry.")

        try {
            resolver.openOutputStream(uri)?.use { output ->
                source.inputStream().use { input ->
                    input.copyTo(output, 64 * 1024)
                }
            } ?: throw IOException("Unable to open the Downloads output stream.")

            val publish = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, publish, null, null)
        } catch (e: Exception) {
            try {
                resolver.delete(uri, null, null)
            } catch (_: Exception) {
            }
            throw e
        }

        return mapOf(
            "uri" to uri.toString(),
            "path" to uri.toString(),
            "fileName" to displayName,
            "location" to "Downloads",
            "bytes" to source.length(),
            "mediaStore" to true
        )
    }

    /** Android 7–9: writes to the public Downloads directory and rescans it. */
    private fun saveWithLegacyStorage(
        source: File,
        safeName: String,
        mimeType: String
    ): Map<String, Any?> {
        @Suppress("DEPRECATION")
        val downloads =
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        if (!downloads.exists() && !downloads.mkdirs()) {
            throw IOException("Unable to access the public Downloads folder.")
        }

        val finalName = uniqueFile(downloads, safeName)
        val target = File(downloads, finalName)
        source.inputStream().use { input ->
            FileOutputStream(target).use { output ->
                input.copyTo(output, 64 * 1024)
            }
        }

        MediaScannerConnection.scanFile(
            this,
            arrayOf(target.absolutePath),
            arrayOf(mimeType),
            null
        )

        return mapOf(
            "uri" to Uri.fromFile(target).toString(),
            "path" to target.absolutePath,
            "fileName" to finalName,
            "location" to target.parent,
            "bytes" to target.length(),
            "mediaStore" to false
        )
    }

    private fun uniqueMediaStoreName(
        resolver: ContentResolver,
        requested: String
    ): String {
        val dot = requested.lastIndexOf('.')
        val base = if (dot > 0) requested.substring(0, dot) else requested
        val ext = if (dot > 0) requested.substring(dot) else ""
        var candidate = requested
        var index = 1
        while (downloadNameExists(resolver, candidate)) {
            candidate = "$base ($index)$ext"
            index++
            if (index > 9999) break
        }
        return candidate
    }

    private fun downloadNameExists(
        resolver: ContentResolver,
        name: String
    ): Boolean {
        val projection = arrayOf(MediaStore.MediaColumns._ID)
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND " +
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
        val args = arrayOf(name, "${Environment.DIRECTORY_DOWNLOADS}/")
        return try {
            resolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                args,
                null
            )?.use { cursor -> cursor.moveToFirst() } ?: false
        } catch (_: Exception) {
            false
        }
    }

    private fun uniqueFile(dir: File, requested: String): String {
        val dot = requested.lastIndexOf('.')
        val base = if (dot > 0) requested.substring(0, dot) else requested
        val ext = if (dot > 0) requested.substring(dot) else ""
        var candidate = requested
        var index = 1
        while (File(dir, candidate).exists()) {
            candidate = "$base ($index)$ext"
            index++
            if (index > 9999) break
        }
        return candidate
    }

    private fun sanitizeDownloadName(rawName: String): String {
        val cleaned = rawName
            .replace('\\', '_')
            .replace('/', '_')
            .replace("..", "_")
            .replace(Regex("[\\x00-\\x1F]"), "_")
            .trim()
        return if (cleaned.isEmpty()) {
            "Document_${System.currentTimeMillis()}"
        } else {
            cleaned
        }
    }

    private fun extractPdfFromIntent(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null

        val uri: Uri? = when (action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
            }
            else -> null
        }

        if (uri == null) {
            if (action == Intent.ACTION_VIEW || action == Intent.ACTION_SEND) {
                return mapOf(
                    "error" to "EMPTY_URI",
                    "message" to "No document URI was provided by the source application.",
                    "eventId" to UUID.randomUUID().toString()
                )
            }
            return null
        }

        // Deduplicate rapid repeated delivery of the exact same intent
        val now = System.currentTimeMillis()
        val dedupeKey = "$action|${uri}"
        if (dedupeKey == lastHandledKey && (now - lastHandledTimestamp) < 1500L) {
            return null
        }
        lastHandledKey = dedupeKey
        lastHandledTimestamp = now

        return copyUriToPrivateCache(uri, action)
    }

    private fun copyUriToPrivateCache(uri: Uri, action: String): Map<String, Any?> {
        val eventId = UUID.randomUUID().toString()
        val mimeType = try {
            contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        } ?: "application/pdf"

        var displayName = queryDisplayName(uri) ?: "Document_${System.currentTimeMillis()}.pdf"
        displayName = sanitizeFileName(displayName)

        val tempDir = File(cacheDir, "external_pdfs")
        if (!tempDir.exists()) {
            tempDir.mkdirs()
        }

        val targetFile = File(tempDir, "${System.currentTimeMillis()}_$displayName")

        return try {
            val inputStream = contentResolver.openInputStream(uri)
                ?: return mapOf(
                    "error" to "INACCESSIBLE_URI",
                    "message" to "Unable to open the shared PDF document. Permission may have expired.",
                    "fileName" to displayName,
                    "sourceUri" to uri.toString(),
                    "eventId" to eventId
                )

            inputStream.use { input ->
                FileOutputStream(targetFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    var bytesRead: Int
                    while (input.read(buffer).also { bytesRead = it } != -1) {
                        output.write(buffer, 0, bytesRead)
                    }
                    output.flush()
                }
            }

            if (!targetFile.exists() || targetFile.length() == 0L) {
                targetFile.delete()
                return mapOf(
                    "error" to "EMPTY_FILE",
                    "message" to "The received PDF file is empty (0 bytes).",
                    "fileName" to displayName,
                    "sourceUri" to uri.toString(),
                    "eventId" to eventId
                )
            }

            // Validate actual PDF magic signature (%PDF) rather than trusting MIME/filename alone
            if (!hasPdfSignature(targetFile)) {
                targetFile.delete()
                return mapOf(
                    "error" to "INVALID_PDF",
                    "message" to "The selected file ($displayName) is not a valid PDF document.",
                    "fileName" to displayName,
                    "sourceUri" to uri.toString(),
                    "eventId" to eventId
                )
            }

            mapOf(
                "filePath" to targetFile.absolutePath,
                "fileName" to displayName,
                "mimeType" to mimeType,
                "fileSizeBytes" to targetFile.length(),
                "sourceAction" to action,
                "sourceUri" to uri.toString(),
                "eventId" to eventId
            )
        } catch (se: SecurityException) {
            targetFile.delete()
            mapOf(
                "error" to "PERMISSION_DENIED",
                "message" to "Permission denied while reading the external PDF document.",
                "fileName" to displayName,
                "sourceUri" to uri.toString(),
                "eventId" to eventId
            )
        } catch (e: Exception) {
            targetFile.delete()
            mapOf(
                "error" to "READ_FAILED",
                "message" to (e.message ?: "Failed to read the external PDF document."),
                "fileName" to displayName,
                "sourceUri" to uri.toString(),
                "eventId" to eventId
            )
        }
    }

    private fun hasPdfSignature(file: File): Boolean {
        return try {
            file.inputStream().use { stream ->
                val header = ByteArray(4)
                val read = stream.read(header)
                read == 4 &&
                    header[0] == 0x25.toByte() && // %
                    header[1] == 0x50.toByte() && // P
                    header[2] == 0x44.toByte() && // D
                    header[3] == 0x46.toByte()    // F
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        if (uri.scheme == "file") {
            return uri.lastPathSegment
        }
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            } ?: uri.lastPathSegment
        } catch (_: Exception) {
            uri.lastPathSegment
        }
    }

    private fun sanitizeFileName(rawName: String): String {
        val base = rawName
            .replace('\\', '_')
            .replace('/', '_')
            .replace("..", "_")
            .trim()
        val nonEmpty = if (base.isEmpty()) "Document_${System.currentTimeMillis()}.pdf" else base
        return if (nonEmpty.lowercase().endsWith(".pdf")) nonEmpty else "$nonEmpty.pdf"
    }
}
