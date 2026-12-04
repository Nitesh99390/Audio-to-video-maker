package com.audiovideomaker.converter.engine

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.Locale
import kotlin.math.max

class Converter(private val context: Context) {

    @Volatile
    var cancelled: Boolean = false

    @Volatile
    var finished: Boolean = false

    interface Listener {
        fun onProgress(percent: Int, stage: String, elapsedMs: Long)
        fun onDone(path: String, uri: String?, durationMs: Long, sizeBytes: Long, elapsedMs: Long)
        fun onError(message: String)
    }

    fun run(spec: RenderSpec, listener: Listener) {
        try {
            runInner(spec, listener)
        } finally {
            finished = true
        }
    }

    private fun runInner(spec: RenderSpec, listener: Listener) {
        val startMs = System.currentTimeMillis()
        var audio: AudioPacketSource? = null
        var raf: RandomAccessFile? = null
        var directPfd: ParcelFileDescriptor? = null
        var directFos: FileOutputStream? = null
        var directMediaUri: Uri? = null
        var directPublicPath: String? = null
        var composer: FrameComposer? = null
        var tmpFile: File? = null

        fun elapsed(): Long = System.currentTimeMillis() - startMs

        fun cleanup(deleteDirect: Boolean = true) {
            try { audio?.close() } catch (_: Exception) {}
            try { directFos?.close() } catch (_: Exception) {}
            try { directPfd?.close() } catch (_: Exception) {}
            if (deleteDirect && directMediaUri != null) {
                try { context.contentResolver.delete(directMediaUri!!, null, null) } catch (_: Exception) {}
            }
            try { raf?.close() } catch (_: Exception) {}
            try { composer?.release() } catch (_: Exception) {}
            try { tmpFile?.delete() } catch (_: Exception) {}
        }

        try {
            if (spec.audios.isEmpty()) {
                throw IllegalArgumentException("No audio selected")
            }

            listener.onProgress(1, "Reading audio", 0L)
            val audioSrc = openAudio(spec.audios)
            audio = audioSrc
            val hintDurationUs = audioSrc.durationUs
            if (cancelled) throw InterruptedException()

            listener.onProgress(3, "Designing frames", elapsed())
            val fc = FrameComposer(context, spec)
            composer = fc

            val fps = spec.fps
            val gopFrames = fps * 10
            val encoder = StillVideoEncoder()
            val mainCount = max(1, spec.images.size)
            val totalPics = mainCount + (if (spec.introEnabled) 1 else 0) + (if (spec.outroEnabled) 1 else 0)
            var encodedPics = 0

            fun encodePic(bmp: Bitmap): StillVideoEncoder.Result {
                val res = encoder.encodeGop(bmp, gopFrames, spec.videoBitrate)
                bmp.recycle()
                encodedPics++
                listener.onProgress(3 + (encodedPics * 7) / totalPics, "Encoding picture $encodedPics/$totalPics", elapsed())
                if (cancelled) throw InterruptedException()
                return res
            }

            val introUs = if (spec.introEnabled) spec.introSeconds * 1_000_000L else 0L
            val outroUs = if (spec.outroEnabled) spec.outroSeconds * 1_000_000L else 0L

            val introRes = if (spec.introEnabled) {
                encodePic(fc.cardFrame(spec.introTitle, spec.introSubtitle, false))
            } else {
                null
            }
            val mainResults = ArrayList<StillVideoEncoder.Result>(mainCount)
            for (i in 0 until mainCount) {
                mainResults.add(encodePic(fc.mainFrame(i)))
            }
            val outroRes = if (spec.outroEnabled) {
                encodePic(fc.cardFrame(spec.outroTitle, spec.outroSubtitle, true))
            } else {
                null
            }

            fc.release()
            composer = null

            val reference = introRes ?: mainResults[0]
            val allResults = buildList {
                if (introRes != null) add(introRes)
                addAll(mainResults)
                if (outroRes != null) add(outroRes)
            }
            for (r in allResults) {
                r.ensureInBandParamSets(reference)
            }

            val slideUs = spec.slideSeconds * 1_000_000L

            // Zero-copy direct MediaStore output on Android 10+ (avoids copying huge 2h–10h MP4 twice!)
            val outChannel = if (Build.VERSION.SDK_INT >= 29) {
                try {
                    val cleanName = sanitizeMp4Name(spec.outputName)
                    val values = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, cleanName)
                        put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                        put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/AudioVideoMaker")
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    }
                    val uri = context.contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                    if (uri != null) {
                        val pfd = context.contentResolver.openFileDescriptor(uri, "rw")
                        if (pfd != null) {
                            val fos = FileOutputStream(pfd.fileDescriptor)
                            // Verify channel is seekable
                            fos.channel.position(0L)
                            directMediaUri = uri
                            directPfd = pfd
                            directFos = fos
                            directPublicPath = "${Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES).absolutePath}/AudioVideoMaker/$cleanName"
                            fos.channel
                        } else {
                            try { context.contentResolver.delete(uri, null, null) } catch (_: Exception) {}
                            null
                        }
                    } else {
                        null
                    }
                } catch (_: Exception) {
                    try { directFos?.close() } catch (_: Exception) {}
                    try { directPfd?.close() } catch (_: Exception) {}
                    if (directMediaUri != null) {
                        try { context.contentResolver.delete(directMediaUri!!, null, null) } catch (_: Exception) {}
                    }
                    directFos = null
                    directPfd = null
                    directMediaUri = null
                    directPublicPath = null
                    null
                }
            } else {
                null
            } ?: run {
                val outTmp = File(context.cacheDir, "avm_${System.currentTimeMillis()}.mp4")
                tmpFile = outTmp
                context.cacheDir.listFiles()
                    ?.filter { it.name.startsWith("avm_") && it.name.endsWith(".mp4") && it.name != outTmp.name }
                    ?.forEach { it.delete() }
                val fileRaf = RandomAccessFile(outTmp, "rw")
                raf = fileRaf
                fileRaf.channel
            }

