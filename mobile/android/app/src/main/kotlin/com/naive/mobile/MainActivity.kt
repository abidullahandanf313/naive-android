package com.naive.mobile

import android.Manifest
import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.app.Activity
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import com.yausername.youtubedl_android.mapper.VideoFormat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private var permissionResult: MethodChannel.Result? = null
    private var youtubeCookieImportResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.naive/downloader")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "resolve" -> {
                        val query = call.argument<String>("query")?.trim().orEmpty()
                        val apiBaseUrl = call.argument<String>("apiBaseUrl").orEmpty()
                        if (query.isBlank()) {
                            result.error("invalid_query", "Paste a link or type a search.", null)
                        } else {
                            worker.execute {
                                try {
                                    if (!isTikTokUrl(query)) initializeDownloader()
                                    val resolved = resolveWithUpdate(query, apiBaseUrl)
                                    runOnUiThread { result.success(resolved) }
                                } catch (error: Exception) {
                                    runOnUiThread {
                                        result.error(
                                            "resolve_failed",
                                            DownloaderRuntime.userFacingError(error),
                                            null
                                        )
                                    }
                                }
                            }
                        }
                    }
                    "prepareDownloads" -> requestDownloadPermissions(result)
                    "prepareDownloaderFiles" -> {
                        worker.execute {
                            try {
                                DownloaderRuntime.initialize(applicationContext)
                                runOnUiThread { result.success(true) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "downloader_setup_failed",
                                        error.message ?: "Could not prepare yt-dlp and FFmpeg.",
                                        null
                                    )
                                }
                            }
                        }
                    }
                    "updateYtDlp" -> {
                        worker.execute {
                            try {
                                DownloaderRuntime.updateStable(applicationContext)
                                runOnUiThread { result.success(true) }
                            } catch (error: Exception) {
                                runOnUiThread {
                                    result.error(
                                        "ytdlp_update_failed",
                                        error.message ?: "Could not update yt-dlp.",
                                        null
                                    )
                                }
                            }
                        }
                    }
                    "hasYouTubeCookies" -> {
                        result.success(DownloaderRuntime.hasYouTubeCookies(applicationContext))
                    }
                    "importYouTubeCookies" -> importYouTubeCookies(result)
                    "removeYouTubeCookies" -> {
                        try {
                            DownloaderRuntime.removeYouTubeCookies(applicationContext)
                            result.success(null)
                        } catch (error: Exception) {
                            result.error(
                                "cookie_remove_failed",
                                error.message ?: "Could not remove YouTube cookies.",
                                null
                            )
                        }
                    }
                    "startDownload" -> {
                        val url = call.argument<String>("url").orEmpty()
                        val title = call.argument<String>("title").orEmpty()
                        val thumbnail = call.argument<String>("thumbnail").orEmpty()
                        val apiBaseUrl = call.argument<String>("apiBaseUrl").orEmpty()
                        val format = call.argument<String>("format").orEmpty()
                        if (url.isBlank() || format.isBlank()) {
                            result.error("invalid_download", "The video or format is missing.", null)
                        } else {
                            val intent = Intent(this, NativeDownloadService::class.java).apply {
                                action = NativeDownloadService.ACTION_START
                                putExtra(NativeDownloadService.EXTRA_URL, url)
                                putExtra(NativeDownloadService.EXTRA_TITLE, title)
                                putExtra(NativeDownloadService.EXTRA_THUMBNAIL, thumbnail)
                                putExtra(NativeDownloadService.EXTRA_API_BASE_URL, apiBaseUrl)
                                putExtra(NativeDownloadService.EXTRA_FORMAT, format)
                            }
                            try {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                    startForegroundService(intent)
                                } else {
                                    startService(intent)
                                }
                                result.success(null)
                            } catch (error: Exception) {
                                result.error(
                                    "service_start_failed",
                                    error.message ?: "Could not start the download service.",
                                    null
                                )
                            }
                        }
                    }
                    "cancelDownload" -> {
                        controlDownload(
                            call.argument<String>("id").orEmpty(),
                            NativeDownloadService.ACTION_CANCEL,
                            result
                        )
                    }
                    "pauseDownload" -> {
                        controlDownload(
                            call.argument<String>("id").orEmpty(),
                            NativeDownloadService.ACTION_PAUSE,
                            result
                        )
                    }
                    "resumeDownload" -> {
                        controlDownload(
                            call.argument<String>("id").orEmpty(),
                            NativeDownloadService.ACTION_RESUME,
                            result
                        )
                    }
                    "saveTranscript" -> {
                        val name = call.argument<String>("name").orEmpty()
                        val text = call.argument<String>("text").orEmpty()
                        if (name.isBlank() || text.isBlank()) {
                            result.error(
                                "invalid_transcript",
                                "The transcript or file name is missing.",
                                null
                            )
                        } else {
                            try {
                                result.success(saveTranscript(name, text))
                            } catch (error: Exception) {
                                result.error(
                                    "save_transcript_failed",
                                    error.message ?: "Could not save the transcript.",
                                    null
                                )
                            }
                        }
                    }
                    "openDownloads" -> {
                        try {
                            startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS))
                            result.success(null)
                        } catch (error: Exception) {
                            result.error("open_failed", error.message, null)
                        }
                    }
                    "openDownload" -> {
                        val location = call.argument<String>("location").orEmpty()
                        if (location.isBlank()) {
                            result.error(
                                "invalid_download",
                                "The saved download location is missing.",
                                null
                            )
                        } else {
                            try {
                                val parsedUri = Uri.parse(location)
                                val uri = if (parsedUri.scheme == "content") {
                                    parsedUri
                                } else {
                                    FileProvider.getUriForFile(
                                        this,
                                        "$packageName.fileprovider",
                                        java.io.File(location)
                                    )
                                }
                                val extension = location.substringBefore('?')
                                    .substringAfterLast('.', "")
                                    .lowercase()
                                val mimeType = contentResolver.getType(uri)
                                    ?: MimeTypeMap.getSingleton()
                                        .getMimeTypeFromExtension(extension)
                                    ?: "*/*"
                                val intent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, mimeType)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                startActivity(intent)
                                result.success(null)
                            } catch (error: Exception) {
                                result.error(
                                    "open_download_failed",
                                    error.message ?: "Could not open this download.",
                                    null
                                )
                            }
                        }
                    }
                    "openUrl" -> {
                        val rawUrl = call.argument<String>("url")
                        val uri = rawUrl?.let(Uri::parse)
                        if (uri?.scheme != "https" || uri.host.isNullOrBlank()) {
                            result.error("invalid_url", "Only secure web links can be opened.", null)
                        } else {
                            try {
                                startActivity(Intent(Intent.ACTION_VIEW, uri))
                                result.success(null)
                            } catch (error: Exception) {
                                result.error(
                                    "open_url_failed",
                                    error.message ?: "Could not open this link.",
                                    null
                                )
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.naive/download-events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    NativeDownloadService.eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    NativeDownloadService.eventSink = null
                }
            })
    }

    private fun controlDownload(
        id: String,
        action: String,
        result: MethodChannel.Result
    ) {
        if (id.isBlank()) {
            result.error("invalid_download_id", "The download ID is missing.", null)
            return
        }
        try {
            startService(
                Intent(this, NativeDownloadService::class.java).apply {
                    this.action = action
                    putExtra(NativeDownloadService.EXTRA_ID, id)
                }
            )
            result.success(null)
        } catch (error: Exception) {
            result.error(
                "download_control_failed",
                error.message ?: "Could not update this download.",
                null
            )
        }
    }

    private fun requestDownloadPermissions(result: MethodChannel.Result) {
        val requested = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requested += Manifest.permission.POST_NOTIFICATIONS
        }
        if (Build.VERSION.SDK_INT < 29 &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            requested += Manifest.permission.WRITE_EXTERNAL_STORAGE
        }
        if (requested.isEmpty()) {
            result.success(true)
        } else {
            permissionResult = result
            requestPermissions(requested.toTypedArray(), PERMISSION_REQUEST)
        }
    }

    private fun initializeDownloader() {
        DownloaderRuntime.initialize(applicationContext)
    }

    private fun resolveWithUpdate(query: String, apiBaseUrl: String): String {
        if (isTikTokUrl(query)) return resolveTikTokFromApi(query, apiBaseUrl)
        return try {
            resolve(query)
        } catch (error: Exception) {
            if (!DownloaderRuntime.requiresExtractorRefresh(error)) throw error
            DownloaderRuntime.updateStable(applicationContext)
            resolve(query)
        }
    }

    private fun isTikTokUrl(query: String): Boolean {
        val candidate = if (query.startsWith("http://", true) ||
            query.startsWith("https://", true)
        ) query else "https://$query"
        val host = Uri.parse(candidate).host?.lowercase() ?: return false
        return host == "tiktok.com" || host.endsWith(".tiktok.com")
    }

    private fun resolveTikTokFromApi(query: String, apiBaseUrl: String): String {
        val base = apiBaseUrl.trimEnd('/')
        val baseUri = Uri.parse(base)
        if (baseUri.scheme != "https" || baseUri.host.isNullOrBlank()) {
            throw IllegalStateException("TikTok downloads need a valid HTTPS API server.")
        }
        val target = if (query.startsWith("http://", true) ||
            query.startsWith("https://", true)
        ) query else "https://$query"
        val encoded = URLEncoder.encode(target, Charsets.UTF_8.name())
        val connection = URL("$base/api/resolve?q=$encoded").openConnection() as HttpURLConnection
        connection.requestMethod = "GET"
        connection.connectTimeout = 20_000
        connection.readTimeout = 60_000
        return try {
            val status = connection.responseCode
            val body = (if (status in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader(Charsets.UTF_8)
                ?.use { it.readText() }
                .orEmpty()
            if (status !in 200..299) {
                val message = runCatching { JSONObject(body).optString("error") }.getOrNull()
                throw IllegalStateException(
                    message?.takeIf { it.isNotBlank() }
                        ?: "TikWM lookup failed (HTTP $status)."
                )
            }
            val response = JSONObject(body)
            if (response.optString("type") != "video") {
                throw IllegalStateException("TikWM did not return a downloadable video.")
            }
            response.toString()
        } finally {
            connection.disconnect()
        }
    }

    private fun saveTranscript(name: String, text: String): String {
        if (Build.VERSION.SDK_INT < 29 &&
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("Storage permission is required to save this transcript.")
        }

        val safeName = name
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .take(120)
            .ifBlank { "transcript" }
            .let { if (it.endsWith(".txt", ignoreCase = true)) it else "$it.txt" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(android.provider.MediaStore.MediaColumns.MIME_TYPE, "text/plain")
                put(
                    android.provider.MediaStore.MediaColumns.RELATIVE_PATH,
                    "${android.os.Environment.DIRECTORY_DOWNLOADS}/Naive"
                )
                put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val uri = contentResolver.insert(
                android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IllegalStateException("Android could not create the transcript file.")
            try {
                contentResolver.openOutputStream(uri)?.bufferedWriter(Charsets.UTF_8)?.use {
                    it.write(text)
                } ?: throw IllegalStateException("Android could not open the transcript file.")
                values.clear()
                values.put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                return uri.toString()
            } catch (error: Exception) {
                contentResolver.delete(uri, null, null)
                throw error
            }
        }
        val directory = java.io.File(
            android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_DOWNLOADS
            ),
            "Naive"
        )
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("Could not create the Downloads/Naive folder.")
        }
        val destination = java.io.File(directory, safeName)
        destination.writeText(text, Charsets.UTF_8)
        return destination.absolutePath
    }

    private fun resolve(query: String): String {
        val target = when {
            query.startsWith("http://", ignoreCase = true) ||
                query.startsWith("https://", ignoreCase = true) -> query
            query.matches(
                Regex(
                    "^(www\\.)?(youtube\\.com|youtu\\.be|tiktok\\.com|vm\\.tiktok\\.com|facebook\\.com|fb\\.watch|instagram\\.com)/.*",
                    RegexOption.IGNORE_CASE
                )
            ) -> "https://$query"
            else -> "ytsearch1:$query"
        }
        val request = YoutubeDLRequest(target).apply {
            addOption("--no-playlist")
            addOption("--no-warnings")
            if (DownloaderRuntime.isYouTubeUrl(target)) {
                DownloaderRuntime.cookieFileIfAvailable(applicationContext)?.let {
                    addOption("--cookies", it.absolutePath)
                }
            }
        }
        val info = YoutubeDL.getInstance().getInfo(request)
        val formats = info.formats.orEmpty()
        val audioOnly = formats.filter {
            !it.formatId.isNullOrBlank() &&
                it.acodec != null && it.acodec != "none" &&
                (it.vcodec == null || it.vcodec == "none")
        }
        val bestAudio = audioOnly.maxWithOrNull(
            compareBy<VideoFormat> { if (it.ext == "m4a" || it.ext == "mp4") 1 else 0 }
                .thenBy { maxOf(it.abr, it.tbr) }
        )
        val videoFormats = formats.filter {
            !it.formatId.isNullOrBlank() && it.vcodec != null && it.vcodec != "none"
        }
        val bestByHeight = videoFormats
            .groupBy { it.height.takeIf { height -> height > 0 } ?: 1 }
            .values
            .map { variants ->
                variants.maxWithOrNull(
                    compareBy<VideoFormat> { if (it.ext == "mp4") 1 else 0 }
                        .thenBy { it.tbr }
                        .thenBy { it.fps }
                )!!
            }
            .sortedByDescending { it.height }

        val rows = JSONArray()
        bestByHeight.forEach { format ->
            val separateAudio = format.acodec == null || format.acodec == "none"
            val audioId = if (separateAudio) bestAudio?.formatId else null
            val size = (format.fileSize.takeIf { it > 0 } ?: format.fileSizeApproximate)
                .takeIf { it > 0 }
            rows.put(
                JSONObject()
                    .put("label", qualityLabel(format.height))
                    .put("kind", "video")
                    .put("extension", format.ext ?: "mp4")
                    .put("videoFormatId", format.formatId)
                    .put("audioFormatId", audioId ?: JSONObject.NULL)
                    .put("height", format.height.takeIf { it > 0 } ?: JSONObject.NULL)
                    .put("sizeBytes", size ?: JSONObject.NULL)
            )
        }
        audioOnly.sortedWith(
            compareByDescending<VideoFormat> { if (it.ext == "m4a" || it.ext == "mp4") 1 else 0 }
                .thenByDescending { maxOf(it.abr, it.tbr) }
        ).forEach { format ->
            val bitrate = maxOf(format.abr, format.tbr)
            val extension = format.ext ?: "m4a"
            val label = if (bitrate > 0) "$extension · $bitrate kbps" else extension
            val size = (format.fileSize.takeIf { it > 0 } ?: format.fileSizeApproximate)
                .takeIf { it > 0 }
            rows.put(
                JSONObject()
                    .put("label", label.uppercase())
                    .put("kind", "audio")
                    .put("extension", extension)
                    .put("videoFormatId", format.formatId)
                    .put("audioFormatId", JSONObject.NULL)
                    .put("height", JSONObject.NULL)
                    .put("sizeBytes", size ?: JSONObject.NULL)
            )
        }
        if (rows.length() == 0) {
            throw IllegalStateException("No downloadable formats were found for this video.")
        }
        val video = JSONObject()
            .put("title", info.fulltitle ?: info.title ?: "Video")
            .put("url", info.webpageUrl ?: target)
            .put("author", info.uploader ?: "")
            .put("thumbnail", info.thumbnail ?: "")
            .put("duration", info.duration.takeIf { it > 0 } ?: JSONObject.NULL)
        return JSONObject().put("video", video).put("formats", rows).toString()
    }

    private fun qualityLabel(height: Int): String {
        if (height <= 0) return "Original quality"
        val labels = mapOf(
            2160 to "4K Ultra HD",
            1440 to "2K Quad HD",
            1080 to "Full HD",
            720 to "HD",
            480 to "ED",
            360 to "SD",
            240 to "SD",
            144 to "LD"
        )
        val nearest = labels.keys.minBy { kotlin.math.abs(it - height) }
        return "$height" + "p - " + labels.getValue(nearest)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST) {
            val storageIndex = permissions.indexOf(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            val storageGranted = storageIndex < 0 ||
                grantResults.getOrNull(storageIndex) == PackageManager.PERMISSION_GRANTED
            permissionResult?.success(storageGranted)
            permissionResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != YOUTUBE_COOKIE_PICKER_REQUEST) return
        val callback = youtubeCookieImportResult ?: return
        youtubeCookieImportResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            callback.success(false)
            return
        }
        try {
            DownloaderRuntime.importYouTubeCookies(this, uri)
            callback.success(true)
        } catch (error: Exception) {
            callback.error(
                "cookie_import_failed",
                error.message ?: "Could not import the selected cookie file.",
                null
            )
        }
    }

    private fun importYouTubeCookies(result: MethodChannel.Result) {
        if (youtubeCookieImportResult != null) {
            result.error(
                "cookie_import_in_progress",
                "A YouTube cookie import is already in progress.",
                null
            )
            return
        }
        youtubeCookieImportResult = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "*/*"
                putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf("text/plain", "application/octet-stream")
                )
            }
            startActivityForResult(intent, YOUTUBE_COOKIE_PICKER_REQUEST)
        } catch (error: Exception) {
            youtubeCookieImportResult = null
            result.error(
                "cookie_picker_unavailable",
                error.message ?: "Could not open the file picker.",
                null
            )
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    companion object {
        private const val PERMISSION_REQUEST = 5201
        private const val YOUTUBE_COOKIE_PICKER_REQUEST = 5202
    }
}

