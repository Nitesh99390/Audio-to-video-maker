package com.audiovideomaker.converter

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.IntentSender
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.audiovideomaker.converter.engine.Converter
import com.audiovideomaker.converter.engine.RenderSpec
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.Locale

class MainActivity : FlutterActivity() {
    private val channelName = "avm/engine"
    private val eventsName = "avm/events"
    private var events: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    private var pendingPick: MethodChannel.Result? = null
    private var pickKind: String = ""
    private var converter: Converter? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private var pendingPermission: ((granted: Boolean) -> Unit)? = null
    private val permissionRequest = 7100

    private var pendingDelete: MethodChannel.Result? = null
    private var pendingDeleteKeys: List<Pair<String?, String?>> = emptyList()
    private var pendingWrite: MethodChannel.Result? = null
    private var pendingWriteAction: (() -> Boolean)? = null
    private val requestDelete = 7003
    private val requestWrite = 7004

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventsName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
                    events = sink
                }

                override fun onCancel(arguments: Any?) {
                    events = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call: MethodCall, result: MethodChannel.Result ->
                when (call.method) {
                    "pickAudio" -> pick("audio", result, call.argument<Boolean>("multiple") ?: false)
                    "pickImage" -> pick("image", result, call.argument<Boolean>("multiple") ?: false)
                    "pickLogo" -> pick("logo", result, false)
                    "copyToCache" -> copyToCache(
                        call.argument<String>("uri") ?: "",
                        call.argument<String>("tag") ?: "preview",
                        result
                    )
                    "convert" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args == null) {
                            result.error("args", "Invalid conversion arguments", null)
                        } else {
                            withPermissions(writePermissions()) { granted ->
                                if (!granted && Build.VERSION.SDK_INT < 29) {
                                    result.error("permission", "Storage permission is required to save the video", null)
                                } else {
                                    startConvert(args, result)
                                }
                            }
                        }
                    }
                    "cancel" -> {
                        converter?.cancelled = true
                        result.success(true)
                    }
                    "listVideos" -> {
                        withPermissions(readVideoPermissions()) { granted ->
                            if (!granted) {
                                result.success(emptyList<Map<String, Any?>>())
                            } else {
                                Thread {
                                    val videos = listVideos()
                                    main.post { result.success(videos) }
                                }.start()
                            }
                        }
                    }
                    "thumbnail" -> thumbnail(
                        call.argument<String>("uri") ?: "",
                        call.argument<String>("path") ?: "",
                        result
                    )
                    "videoInfo" -> {
                        val uri = call.argument<String>("uri")
                        val path = call.argument<String>("path")
                        Thread {
                            val info = videoInfo(uri, path)
                            main.post { result.success(info) }
                        }.start()
                    }
                    "openVideo" -> {
                        openVideo(call.argument<String>("uri"), call.argument<String>("path"))
                        result.success(true)
                    }
                    "shareVideo" -> {
                        shareVideo(call.argument<String>("uri"), call.argument<String>("path"))
                        result.success(true)
                    }
                    "renameVideo" -> renameVideo(
                        call.argument<String>("uri"),
                        call.argument<String>("path"),
                        call.argument<String>("name") ?: "",
                        result
                    )
                    "deleteVideo" -> deleteVideos(
                        listOf(Pair(call.argument<String>("uri"), call.argument<String>("path"))),
                        result
                    )
                    "deleteVideos" -> {
                        val raw = call.argument<List<Map<*, *>>>("items") ?: emptyList()
                        val pairs = raw.map { Pair(it["uri"] as? String, it["path"] as? String) }
                        deleteVideos(pairs, result)
                    }
                    "openFolder" -> {
                        openFolder()
                        result.success(true)
                    }
                    "deviceId" -> result.success(deviceId())
                    "sendEmail" -> {
                        sendEmail(
                            call.argument<String>("to") ?: "",
                            call.argument<String>("subject") ?: "",
                            call.argument<String>("body") ?: ""
                        )
                        result.success(true)
                    }
                    "shareText" -> {
                        shareText(call.argument<String>("text") ?: "")
                        result.success(true)
                    }
                    "saveLog" -> result.success(true)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        converter?.cancelled = true
        keepAwake(false)
        super.onDestroy()
    }

    private fun writePermissions(): Array<String> =
        if (Build.VERSION.SDK_INT < 29) arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) else emptyArray()

    private fun readVideoPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(android.Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            arrayOf(android.Manifest.permission.READ_EXTERNAL_STORAGE)
        }

    private fun withPermissions(perms: Array<String>, action: (Boolean) -> Unit) {
        val missing = perms.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            action(true)
            return
        }
        if (pendingPermission != null) {
            action(false)
            return
        }
        pendingPermission = action
        try {
            ActivityCompat.requestPermissions(this, missing.toTypedArray(), permissionRequest)
        } catch (_: Exception) {
            pendingPermission = null
            action(false)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode == permissionRequest) {
            val callback = pendingPermission
            pendingPermission = null
            val granted = grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            callback?.invoke(granted)
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun copyToCache(uriStr: String, tag: String, result: MethodChannel.Result) {
        Thread {
            try {
                val uri = Uri.parse(uriStr)
                val cleanTag = Regex("[^A-Za-z0-9]").replace(tag, "").ifEmpty { "preview" }
                val outFile = File(cacheDir, "${cleanTag}_${System.currentTimeMillis()}.img")
                cacheDir.listFiles()
                    ?.filter { it.name.startsWith("${cleanTag}_") }
                    ?.forEach { it.delete() }

                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(outFile).use { out ->
                        input.copyTo(out)
                    }
                } ?: throw IllegalStateException("Cannot open input stream")

                main.post { result.success(outFile.absolutePath) }
            } catch (_: Exception) {
                main.post { result.success(null) }
            }
        }.start()
    }

    private fun pick(kind: String, result: MethodChannel.Result, multiple: Boolean) {
        if (pendingPick != null) {
            result.success(null)
            return
        }
        pendingPick = result
        pickKind = kind
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = if (kind == "audio") "*/*" else "image/*"
            if (kind == "audio") {
                putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("audio/*", "video/*", "application/ogg"))
            }
            if (multiple) {
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, if (kind == "audio") 7001 else 7002)
        } catch (e: Exception) {
            pendingPick = null
            result.error("pick", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 7001 || requestCode == 7002) {
            val res = pendingPick ?: return
            pendingPick = null
            if (resultCode != Activity.RESULT_OK || data == null) {
                res.success(null)
                return
            }
            val uris = ArrayList<Uri>()
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) {
                    clip.getItemAt(i).uri?.let { uris.add(it) }
                }
            }
            if (uris.isEmpty()) {
                data.data?.let { uris.add(it) }
            }
            if (uris.isEmpty()) {
                res.success(null)
                return
            }
            for (u in uris) {
                try {
                    contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: Exception) {
                }
            }
            val isAudio = requestCode == 7001
            val kindSnap = pickKind
            Thread {
                val described = uris.mapIndexed { idx, u ->
                    val map = describe(u, isAudio).toMutableMap()
                    if (!isAudio) {
                        val cached = cachePickedImage(u, "${kindSnap}_$idx")
                        if (cached != null) map["cachePath"] = cached
                    }
                    map
                }
                main.post { res.success(described) }
            }.start()
            return
        }

        if (requestCode == requestDelete) {
            val res = pendingDelete ?: return
            val keys = pendingDeleteKeys
            pendingDelete = null
            pendingDeleteKeys = emptyList()
            if (resultCode == Activity.RESULT_OK) {
                Thread {
                    var count = 0
                    for ((u, p) in keys) {
                        var deleted = false
                        if (u != null && u.startsWith("content://")) {
                            try {
                                if (!rowExists(Uri.parse(u))) deleted = true
                            } catch (_: Exception) {
                            }
                        }
                        if (!deleted) {
                            deleted = try {
                                directDelete(u, p)
                            } catch (_: Exception) {
                                false
                            }
                        }
                        if (deleted) {
                            count++
                            dropThumb(u, p)
                        }
                    }
                    main.post { res.success(count) }
                }.start()
            } else {
                res.success(0)
            }
            return
        }

        if (requestCode == requestWrite) {
            val res = pendingWrite ?: return
            val action = pendingWriteAction
            pendingWrite = null
            pendingWriteAction = null
            var ok = false
            if (resultCode == Activity.RESULT_OK && action != null) {
                try {
                    ok = action()
                } catch (_: Exception) {
                }
            }
            res.success(ok)
            return
        }

        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun cachePickedImage(uri: Uri, tag: String): String? {
        return try {
            val dir = File(cacheDir, "picked").apply { mkdirs() }
            val cleanTag = Regex("[^A-Za-z0-9_]").replace(tag, "")
            val outFile = File(dir, "${cleanTag}_${System.currentTimeMillis()}.img")
            contentResolver.openInputStream(uri)?.use { input ->
                java.io.FileOutputStream(outFile).use { out ->
                    input.copyTo(out)
                }
            } ?: return null
            if (outFile.length() > 0L) outFile.absolutePath else null
        } catch (_: Exception) {
            null
        }
    }

    private fun describe(uri: Uri, withDuration: Boolean): Map<String, Any?> {
        var name = uri.lastPathSegment ?: "file"
        var size = 0L
        var durationMs = 0L
        try {
            contentResolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE),
                null,
                null,
                null
            )?.use { c ->
                if (c.moveToFirst()) {
                    c.getString(0)?.let { name = it }
                    if (!c.isNull(1)) size = c.getLong(1)
                }
            }
        } catch (_: Exception) {
        }

        if (withDuration) {
            val mmr = MediaMetadataRetriever()
            try {
                mmr.setDataSource(this, uri)
                durationMs = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            } catch (_: Exception) {
            } finally {
                try { mmr.release() } catch (_: Exception) {}
            }
        }

        return mapOf(
            "uri" to uri.toString(),
            "name" to name,
            "size" to size,
            "durationMs" to durationMs
        )
    }

    private fun startConvert(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val spec = RenderSpec.fromMap(args)
            val existing = converter
            if (existing != null && !existing.finished) {
                result.error("busy", "A conversion is already running", null)
                return
            }
            if (Build.VERSION.SDK_INT < 29 &&
                ContextCompat.checkSelfPermission(this, android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
            ) {
                result.error("permission", "Storage permission is required to save the video", null)
                return
            }
            val conv = Converter(this)
            converter = conv
            result.success(true)
            keepAwake(true)

            val thread = Thread({
                conv.run(spec, object : Converter.Listener {
                    override fun onProgress(percent: Int, stage: String, elapsedMs: Long) {
                        main.post {
                            events?.success(
                                mapOf(
                                    "type" to "progress",
                                    "percent" to percent,
                                    "stage" to stage,
                                    "elapsedMs" to elapsedMs
                                )
                            )
                        }
                    }

                    override fun onDone(path: String, uri: String?, durationMs: Long, sizeBytes: Long, elapsedMs: Long) {
                        main.post {
                            keepAwake(false)
                            clearThumbCache()
                            events?.success(
                                mapOf(
                                    "type" to "done",
                                    "path" to path,
                                    "uri" to uri,
                                    "durationMs" to durationMs,
                                    "size" to sizeBytes,
                                    "elapsedMs" to elapsedMs
                                )
                            )
                        }
                    }

                    override fun onError(message: String) {
                        main.post {
                            keepAwake(false)
                            events?.success(
                                mapOf(
                                    "type" to "error",
                                    "message" to message
                                )
                            )
                        }
                    }
                })
            }, "avm-convert")
            thread.priority = Thread.MAX_PRIORITY
            thread.start()
        } catch (e: Exception) {
            result.error("args", e.message, null)
        }
    }

    private fun keepAwake(on: Boolean) {
        try {
            if (on) {
                window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                if (wakeLock == null) {
                    val pm = getSystemService(POWER_SERVICE) as PowerManager
                    wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "avm:convert").apply {
                        setReferenceCounted(false)
                    }
                }
                wakeLock?.acquire(3 * 60 * 60 * 1000L)
            } else {
                window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                wakeLock?.let { if (it.isHeld) it.release() }
            }
        } catch (_: Exception) {
        }
    }

    private fun clearThumbCache() {
        try {
            File(cacheDir, "thumbs").listFiles()?.forEach { it.delete() }
        } catch (_: Exception) {
        }
    }

    private fun thumbnail(uri: String, path: String, result: MethodChannel.Result) {
        Thread {
            var outPath: String? = null
            try {
                val key = uri.ifEmpty { path }
                val hash = key.hashCode().toString(16)
                val dir = File(cacheDir, "thumbs").apply { mkdirs() }
                val file = File(dir, "t_$hash.jpg")
                if (!file.exists()) {
                    var bmp: Bitmap? = null
                    if (Build.VERSION.SDK_INT >= 29 && uri.startsWith("content://")) {
                        try {
                            bmp = contentResolver.loadThumbnail(Uri.parse(uri), Size(512, 288), null)
                        } catch (_: Exception) {
                        }
                    }
                    if (bmp == null) {
                        val mmr = MediaMetadataRetriever()
                        try {
                            if (uri.startsWith("content://")) {
                                mmr.setDataSource(this, Uri.parse(uri))
                            } else {
                                mmr.setDataSource(path)
                            }
                            bmp = mmr.getFrameAtTime(1_500_000L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                        } finally {
                            try { mmr.release() } catch (_: Exception) {}
                        }
                    }
                    if (bmp != null) {
                        FileOutputStream(file).use { out ->
                            bmp.compress(Bitmap.CompressFormat.JPEG, 82, out)
                        }
                        bmp.recycle()
                    }
                }
                if (file.exists() && file.length() > 0L) {
                    outPath = file.absolutePath
                }
            } catch (_: Exception) {
            }
            main.post { result.success(outPath) }
        }.start()
    }

    private fun videoInfo(uri: String?, path: String?): Map<String, Any?> {
        val map = HashMap<String, Any?>()
        val mmr = MediaMetadataRetriever()
        try {
            if (uri != null && uri.startsWith("content://")) {
                mmr.setDataSource(this, Uri.parse(uri))
            } else if (!path.isNullOrEmpty()) {
                mmr.setDataSource(path)
            } else {
                return map
            }
            map["width"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
            map["height"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
            map["durationMs"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            map["bitrate"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toIntOrNull()
            map["hasAudio"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
        } catch (_: Exception) {
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }
        return map
    }

    private fun renameVideo(uri: String?, path: String?, newName: String, result: MethodChannel.Result) {
        var clean = Regex("[\\\\/:*?\"<>|]").replace(newName, "_").trim()
        if (clean.isEmpty()) {
            result.success(false)
            return
        }
        if (!clean.lowercase(Locale.ROOT).endsWith(".mp4")) {
            clean = "$clean.mp4"
        }

        val isContent = uri != null && uri.startsWith("content://")
        val contentRename: () -> Boolean = {
            val values = ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, clean) }
            contentResolver.update(Uri.parse(uri!!), values, null, null) > 0
        }
        val fileRename: () -> Boolean = {
            if (path.isNullOrEmpty()) {
                false
            } else {
                val src = File(path)
                val dst = File(src.parentFile, clean)
                val ok = src.exists() && src.renameTo(dst)
                if (ok) {
                    MediaScannerConnection.scanFile(
                        this,
                        arrayOf(src.absolutePath, dst.absolutePath),
                        arrayOf("video/mp4", "video/mp4"),
                        null
                    )
                }
                ok
            }
        }

        if (Build.VERSION.SDK_INT >= 29 && isContent) {
            try {
                if (contentRename()) {
                    result.success(true)
                    return
                }
            } catch (e: SecurityException) {
                if (pendingWrite != null) {
                    result.success(false)
                    return
                }
                val sender: IntentSender? = try {
                    if (Build.VERSION.SDK_INT >= 30) {
                        MediaStore.createWriteRequest(contentResolver, listOf(Uri.parse(uri!!))).intentSender
                    } else {
                        (e as? RecoverableSecurityException)?.userAction?.actionIntent?.intentSender
                    }
                } catch (_: Exception) {
                    null
                }
                if (sender != null) {
                    pendingWrite = result
                    pendingWriteAction = contentRename
                    try {
                        @Suppress("DEPRECATION")
                        startIntentSenderForResult(sender, requestWrite, null, 0, 0, 0)
                        return
                    } catch (_: Exception) {
                        pendingWrite = null
                        pendingWriteAction = null
                    }
                }
            } catch (_: Exception) {
            }
            val ok = try { fileRename() } catch (_: Exception) { false }
            result.success(ok)
            return
        }

        val ok = try { fileRename() } catch (_: Exception) { false }
        result.success(ok)
    }

    private fun openFolder() {
        try {
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "video/*")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(Intent.createChooser(intent, "Open videos"))
        } catch (_: Exception) {
        }
    }

    private fun listVideos(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        try {
            val cols = arrayOf(
                MediaStore.Video.Media._ID,
                MediaStore.Video.Media.DISPLAY_NAME,
                MediaStore.Video.Media.SIZE,
                MediaStore.Video.Media.DURATION,
                MediaStore.Video.Media.DATE_ADDED,
                MediaStore.Video.Media.DATA
            )
            val sel = if (Build.VERSION.SDK_INT >= 29) {
                "${MediaStore.Video.Media.RELATIVE_PATH} LIKE ?"
            } else {
                "${MediaStore.Video.Media.DATA} LIKE ?"
            }
            contentResolver.query(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                cols,
                sel,
                arrayOf("%AudioVideoMaker%"),
                "${MediaStore.Video.Media.DATE_ADDED} DESC"
            )?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0)
                    out.add(
                        mapOf(
                            "uri" to ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id).toString(),
                            "name" to c.getString(1),
                            "size" to c.getLong(2),
                            "durationMs" to c.getLong(3),
                            "dateAdded" to (c.getLong(4) * 1000L),
                            "path" to (c.getString(5) ?: "")
                        )
                    )
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    private fun resolveUri(uri: String?, path: String?): Uri? {
        if (uri != null && uri.startsWith("content://")) {
            return Uri.parse(uri)
        }
        if (!path.isNullOrEmpty()) {
            val file = File(path)
            if (file.exists()) {
                return FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            }
        }
        return null
    }

    private fun openVideo(uri: String?, path: String?) {
        val u = resolveUri(uri, path) ?: return
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(u, "video/mp4")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivity(intent)
        } catch (_: Exception) {
            try {
                startActivity(Intent.createChooser(intent, "Open video"))
            } catch (_: Exception) {
            }
        }
    }

    private fun shareVideo(uri: String?, path: String?) {
        val u = resolveUri(uri, path) ?: return
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "video/mp4"
            putExtra(Intent.EXTRA_STREAM, u)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivity(Intent.createChooser(intent, "Share video"))
        } catch (_: Exception) {
        }
    }

    private fun dropThumb(uri: String?, path: String?) {
        try {
            val key = uri?.takeIf { it.isNotEmpty() } ?: path ?: ""
            val dir = File(cacheDir, "thumbs")
            File(dir, "t_${key.hashCode().toString(16)}.jpg").delete()
        } catch (_: Exception) {
        }
    }

    private fun rowExists(uri: Uri): Boolean {
        return try {
            contentResolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), null, null, null)?.use {
                it.moveToFirst()
            } ?: false
        } catch (_: Exception) {
            false
        }
    }

    private fun directDelete(uri: String?, path: String?): Boolean {
        var deleted = false
        if (uri != null && uri.startsWith("content://")) {
            val parsed = Uri.parse(uri)
            if (!rowExists(parsed)) {
                if (!path.isNullOrEmpty()) {
                    try { File(path).delete() } catch (_: Exception) {}
                }
                return true
            }
            if (contentResolver.delete(parsed, null, null) > 0) {
                deleted = true
            }
        }
        if (!deleted && !path.isNullOrEmpty()) {
            val file = File(path)
            if (!file.exists()) return true
            if (file.delete()) {
                try {
                    MediaScannerConnection.scanFile(this, arrayOf(path), arrayOf("video/mp4"), null)
                } catch (_: Exception) {
                }
                if (uri != null && uri.startsWith("content://")) {
                    try { contentResolver.delete(Uri.parse(uri), null, null) } catch (_: Exception) {}
                }
                return true
            }
        }
        return deleted
    }

    private fun deleteVideos(items: List<Pair<String?, String?>>, result: MethodChannel.Result) {
        if (items.isEmpty() || pendingDelete != null) {
            result.success(0)
            return
        }
        Thread {
            var deletedCount = 0
            val needPrompt = ArrayList<Pair<String?, String?>>()
            var recoverable: RecoverableSecurityException? = null

            for ((u, p) in items) {
                try {
                    if (directDelete(u, p)) {
                        deletedCount++
                        dropThumb(u, p)
                    } else if (u != null && u.startsWith("content://")) {
                        needPrompt.add(Pair(u, p))
                    }
                } catch (e: SecurityException) {
                    needPrompt.add(Pair(u, p))
                    if (Build.VERSION.SDK_INT >= 29 && e is RecoverableSecurityException && recoverable == null) {
                        recoverable = e
                    }
                } catch (_: Exception) {
                }
            }

            main.post {
                if (needPrompt.isEmpty()) {
                    result.success(deletedCount)
                    return@post
                }
                val sender: IntentSender? = try {
                    if (Build.VERSION.SDK_INT >= 30) {
                        val uris = needPrompt.mapNotNull { it.first?.let { s -> Uri.parse(s) } }
                        MediaStore.createDeleteRequest(contentResolver, uris).intentSender
                    } else if (Build.VERSION.SDK_INT >= 29) {
                        recoverable?.userAction?.actionIntent?.intentSender
                    } else {
                        null
                    }
                } catch (_: Exception) {
                    null
                }

                if (sender == null) {
                    result.success(deletedCount)
                    return@post
                }

                pendingDeleteKeys = needPrompt
                pendingDelete = object : MethodChannel.Result {
                    override fun success(r: Any?) {
                        result.success(deletedCount + ((r as? Int) ?: 0))
                    }

                    override fun error(code: String, msg: String?, details: Any?) {
                        result.success(deletedCount)
                    }

                    override fun notImplemented() {
                        result.success(deletedCount)
                    }
                }

                try {
                    @Suppress("DEPRECATION")
                    startIntentSenderForResult(sender, requestDelete, null, 0, 0, 0)
                } catch (_: Exception) {
                    pendingDelete = null
                    pendingDeleteKeys = emptyList()
                    result.success(deletedCount)
                }
            }
        }.start()
    }

    private fun deviceId(): String {
        return try {
            Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: "unknown-device"
        } catch (_: Exception) {
            "unknown-device"
        }
    }

    private fun sendEmail(to: String, subject: String, body: String) {
        val intent = Intent(Intent.ACTION_SENDTO).apply {
            data = Uri.parse("mailto:")
            putExtra(Intent.EXTRA_EMAIL, arrayOf(to))
            putExtra(Intent.EXTRA_SUBJECT, subject)
            putExtra(Intent.EXTRA_TEXT, body)
        }
        try {
            startActivity(Intent.createChooser(intent, "Send email"))
        } catch (_: Exception) {
            shareText("To: $to\n$subject\n\n$body")
        }
    }

    private fun shareText(text: String) {
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_TEXT, text)
        }
        try {
            startActivity(Intent.createChooser(intent, "Share"))
        } catch (_: Exception) {
        }
    }
}