            val muxer = Mp4Muxer(outChannel)
            val timescale = 1000
            val sampleDelta = timescale / fps
            muxer.start(
                Mp4Muxer.VideoConfig(
                    width = reference.width,
                    height = reference.height,
                    timescale = timescale,
                    sampleDelta = sampleDelta,
                    sps = reference.sps,
                    pps = reference.pps
                ),
                audioSrc.config
            )

            val silencePacket: ByteArray? = if (introUs > 0L || outroUs > 0L) {
                try {
                    SilenceGenerator.silentPacket(audioSrc.config, audioSrc.mp3Version, audioSrc.mp3Layer)
                } catch (e: Exception) {
                    throw IllegalStateException("Cannot create silence for intro/outro: ${e.message}", e)
                }
            } else {
                null
            }

            val audioFrameUs = (audioSrc.config.samplesPerFrame.toLong() * 1_000_000L) / audioSrc.config.sampleRate
            val videoFrameUs = 1_000_000L / fps
            val pkt = AudioPacketSource.Packet()
            val stageLabel = if (audioSrc.fastPath) "Super fast copy" else "Converting audio"

            var outroStartUs = Long.MAX_VALUE
            var videoFrames = 0L
            var currentPic: StillVideoEncoder.Result? = null
            var picSampleIdx = 0
            var chunkTargetUs = 0L
            var audioFrames = 0L
            var lastReportMs = 0L

            fun audioTimeUs(): Long = audioFrames * audioFrameUs

            fun pictureAt(timeUs: Long): StillVideoEncoder.Result {
                if (introRes != null && timeUs < introUs) return introRes
                if (outroRes != null && timeUs >= outroStartUs) return outroRes
                if (mainResults.size == 1) return mainResults[0]
                val idx = (((timeUs - introUs).coerceAtLeast(0L) / slideUs) % mainResults.size).toInt()
                return mainResults[idx]
            }

            fun writeVideoFrame() {
                val pic = pictureAt(videoFrames * videoFrameUs)
                if (pic !== currentPic) {
                    currentPic = pic
                    picSampleIdx = 0
                }
                val sample = pic.samples[picSampleIdx]
                muxer.writeVideoSample(sample.data, 0, sample.data.size, sample.isSync)
                picSampleIdx = (picSampleIdx + 1) % pic.samples.size
                videoFrames++
            }

            fun writeChunkVideo() {
                chunkTargetUs = (videoFrames + gopFrames) * videoFrameUs
                repeat(gopFrames) { writeVideoFrame() }
                muxer.endChunk()
            }