internal object DownloaderRuntime {
    @Volatile
    private var initialized = false

    @Synchronized
    fun initialize(context: Context) {
        if (initialized) return
        val appContext = context.applicationContext
        YoutubeDL.getInstance().init(appContext)
        FFmpeg.getInstance().init(appContext)
        initialized = true
    }

    @Synchronized
    fun updateStable(context: Context) {
        initialize(context.applicationContext)
        val updateStatus = YoutubeDL.getInstance().updateYoutubeDL(
            context.applicationContext,
            YoutubeDL.UpdateChannel.STABLE
        ) ?: throw IllegalStateException("yt-dlp returned no update status.")
        if (updateStatus != YoutubeDL.UpdateStatus.DONE &&
            updateStatus != YoutubeDL.UpdateStatus.ALREADY_UP_TO_DATE
        ) {
            throw IllegalStateException("yt-dlp stable update failed: $updateStatus")
        }
    }

    fun requiresExtractorRefresh(error: Throwable): Boolean {
        return generateSequence(error) { it.cause }.any {
            val message = it.message.orEmpty()
            message.contains("403") ||
                message.contains("Forbidden", ignoreCase = true) ||
                (
                    message.contains("sign in", ignoreCase = true) &&
                        message.contains("not a bot", ignoreCase = true)
                    )
        }
    }

