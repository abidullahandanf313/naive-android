package com.naive.mobile

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.provider.MediaStore
import androidx.core.app.NotificationCompat
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

private data class DownloadJob(
    val id: String,
    val url: String,
    val title: String,
    val thumbnail: String = "",
    val apiBaseUrl: String = "",
    val rawFormat: String,
    val workDir: File,
    var status: String = "queued",
    var progress: Double = 0.0,
    @Volatile var remoteJobId: String? = null,
    @Volatile var remotePaused: Boolean = false,
    @Volatile var ffmpegProcess: Process? = null
)

class NativeDownloadService : Service() {
    private val executor = Executors.newSingleThreadExecutor()
    private val pendingDownloads = AtomicInteger()
    private val cancelledDownloads = ConcurrentHashMap.newKeySet<String>()
    private val pauseRequests = ConcurrentHashMap.newKeySet<String>()
    private val finishedDownloads = ConcurrentHashMap.newKeySet<String>()
    private val jobs = ConcurrentHashMap<String, DownloadJob>()
    @Volatile
    private var activeDownloadId: String? = null
    @Volatile
    private var latestStartId = 0
    private lateinit var notifications: NotificationManager

    override fun onCreate() {
        super.onCreate()
        notifications = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    "Naive downloads",
                    NotificationManager.IMPORTANCE_LOW
                )
            )
        }
        restorePausedJobs()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        latestStartId = startId
        val id = intent?.getStringExtra(EXTRA_ID).orEmpty()
        when (intent?.action) {
            ACTION_CANCEL -> cancelDownload(id, startId)
            ACTION_PAUSE -> pauseDownload(id, startId)
            ACTION_RESUME -> resumeDownload(id, startId)
            ACTION_START -> startDownload(intent)
            else -> stopSelf(startId)
        }
        return START_NOT_STICKY
    }

    private fun startDownload(intent: Intent) {
        val url = intent.getStringExtra(EXTRA_URL).orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty().ifBlank { "Video" }
        val thumbnail = intent.getStringExtra(EXTRA_THUMBNAIL).orEmpty()
        val apiBaseUrl = intent.getStringExtra(EXTRA_API_BASE_URL).orEmpty()
        val rawFormat = intent.getStringExtra(EXTRA_FORMAT).orEmpty()
        val id = UUID.randomUUID().toString()
        val job = DownloadJob(
            id = id,
            url = url,
            title = title,
            thumbnail = thumbnail,
            apiBaseUrl = apiBaseUrl,
            rawFormat = rawFormat,
            workDir = File(cacheDir, "naive-$id")
        )
        jobs[id] = job
        enqueue(job)
    }

    private fun enqueue(job: DownloadJob) {
        job.status = "queued"
        pendingDownloads.incrementAndGet()
        startForegroundCompat(notification(job.title, "Preparing download", 0))
        emit(job.id, job.title, "queued", job.progress)
        executor.execute { runDownload(job) }
    }

    private fun runDownload(job: DownloadJob) {
        var completed = false
        var keepNotification = false
        var preserveWorkDir = false
        var maxProgress = job.progress
        try {
            if (cancelledDownloads.remove(job.id)) {
                emit(job.id, job.title, "canceled", maxProgress)
                return
            }
            if (pauseRequests.remove(job.id)) {
                job.status = "paused"
                preserveWorkDir = true
                keepNotification = true
                persistPausedJob(job)
                emit(job.id, job.title, "paused", maxProgress)
                updateNotification(job.title, "Paused", maxProgress.toInt())
                return
            }
            activeDownloadId = job.id
            job.workDir.mkdirs()
            job.status = "preparing"
            emit(job.id, job.title, job.status, maxProgress)
            updateNotification(job.title, "Preparing download", maxProgress.toInt())
            val format = JSONObject(job.rawFormat)
            val audioOnly = format.optString("kind", "video") == "audio"
            var resolvedOutput: File? = null
            if (format.optString("downloadUrl").isNotBlank()) {
                DownloaderRuntime.initialize(applicationContext)
                resolvedOutput = downloadTikTokOnDevice(job, format) { status, progress ->
                    job.status = status
                    maxProgress = maxOf(maxProgress, progress).coerceAtMost(99.0)
                    job.progress = maxProgress
                    emit(job.id, job.title, status, maxProgress)
                    updateNotification(
                        job.title,
                        when (status) {
                            "merging" -> "Merging video and high-quality audio"
                            "saving" -> "Saving to Downloads"
                            else -> if (audioOnly) "Preparing TikTok audio" else "Downloading from TikWM"
                        },
                        maxProgress.toInt()
                    )
                }
            } else if (format.optString("dl").isNotBlank()) {
                resolvedOutput = downloadTikTokViaApi(job, format) { status, progress ->
                    job.status = status
                    maxProgress = maxOf(maxProgress, progress).coerceAtMost(99.0)
                    job.progress = maxProgress
                    emit(job.id, job.title, status, maxProgress)
                    updateNotification(
                        job.title,
                        if (status == "merging") "Merging video and high-quality audio"
                        else if (status == "saving") "Saving to Downloads"
                        else "Downloading from TikWM",
                        maxProgress.toInt()
                    )
                }
            } else {
                DownloaderRuntime.initialize(applicationContext)
                val videoFormatId = format.optString("videoFormatId")
                val audioFormatId = if (format.isNull("audioFormatId")) {
                    null
                } else {
                    format.getString("audioFormatId")
                }
                val selector = if (audioFormatId == null) {
                    videoFormatId
                } else {
                    "$videoFormatId+$audioFormatId"
                }
                val outputTemplate = File(job.workDir, "naive.%(ext)s").absolutePath
                fun createRequest() = YoutubeDLRequest(job.url).apply {
                    addOption("-f", selector)
                    addOption("-o", outputTemplate)
                    addOption("--no-playlist")
                    addOption("--no-mtime")
                    addOption("--no-warnings")
                    addOption("--newline")
                    addOption("--progress-delta", "1")
                    addOption("--continue")
                    if (DownloaderRuntime.isYouTubeUrl(job.url)) {
                        DownloaderRuntime.cookieFileIfAvailable(applicationContext)?.let {
                            addOption("--cookies", it.absolutePath)
                        }
                    }

                    if (audioFormatId != null) {
                        addOption("--merge-output-format", format.optString("extension", "mp4"))
                    }
                }
                job.status = "downloading"
                emit(job.id, job.title, "downloading", maxProgress)
                var mergingStarted = false
                val diagnosticLines = mutableListOf<String>()
                val progressCallback: (Float, Long, String) -> Unit = { progress, _, line ->
                    if (line.isNotBlank() && !line.trimStart().startsWith("[download]")) {
                        if (diagnosticLines.size == 8) diagnosticLines.removeAt(0)
                        diagnosticLines.add(line.trim().take(500))
                    }
                    if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                        stopLocalProcesses(job)
                    }
                    val normalizedLine = line.lowercase()
                    if (
                        normalizedLine.contains("merg") ||
                        normalizedLine.contains("ffmpeg") ||
                        normalizedLine.contains("post-process")
                    ) {
                        mergingStarted = true
                    }
                    if (mergingStarted) {
                        job.status = "merging"
                        maxProgress = maxOf(maxProgress, 90.0)
                    } else {
                        val downloadProgress = progress.toDouble()
                            .coerceIn(0.0, 100.0) * 0.89
                        maxProgress = maxOf(maxProgress, downloadProgress)
                        job.status = "downloading"
                    }
                    maxProgress = maxProgress.coerceAtMost(97.0)
                    job.progress = maxProgress
                    emit(job.id, job.title, job.status, maxProgress)
                    updateNotification(
                        job.title,
                        if (job.status == "merging") "Merging video and audio" else "Downloading",
                        maxProgress.toInt()
                    )
                }
                fun executeDownload() {
                    try {
                        YoutubeDL.getInstance().execute(
                            createRequest(),
                            job.id,
                            true,
                            progressCallback
                        )
                    } catch (error: Exception) {
                        val diagnostic = diagnosticLines.lastOrNull()
                        if (error.message.isNullOrBlank() && diagnostic != null) {
                            throw IllegalStateException(diagnostic, error)
                        }
                        throw error
                    }
                }
                try {
                    executeDownload()
                } catch (error: Exception) {
                    if (!DownloaderRuntime.requiresExtractorRefresh(error)) throw error
                    DownloaderRuntime.updateStable(applicationContext)
                    executeDownload()
                }
            }
            if (cancelledDownloads.remove(job.id)) {
                emit(job.id, job.title, "canceled", maxProgress)
                return
            }
            if (pauseRequests.remove(job.id)) {
                job.status = "paused"
                preserveWorkDir = true
                keepNotification = true
                persistPausedJob(job)
                emit(job.id, job.title, "paused", maxProgress)
                updateNotification(job.title, "Paused", maxProgress.toInt())
                return
            }
            job.status = "saving"
            maxProgress = maxOf(maxProgress, 97.0)
            job.progress = maxProgress
            emit(job.id, job.title, job.status, maxProgress)
            updateNotification(job.title, "Saving to Downloads", maxProgress.toInt())
            val output = resolvedOutput ?: job.workDir.listFiles()
                ?.filter {
                    it.isFile && it.name.startsWith("naive.") &&
                        !it.name.endsWith(".part") && !it.name.endsWith(".ytdl")
                }
                ?.maxByOrNull { it.lastModified() }
                ?: throw IllegalStateException("The finished download file is missing.")
            val saved = saveToDownloads(output, job.title, audioOnly) { progress ->
                maxProgress = maxOf(maxProgress, progress)
                job.progress = maxProgress
                emit(job.id, job.title, job.status, maxProgress)
                updateNotification(
                    job.title,
                    "Saving to Downloads",
                    maxProgress.toInt()
                )
            }
            finishedDownloads.add(job.id)
            emit(job.id, job.title, "completed", 100.0, location = saved)
            updateNotification(job.title, "Saved to Downloads/Naive", 100)
            completed = true
        } catch (error: Exception) {
            when {
                cancelledDownloads.remove(job.id) -> {
                    pauseRequests.remove(job.id)
                    emit(job.id, job.title, "canceled", maxProgress)
                }
                pauseRequests.remove(job.id) -> {
                    job.status = "paused"
                    job.progress = maxProgress
                    preserveWorkDir = true
                    keepNotification = true
                    persistPausedJob(job)
                    emit(job.id, job.title, "paused", maxProgress)
                    updateNotification(job.title, "Paused", maxProgress.toInt())
                }
                else -> {
                    val message = DownloaderRuntime.userFacingError(error)
                    finishedDownloads.add(job.id)
                    emit(job.id, job.title, "error", maxProgress, error = message)
                    notifications.notify(
                        NOTIFICATION_ID,
                        notification(job.title, message, 100)
                    )
                    keepNotification = true
                }
            }
        } finally {
            if (!preserveWorkDir) {
                job.workDir.deleteRecursively()
                jobs.remove(job.id)
                clearPersistedJob(job.id)
            }
            if (activeDownloadId == job.id) activeDownloadId = null
            val remaining = pendingDownloads.decrementAndGet()
            if (remaining == 0) {
                val pausedJob = jobs.values.firstOrNull { it.status == "paused" }
                if (pausedJob == null) {
                    stopForeground(
                        if (completed || keepNotification) {
                            STOP_FOREGROUND_DETACH
                        } else {
                            STOP_FOREGROUND_REMOVE
                        }
                    )
                    stopSelf(latestStartId)
                } else {
                    updateNotification(
                        pausedJob.title,
                        "Paused",
                        pausedJob.progress.toInt()
                    )
                }
            }
        }
    }

    private fun pauseDownload(id: String, startId: Int) {
        val job = jobs[id]
        if (job == null || job.status == "paused" || finishedDownloads.contains(id)) {
            if (pendingDownloads.get() == 0 && jobs.values.none { it.status == "paused" }) {
                stopSelf(startId)
            }
            return
        }
        pauseRequests.add(id)
        if (activeDownloadId == id && job.remoteJobId == null) {
            stopLocalProcesses(job)
        }
    }

    private fun resumeDownload(id: String, startId: Int) {
        val job = jobs[id]
        if (job == null || job.status != "paused") {
            if (pendingDownloads.get() == 0 && jobs.values.none { it.status == "paused" }) {
                stopSelf(startId)
            }
            return
        }
        pauseRequests.remove(id)
        enqueue(job)
    }

    private fun downloadTikTokViaApi(
        job: DownloadJob,
        format: JSONObject,
        onProgress: (String, Double) -> Unit
    ): File? {
        val base = job.apiBaseUrl.trimEnd('/')
        val parsedBase = URL(base)
        if (parsedBase.protocol != "https" || parsedBase.host.isBlank()) {
            throw IllegalStateException("TikTok downloads need a valid HTTPS API server.")
        }
        val remoteId = job.remoteJobId ?: run {
            val options = JSONObject()
                .put("container", format.optString("extension", "mp4"))
                .put("kind", format.optString("kind", "video"))
                .put("dl", format.getString("dl"))
                .put("ttMix", format.optBoolean("ttMix"))
                .put("ttFull", format.optBoolean("ttFull"))
                .put("kbps", format.optInt("kbps"))
            format.optString("fbDl").takeIf { it.isNotBlank() }?.let {
                options.put("fbDl", it)
            }
            val started = apiRequest(
                base,
                "/api/download",
                "POST",
                JSONObject()
                    .put("url", job.url)
                    .put("title", job.title)
                    .put("thumb", job.thumbnail)
                    .put("opts", options)
            )
            val id = started.optString("id").takeIf { it.isNotBlank() }
                ?: throw IllegalStateException("The TikWM server did not start the download.")
            job.remoteJobId = id
            id
        }
        job.remoteJobId = remoteId
        if (job.remotePaused) {
            apiRequest(base, "/api/resume/$remoteId", "POST")
            job.remotePaused = false
        }
        while (true) {
            if (cancelledDownloads.contains(job.id)) {
                apiRequest(base, "/api/jobs/$remoteId", "DELETE")
                return null
            }
            if (pauseRequests.contains(job.id)) {
                try {
                    apiRequest(base, "/api/pause/$remoteId", "POST")
                    job.remotePaused = true
                    job.status = "paused"
                    return null
                } catch (error: RemoteApiException) {
                    if (error.statusCode != 409) throw error
                    pauseRequests.remove(job.id)
                }
            }
            val remote = apiRequest(base, "/api/jobs/$remoteId", "GET")
            when (remote.optString("status")) {
                "done" -> break
                "error" -> throw IllegalStateException(
                    remote.optString("error").ifBlank { "TikWM download failed." }
                )
                "paused" -> {
                    job.remotePaused = true
                    job.status = "paused"
                    return null
                }
                "canceled" -> return null
            }
            val stage = remote.optString("phase")
            val status = when {
                stage == "merge" || stage == "extract" || stage == "convert" ||
                    stage == "process" -> "merging"
                remote.optString("status") == "queued" -> "preparing"
                else -> "downloading"
            }
            onProgress(status, remote.optDouble("pct", 0.0).coerceIn(0.0, 97.0))
            Thread.sleep(700)
        }

        if (pauseRequests.contains(job.id)) return null
        val extension = format.optString("extension", "mp4")
            .replace(Regex("[^A-Za-z0-9]"), "")
            .ifBlank { "mp4" }
        val destination = File(job.workDir, "naive.$extension")
        val connection = (URL("$base/api/file/$remoteId").openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = API_CONNECT_TIMEOUT
            readTimeout = API_READ_TIMEOUT
        }
        try {
            val responseCode = connection.responseCode
            if (responseCode !in 200..299) {
                val message = connection.errorStream?.bufferedReader()?.use { it.readText() }
                throw IllegalStateException(
                    message?.takeIf { it.isNotBlank() }
                        ?: "Could not retrieve the finished TikWM download (HTTP $responseCode)."
                )
            }
            val total = connection.contentLengthLong
            connection.inputStream.use { input ->
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    var copied = 0L
                    while (true) {
                        if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                            destination.delete()
                            return null
                        }
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        copied += count
                        val progress = if (total > 0) {
                            97.0 + copied.toDouble() / total * 2.0
                        } else {
                            97.0
                        }
                        onProgress("saving", progress.coerceAtMost(99.0))
                    }
                }
            }
        } finally {
            connection.disconnect()
        }
        job.remoteJobId = null
        return destination
    }

    private fun downloadTikTokOnDevice(
        job: DownloadJob,
        format: JSONObject,
        onProgress: (String, Double) -> Unit
    ): File? {
        val sourceUrl = format.getString("downloadUrl")
        val audioOnly = format.optString("kind", "video") == "audio"
        val highQuality = format.optBoolean("ttMix")
        val sourceFile = File(job.workDir, if (audioOnly) "tt-audio-source.mp4" else "tt-video.mp4")
        val videoProgressRange = if (audioOnly) 80.0 else if (highQuality) 70.0 else 88.0
        val downloaded = downloadTikTokFile(job, sourceUrl, sourceFile, videoProgressRange, onProgress)
            ?: return null

        if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
            downloaded.delete()
            return null
        }
        if (!audioOnly && !highQuality) return downloaded

        if (highQuality && !audioOnly) {
            val audioFile = downloadTikTokAudio(job, onProgress) ?: return null
            if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                audioFile.delete()
                return null
            }
            val merged = File(job.workDir, "naive.mp4")
            runFfmpeg(
                job = job,
                arguments = listOf(
                    "-y", "-hide_banner", "-loglevel", "error", "-nostats",
                    "-progress", "pipe:1",
                    "-i", downloaded.absolutePath,
                    "-i", audioFile.absolutePath,
                    "-map", "0:v:0", "-map", "1:a:0",
                    "-c:v", "copy", "-c:a", "aac", "-b:a", "256k",
                    "-movflags", "+faststart", merged.absolutePath
                ),
                durationSeconds = format.optDouble("duration", 0.0),
                progressStart = 86.0,
                progressRange = 10.0,
                onProgress = onProgress
            ) ?: return null
            downloaded.delete()
            audioFile.delete()
            return merged
        }

        val bitrate = format.optInt("kbps", 128).coerceIn(64, 320)
        val audioOutput = File(job.workDir, "naive.mp3")
        val extracted = runFfmpeg(
            job = job,
            arguments = listOf(
                "-y", "-hide_banner", "-loglevel", "error", "-nostats",
                "-progress", "pipe:1", "-i", downloaded.absolutePath,
                "-vn", "-c:a", "libmp3lame", "-b:a", "${bitrate}k",
                audioOutput.absolutePath
            ),
            durationSeconds = format.optDouble("duration", 0.0),
            progressStart = 84.0,
            progressRange = 12.0,
            onProgress = onProgress
        ) ?: return null
        downloaded.delete()
        return extracted
    }

    private fun downloadTikTokFile(
        job: DownloadJob,
        sourceUrl: String,
        destination: File,
        progressRange: Double,
        onProgress: (String, Double) -> Unit
    ): File? {
        val url = URL(sourceUrl)
        if (url.protocol != "https" || url.host.isBlank() || url.userInfo != null) {
            throw IllegalArgumentException("TikTok returned an invalid secure download URL.")
        }
        val connection = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = API_CONNECT_TIMEOUT
            readTimeout = API_READ_TIMEOUT
            setRequestProperty(
                "User-Agent",
                "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36"
            )
            setRequestProperty("Referer", "https://www.tiktok.com/")
        }
        try {
            val responseCode = connection.responseCode
            if (responseCode !in 200..299) {
                throw IllegalStateException("TikTok media download failed (HTTP $responseCode).")
            }
            val total = connection.contentLengthLong
            connection.inputStream.use { input ->
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    var copied = 0L
                    while (true) {
                        if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                            destination.delete()
                            return null
                        }
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        copied += count
                        val percent = if (total > 0) copied.toDouble() / total else 0.0
                        onProgress("downloading", (percent * progressRange).coerceIn(0.0, progressRange))
                    }
                }
            }
        } finally {
            connection.disconnect()
        }
        if (!destination.isFile || destination.length() == 0L) {
            throw IllegalStateException("TikTok returned an empty media file.")
        }
        return destination
    }

    private fun downloadTikTokAudio(
        job: DownloadJob,
        onProgress: (String, Double) -> Unit
    ): File? {
        val processId = "${job.id}-audio"
        val outputTemplate = File(job.workDir, "tt-audio.%(ext)s").absolutePath
        val request = YoutubeDLRequest(job.url).apply {
            addOption("-f", "bestaudio/best")
            addOption("-o", outputTemplate)
            addOption("--no-playlist")
            addOption("--no-mtime")
            addOption("--no-warnings")
            addOption("--newline")
            addOption("--progress-delta", "1")
            addOption("--continue")
        }
        val diagnostics = mutableListOf<String>()
        val callback: (Float, Long, String) -> Unit = { progress, _, line ->
            if (line.isNotBlank() && !line.trimStart().startsWith("[download]")) {
                if (diagnostics.size == 8) diagnostics.removeAt(0)
                diagnostics.add(line.trim().take(500))
            }
            if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                stopLocalProcesses(job)
            }
            val value = 70.0 + progress.toDouble().coerceIn(0.0, 100.0) * 0.16
            onProgress("downloading", value.coerceAtMost(86.0))
        }
        try {
            try {
                YoutubeDL.getInstance().execute(request, processId, true, callback)
            } catch (error: Exception) {
                if (!DownloaderRuntime.requiresExtractorRefresh(error)) throw error
                DownloaderRuntime.updateStable(applicationContext)
                YoutubeDL.getInstance().execute(request, processId, true, callback)
            }
        } catch (error: Exception) {
            if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) return null
            val diagnostic = diagnostics.lastOrNull()
            if (error.message.isNullOrBlank() && diagnostic != null) {
                throw IllegalStateException(diagnostic, error)
            }
            throw error
        }
        if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) return null
        return job.workDir.listFiles()
            ?.firstOrNull {
                it.isFile && it.name.startsWith("tt-audio.") &&
                    !it.name.endsWith(".part") && !it.name.endsWith(".ytdl")
            }
            ?: throw IllegalStateException("yt-dlp did not produce the TikTok audio stream.")
    }

    private fun runFfmpeg(
        job: DownloadJob,
        arguments: List<String>,
        durationSeconds: Double,
        progressStart: Double,
        progressRange: Double,
        onProgress: (String, Double) -> Unit
    ): File? {
        val ffmpeg = File(applicationInfo.nativeLibraryDir, "libffmpeg.so")
        if (!ffmpeg.isFile) {
            throw IllegalStateException("The bundled FFmpeg executable is missing.")
        }
        val packageRoot = File(noBackupFilesDir, "youtubedl-android/packages")
        val libraryPaths = listOf(
            applicationInfo.nativeLibraryDir,
            File(packageRoot, "ffmpeg/usr/lib").absolutePath,
            File(packageRoot, "python/usr/lib").absolutePath,
            File(packageRoot, "aria2c/usr/lib").absolutePath,
            System.getenv("LD_LIBRARY_PATH").orEmpty()
        ).filter { it.isNotBlank() }
        val builder = ProcessBuilder(listOf(ffmpeg.absolutePath) + arguments)
            .redirectErrorStream(true)
        builder.environment()["LD_LIBRARY_PATH"] = libraryPaths.joinToString(":")
        val process = builder.start()
        job.ffmpegProcess = process
        var lastError = ""
        try {
            process.inputStream.bufferedReader().useLines { lines ->
                lines.forEach { line ->
                    if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) {
                        process.destroy()
                        return@forEach
                    }
                    if (line.startsWith("out_time_ms=") && durationSeconds > 0) {
                        val elapsed = line.substringAfter('=').toDoubleOrNull()?.div(1_000_000.0) ?: 0.0
                        val fraction = (elapsed / durationSeconds).coerceIn(0.0, 1.0)
                        onProgress("merging", progressStart + fraction * progressRange)
                    } else if (line.isNotBlank() && !line.contains('=')) {
                        lastError = line.take(500)
                    }
                }
            }
            val exitCode = process.waitFor()
            if (cancelledDownloads.contains(job.id) || pauseRequests.contains(job.id)) return null
            if (exitCode != 0) {
                throw IllegalStateException(
                    lastError.ifBlank { "FFmpeg could not finish processing the TikTok video." }
                )
            }
        } finally {
            job.ffmpegProcess = null
        }
        val output = arguments.lastOrNull()?.let(::File)
            ?: throw IllegalStateException("FFmpeg output path is missing.")
        if (!output.isFile || output.length() == 0L) {
            throw IllegalStateException("FFmpeg did not produce the processed media file.")
        }
        onProgress("merging", (progressStart + progressRange).coerceAtMost(97.0))
        return output
    }

    private fun apiRequest(
        base: String,
        path: String,
        method: String,
        body: JSONObject? = null
    ): JSONObject {
        val connection = (URL("$base$path").openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = API_CONNECT_TIMEOUT
            readTimeout = API_READ_TIMEOUT
            setRequestProperty("Accept", "application/json")
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=utf-8")
            }
        }
        try {
            if (body != null) {
                connection.outputStream.use {
                    it.write(body.toString().toByteArray(Charsets.UTF_8))
                }
            }
            val status = connection.responseCode
            val response = (if (status in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader(Charsets.UTF_8)
                ?.use { it.readText() }
                .orEmpty()
            if (status !in 200..299) {
                val message = runCatching { JSONObject(response).optString("error") }
                    .getOrNull()
                    ?.takeIf { it.isNotBlank() }
                    ?: "TikWM server request failed (HTTP $status)."
                throw RemoteApiException(status, message)
            }
            return if (response.isBlank()) JSONObject() else JSONObject(response)
        } finally {
            connection.disconnect()
        }
    }

    private class RemoteApiException(val statusCode: Int, message: String) :
        IllegalStateException(message)

    private fun cancelDownload(id: String, startId: Int) {
        val job = jobs[id]
        if (job == null || finishedDownloads.contains(id)) {
            if (pendingDownloads.get() == 0 && jobs.values.none { it.status == "paused" }) {
                stopSelf(startId)
            }
            return
        }
        cancelledDownloads.add(id)
        pauseRequests.remove(id)
        if (activeDownloadId == id) {
            if (job.remoteJobId == null) {
                stopLocalProcesses(job)
            }
        } else if (job.status == "paused") {
            job.workDir.deleteRecursively()
            jobs.remove(id)
            cancelledDownloads.remove(id)
            clearPersistedJob(id)
            emit(id, job.title, "canceled", job.progress)
            if (pendingDownloads.get() == 0 && jobs.values.none { it.status == "paused" }) {
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf(startId)
            }
        } else {
            emit(id, job.title, "canceled", job.progress)
        }
    }

    private fun stopLocalProcesses(job: DownloadJob) {
        YoutubeDL.getInstance().destroyProcessById(job.id)
        YoutubeDL.getInstance().destroyProcessById("${job.id}-audio")
        job.ffmpegProcess?.destroy()
    }

    private fun restorePausedJobs() {
        val preferences = getSharedPreferences(JOBS_PREFERENCES, MODE_PRIVATE)
        preferences.all.forEach { (id, value) ->
            if (value !is String) return@forEach
            try {
                val saved = JSONObject(value)
                val job = DownloadJob(
                    id = id,
                    url = saved.getString("url"),
                    title = saved.getString("title"),
                    thumbnail = saved.optString("thumbnail"),
                    apiBaseUrl = saved.optString("apiBaseUrl"),
                    rawFormat = saved.getString("format"),
                    workDir = File(cacheDir, "naive-$id"),
                    status = "paused",
                    progress = saved.optDouble("progress", 0.0),
                    remoteJobId = saved.optString("remoteJobId").takeIf { it.isNotBlank() },
                    remotePaused = saved.optBoolean("remotePaused")
                )
                jobs[id] = job
            } catch (error: Exception) {
                android.util.Log.e(
                    "NaiveDownloadService",
                    "Could not restore paused job $id.",
                    error
                )
                preferences.edit().remove(id).apply()
            }
        }
    }

    private fun persistPausedJob(job: DownloadJob) {
        val saved = JSONObject()
            .put("url", job.url)
            .put("title", job.title)
            .put("thumbnail", job.thumbnail)
            .put("apiBaseUrl", job.apiBaseUrl)
            .put("format", job.rawFormat)
            .put("progress", job.progress)
            .put("remoteJobId", job.remoteJobId)
            .put("remotePaused", job.remotePaused)
        getSharedPreferences(JOBS_PREFERENCES, MODE_PRIVATE)
            .edit()
            .putString(job.id, saved.toString())
            .apply()
    }

    private fun clearPersistedJob(id: String) {
        getSharedPreferences(JOBS_PREFERENCES, MODE_PRIVATE)
            .edit()
            .remove(id)
            .apply()
    }

    private fun saveToDownloads(
        source: File,
        title: String,
        audioOnly: Boolean,
        onProgress: (Double) -> Unit
    ): String {
        if (!source.isFile) throw IllegalStateException("The finished download file is missing.")
        val extension = source.extension.lowercase().ifBlank { "mp4" }
        val safeName = title.replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .take(100)
            .ifBlank { "Naive download" } + ".$extension"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val mime = when {
                extension == "mp3" -> "audio/mpeg"
                audioOnly && extension in listOf("m4a", "aac") -> "audio/mp4"
                audioOnly -> "audio/$extension"
                else -> "video/$extension"
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    "${Environment.DIRECTORY_DOWNLOADS}/Naive"
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Android could not create the file in Downloads.")
            try {
                contentResolver.openOutputStream(uri)?.use { output ->
                    FileInputStream(source).use { input ->
                        copyWithProgress(source, input, output, onProgress)
                    }
                } ?: throw IllegalStateException("Android could not open the Downloads file.")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                return uri.toString()
            } catch (error: Exception) {
                contentResolver.delete(uri, null, null)
                throw error
            }
        }
        val directory = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "Naive"
        )
        if (!directory.exists() && !directory.mkdirs()) {
            throw IllegalStateException("Could not create the Downloads/Naive folder.")
        }
        val destination = File(directory, safeName)
        FileInputStream(source).use { input ->
            FileOutputStream(destination).use { output ->
                copyWithProgress(source, input, output, onProgress)
            }
        }
        return destination.absolutePath
    }

    private fun copyWithProgress(
        source: File,
        input: FileInputStream,
        output: OutputStream,
        onProgress: (Double) -> Unit
    ) {
        val totalBytes = source.length().coerceAtLeast(1)
        val buffer = ByteArray(64 * 1024)
        var copiedBytes = 0L
        var lastReportedPercent = -1
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            output.write(buffer, 0, count)
            copiedBytes += count
            val progress = 97.0 + (copiedBytes.toDouble() / totalBytes) * 2.0
            if (progress.toInt() != lastReportedPercent || copiedBytes >= totalBytes) {
                lastReportedPercent = progress.toInt()
                onProgress(progress.coerceAtMost(99.0))
            }
        }
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun notification(title: String, status: String, progress: Int): Notification =
        NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText(status)
            .setOnlyAlertOnce(true)
            .setOngoing(progress < 100 && status != "Download complete" && status != "Paused")
            .setProgress(100, progress.coerceIn(0, 100), progress == 0)
            .build()

    private fun updateNotification(title: String, status: String, progress: Int) {
        notifications.notify(NOTIFICATION_ID, notification(title, status, progress))
    }

    private fun emit(
        id: String,
        title: String,
        status: String,
        progress: Double,
        location: String? = null,
        error: String? = null
    ) {
        val event = mutableMapOf<String, Any>(
            "id" to id,
            "title" to title,
            "status" to status,
            "progress" to progress.coerceIn(0.0, 100.0)
        )
        jobs[id]?.thumbnail?.takeIf { it.isNotEmpty() }?.let {
            event["thumbnail"] = it
        }
        if (location != null) event["location"] = location
        if (error != null) event["error"] = error
        android.os.Handler(mainLooper).post { eventSink?.success(event) }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.naive.action.START_DOWNLOAD"
        const val ACTION_CANCEL = "com.naive.action.CANCEL_DOWNLOAD"
        const val ACTION_PAUSE = "com.naive.action.PAUSE_DOWNLOAD"
        const val ACTION_RESUME = "com.naive.action.RESUME_DOWNLOAD"
        const val EXTRA_ID = "id"
        const val EXTRA_URL = "url"
        const val EXTRA_TITLE = "title"
        const val EXTRA_THUMBNAIL = "thumbnail"
        const val EXTRA_API_BASE_URL = "api_base_url"
        const val EXTRA_FORMAT = "format"
        private const val CHANNEL_ID = "naive_downloads"
        private const val NOTIFICATION_ID = 731
        private const val JOBS_PREFERENCES = "naive_paused_downloads"
        private const val API_CONNECT_TIMEOUT = 20_000
        private const val API_READ_TIMEOUT = 60_000

        @Volatile
        var eventSink: io.flutter.plugin.common.EventChannel.EventSink? = null
    }
}