            fun reportProgress(currentUs: Long, totalUs: Long) {
                val now = System.currentTimeMillis()
                if (now - lastReportMs <= 250L) return
                val pct = if (totalUs > 0L) {
                    (10 + (currentUs.coerceAtMost(totalUs) * 85L) / totalUs).toInt().coerceIn(10, 95)
                } else {
                    (10 + ((audioFrames / 200L) % 80L)).toInt().coerceIn(10, 90)
                }
                listener.onProgress(pct, stageLabel, now - startMs)
                lastReportMs = now
            }

            // Phase 1: Intro
            while (audioTimeUs() < introUs) {
                if (cancelled) throw InterruptedException()
                writeChunkVideo()
                var wroteAudio = false
                while (audioTimeUs() < chunkTargetUs && audioTimeUs() < introUs) {
                    val s = silencePacket!!
                    muxer.writeAudioSample(s, 0, s.size)
                    audioFrames++
                    wroteAudio = true
                }
                if (wroteAudio) muxer.endChunk()
            }

            // Phase 2: Main audio
            val totalEstUs = introUs + hintDurationUs + outroUs
            var audioEof = false
            while (!audioEof) {
                if (cancelled) throw InterruptedException()
                writeChunkVideo()
                var wroteAudio = false
                while (audioTimeUs() < chunkTargetUs) {
                    val n = audioSrc.next(pkt)
                    if (n < 0) {
                        audioEof = true
                        break
                    }
                    muxer.writeAudioSample(pkt.data, 0, n)
                    audioFrames++
                    wroteAudio = true
                }
                if (wroteAudio) muxer.endChunk()
                reportProgress(audioTimeUs(), totalEstUs)
            }

            audioSrc.close()
            audio = null

            // Phase 3: Outro
            outroStartUs = audioTimeUs()
            val targetEndUs = outroStartUs + outroUs
            while (audioTimeUs() < targetEndUs) {
                if (cancelled) throw InterruptedException()
                writeChunkVideo()
                var wroteAudio = false
                while (audioTimeUs() < chunkTargetUs && audioTimeUs() < targetEndUs) {
                    val s = silencePacket!!
                    muxer.writeAudioSample(s, 0, s.size)
                    audioFrames++
                    wroteAudio = true
                }
                if (wroteAudio) muxer.endChunk()
            }

            val finalAudioUs = audioTimeUs()
            if (audioFrames == 0L) {
                throw IllegalStateException("No audio frames found in the selected file")
            }

            while (videoFrames * videoFrameUs < finalAudioUs) {
                writeVideoFrame()
            }
            muxer.endChunk()

            listener.onProgress(96, "Finalizing file", elapsed())
            muxer.finish()
            val writtenBytes = muxer.bytesWritten

            val savedPath: String
            val savedUri: String?
            if (directMediaUri != null) {
                directFos?.close()
                directFos = null
                directPfd?.close()
                directPfd = null
                if (cancelled) throw InterruptedException()
                listener.onProgress(99, "Saving to gallery", elapsed())
                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                context.contentResolver.update(directMediaUri!!, doneValues, null, null)
                savedPath = directPublicPath ?: ""
                savedUri = directMediaUri.toString()
                directMediaUri = null
            } else {
                raf?.close()
                raf = null
                if (cancelled) throw InterruptedException()
                listener.onProgress(98, "Saving to gallery", elapsed())
                val pair = try {
                    saveToMovies(tmpFile!!, spec.outputName)
                } catch (e: Exception) {
                    throw IllegalStateException(
                        "Could not save to Movies/AudioVideoMaker: ${e.message ?: "storage permission denied"}",
                        e
                    )
                }
                savedPath = pair.first
                savedUri = pair.second
                tmpFile?.delete()
                tmpFile = null
            }