    fun youtubeCookieFile(context: Context): File =
        File(context.applicationContext.noBackupFilesDir, COOKIE_FILE_NAME)

    fun cookieFileIfAvailable(context: Context): File? =
        youtubeCookieFile(context).takeIf { it.isFile && it.length() > 0 }

    fun isYouTubeUrl(url: String): Boolean {
        if (url.startsWith("ytsearch", ignoreCase = true)) return true
        val host = Uri.parse(url).host?.lowercase() ?: return false
        return host == "youtu.be" || host == "youtube.com" ||
            host.endsWith(".youtube.com")
    }

    fun hasYouTubeCookies(context: Context): Boolean =
        cookieFileIfAvailable(context) != null

    fun removeYouTubeCookies(context: Context) {
        val directory = context.applicationContext.noBackupFilesDir
        listOf(COOKIE_FILE_NAME, COOKIE_TEMP_FILE_NAME).forEach { name ->
            val file = File(directory, name)
            if (file.exists() && !file.delete()) {
                throw IllegalStateException("Could not remove the stored cookie file.")
            }
        }
    }

    fun importYouTubeCookies(context: Context, uri: Uri) {
        val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            var totalBytes = 0
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                totalBytes += count
                if (totalBytes > MAX_COOKIE_FILE_BYTES) {
                    throw IllegalArgumentException("The cookie file must be smaller than 1 MB.")
                }
                output.write(buffer, 0, count)
            }
            output.toByteArray()
        } ?: throw IllegalArgumentException("Could not read the selected cookie file.")
        val content = String(bytes, Charsets.UTF_8)
        val hasYouTubeCookie = content.lineSequence().any { line ->
            val fields = line.split('\t')
            if (fields.size < 7) {
                false
            } else {
                val domain = fields[0]
                    .removePrefix("#HttpOnly_")
                    .trimStart('.')
                    .lowercase()
                domain == "youtube.com" ||
                    domain.endsWith(".youtube.com") ||
                    domain == "google.com" ||
                    domain.endsWith(".google.com")
            }
        }
        if (!hasYouTubeCookie) {
            throw IllegalArgumentException(
                "The file must be a Netscape-format cookies.txt containing YouTube cookies."
            )
        }

        val cookieFile = youtubeCookieFile(context)
        val temporaryFile = File(cookieFile.parentFile, COOKIE_TEMP_FILE_NAME)
        try {
            temporaryFile.writeBytes(bytes)
            android.system.Os.rename(temporaryFile.absolutePath, cookieFile.absolutePath)
        } catch (error: Exception) {
            temporaryFile.delete()
            throw IllegalStateException("Could not store the selected cookie file.", error)
        }
    }

    fun userFacingError(error: Throwable): String {
        val messages = generateSequence(error) { it.cause }
            .mapNotNull { it.message }
            .toList()
        if (messages.any {
                it.contains("sign in", ignoreCase = true) &&
                    it.contains("not a bot", ignoreCase = true)
            }) {
            return "YouTube still requires a signed-in session. Import a current cookies.txt using the cookie icon and retry. If cookies are already imported, they may have expired or been rejected."
        }
        return messages.firstOrNull() ?: "Could not read this video."
    }

    private const val MAX_COOKIE_FILE_BYTES = 1024 * 1024
    private const val COOKIE_FILE_NAME = "youtube-cookies.txt"
    private const val COOKIE_TEMP_FILE_NAME = "youtube-cookies.txt.tmp"
}