            val durationMs = finalAudioUs / 1000L
            val fileSize = if (writtenBytes > 0L) writtenBytes else {
                File(savedPath).length().let { if (it > 0L) it else sizeOf(savedUri) }
            }
            listener.onDone(savedPath, savedUri, durationMs, fileSize, elapsed())
        } catch (_: InterruptedException) {
            cleanup(deleteDirect = true)
            listener.onError("Cancelled")
        } catch (_: OutOfMemoryError) {
            cleanup(deleteDirect = true)
            listener.onError("Out of memory. Try a lower quality or a smaller image.")
        } catch (t: Throwable) {
            cleanup(deleteDirect = true)
            listener.onError(t.message ?: t.toString())
        }
    }

    private fun openAudio(uris: List<Uri>): AudioPacketSource {
        if (uris.size == 1) return openOne(uris[0])
        val fastSources = ArrayList<AudioPacketSource>()
        var allFastSame = true
        for (uri in uris) {
            val src = try {
                openOne(uri)
            } catch (_: Exception) {
                allFastSame = false
                null
            } ?: break
            fastSources.add(src)
            if (!src.fastPath || !ConcatAudioSource.sameFormat(fastSources[0].config, src.config)) {
                allFastSame = false
                break
            }
        }
        if (allFastSame && fastSources.size == uris.size) {
            return ConcatAudioSource(fastSources)
        }
        for (s in fastSources) {
            try { s.close() } catch (_: Exception) {}
        }

        val transcoded = ArrayList<AudioPacketSource>(uris.size)
        try {
            val first = TranscodeSource(context, uris[0])
            transcoded.add(first)
            val sr = first.config.sampleRate
            val ch = first.config.channels
            for (i in 1 until uris.size) {
                transcoded.add(TranscodeSource(context, uris[i], sr, ch))
            }
            return ConcatAudioSource(transcoded)
        } catch (t: Throwable) {
            for (s in transcoded) {
                try { s.close() } catch (_: Exception) {}
            }
            throw t
        }
    }

    private fun openOne(uri: Uri): AudioPacketSource {
        val mime = context.contentResolver.getType(uri) ?: ""
        val nameLower = queryName(uri).lowercase(Locale.ROOT)
        val size = querySize(uri)
        var durUs = 0L
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(context, uri)
            val durMs = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
            durUs = durMs * 1000L
        } catch (_: Exception) {
        } finally {
            try { mmr.release() } catch (_: Exception) {}
        }

        if (mime.contains("mpeg") || mime.contains("mp3") || nameLower.endsWith(".mp3")) {
            try {
                return Mp3Source(context, uri, size, durUs)
            } catch (_: Exception) {
            }
        }
        try {
            return AacExtractorSource(context, uri)
        } catch (_: Exception) {
        }
        try {
            return Mp3Source(context, uri, size, durUs)
        } catch (_: Exception) {
        }
        return TranscodeSource(context, uri)
    }

    private fun queryName(uri: Uri): String {
        try {
            context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) return c.getString(0) ?: ""
            }
        } catch (_: Exception) {
        }
        return uri.lastPathSegment ?: ""
    }

    private fun querySize(uri: Uri): Long {
        return try {
            context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: 0L
        } catch (_: Exception) {
            0L
        }
    }

    private fun sizeOf(uri: String?): Long {
        if (uri == null) return 0L
        return try {
            context.contentResolver.openFileDescriptor(Uri.parse(uri), "r")?.use { it.statSize } ?: 0L
        } catch (_: Exception) {
            0L
        }
    }

    private fun sanitizeMp4Name(name: String): String {
        var clean = Regex("[\\\\/:*?\"<>|]").replace(name, "_").trim()
        if (clean.isEmpty()) {
            clean = "video_${System.currentTimeMillis()}"
        }
        if (!clean.lowercase(Locale.ROOT).endsWith(".mp4")) {
            clean = "$clean.mp4"
        }
        return clean
    }

    private fun saveToMovies(tmp: File, name: String): Pair<String, String?> {
        val clean = sanitizeMp4Name(name)
        if (Build.VERSION.SDK_INT >= 29) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, clean)
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/AudioVideoMaker")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("Cannot create output")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(tmp).use { input ->
                        input.copyTo(out, 1024 * 1024)
                    }
                } ?: throw IllegalStateException("Cannot open output stream")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (t: Throwable) {
                try { resolver.delete(uri, null, null) } catch (_: Exception) {}
                throw t
            }
            val publicPath = "${Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES).absolutePath}/AudioVideoMaker/$clean"
            return Pair(publicPath, uri.toString())
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), "AudioVideoMaker")
            dir.mkdirs()
            val outFile = File(dir, clean)
            FileOutputStream(outFile).use { out ->
                FileInputStream(tmp).use { input ->
                    input.copyTo(out, 1024 * 1024)
                }
            }
            MediaScannerConnection.scanFile(context, arrayOf(outFile.absolutePath), arrayOf("video/mp4"), null)
            return Pair(outFile.absolutePath, Uri.fromFile(outFile).toString())
        }
    }
}
