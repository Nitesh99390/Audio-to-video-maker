package com.audiovideomaker.converter.engine

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.BufferedInputStream
import java.nio.ByteBuffer
import java.util.ArrayDeque

interface AudioPacketSource : AutoCloseable {
    val config: Mp4Muxer.AudioConfig
    val durationUs: Long
    val fastPath: Boolean
    val mp3Version: Int get() = 0
    val mp3Layer: Int get() = 0

    fun next(out: Packet): Int

    class Packet {
        var data: ByteArray = ByteArray(16_384)
        var length: Int = 0
    }
}

class Mp3Source(
    context: Context,
    uri: Uri,
    fileSize: Long,
    hintDurationUs: Long
) : AudioPacketSource {
    private val reader: Mp3FrameReader
    override val config: Mp4Muxer.AudioConfig
    override val durationUs: Long
    override val fastPath: Boolean = true
    override val mp3Version: Int
    override val mp3Layer: Int

    init {
        val raw = context.contentResolver.openInputStream(uri)
            ?: throw IllegalStateException("Cannot open MP3 stream")
        val buffered = raw as? BufferedInputStream ?: BufferedInputStream(raw, 1024 * 1024)
        reader = Mp3FrameReader(buffered)
        try {
            val info = reader.open()
            mp3Version = info.mpegVersion
            mp3Layer = info.layer
            config = Mp4Muxer.AudioConfig(
                sampleRate = info.sampleRate,
                channels = info.channels,
                samplesPerFrame = info.samplesPerFrame,
                objectTypeIndication = if (info.mpegVersion == 1) 0x6B else 0x69,
                decoderSpecificInfo = null,
                avgBitrate = info.firstBitrate
            )
            durationUs = when {
                hintDurationUs > 0L -> hintDurationUs
                info.firstBitrate > 0 -> (fileSize * 8_000_000L) / info.firstBitrate
                else -> 0L
            }
        } catch (t: Throwable) {
            reader.close()
            throw t
        }
    }

    override fun next(out: AudioPacketSource.Packet): Int {
        val frame = reader.nextFrame() ?: return -1
        if (out.data.size < frame.length) {
            out.data = ByteArray(frame.length * 2)
        }
        System.arraycopy(frame.data, 0, out.data, 0, frame.length)
        out.length = frame.length
        return frame.length
    }

    override fun close() {
        reader.close()
    }
}

class AacExtractorSource(context: Context, uri: Uri) : AudioPacketSource {
    private val extractor = MediaExtractor()
    override val config: Mp4Muxer.AudioConfig
    override val durationUs: Long
    override val fastPath: Boolean = true
    private val buf: ByteBuffer = ByteBuffer.allocate(262_144)

    init {
        try {
            extractor.setDataSource(context, uri, null)
            val (trackIdx, fmt) = findAudioTrack(extractor)
                ?: throw IllegalStateException("No audio track")
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
            if (!mime.equals(MediaFormat.MIMETYPE_AUDIO_AAC, ignoreCase = true)) {
                throw IllegalStateException("Not AAC")
            }
            extractor.selectTrack(trackIdx)
            val sampleRate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val csd = fmt.getByteBuffer("csd-0")
                ?: throw IllegalStateException("AAC without config")
            val dup = csd.duplicate()
            dup.rewind()
            val csdBytes = ByteArray(dup.remaining())
            dup.get(csdBytes)

            // Detect HE-AAC / SBR (audioObjectType 5 or 29) -> 2048 samples/frame, else 1024
            val audioObjectType = if (csdBytes.isNotEmpty()) (csdBytes[0].toInt() and 0xF8) ushr 3 else 2
            val samplesPerFrame = if (audioObjectType == 5 || audioObjectType == 29) 2048 else 1024

            val bitrate = if (fmt.containsKey(MediaFormat.KEY_BIT_RATE)) {
                fmt.getInteger(MediaFormat.KEY_BIT_RATE)
            } else {
                128_000
            }
            config = Mp4Muxer.AudioConfig(
                sampleRate = sampleRate,
                channels = channels,
                samplesPerFrame = samplesPerFrame,
                objectTypeIndication = 0x40,
                decoderSpecificInfo = csdBytes,
                avgBitrate = bitrate
            )
            durationUs = if (fmt.containsKey(MediaFormat.KEY_DURATION)) {
                fmt.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }
        } catch (t: Throwable) {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            throw t
        }
    }

    override fun next(out: AudioPacketSource.Packet): Int {
        buf.clear()
        val n = extractor.readSampleData(buf, 0)
        if (n < 0) return -1
        if (out.data.size < n) {
            out.data = ByteArray(n * 2)
        }
        buf.rewind()
        buf.get(out.data, 0, n)
        out.length = n
        extractor.advance(); progressed = true
        return n
    }

    override fun close() {
        extractor.release()
    }

    companion object {
        fun findAudioTrack(ex: MediaExtractor): Pair<Int, MediaFormat>? {
            for (i in 0 until ex.trackCount) {
                val fmt = ex.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: ""
                if (mime.startsWith("audio/")) {
                    return Pair(i, fmt)
                }
            }
            return null
        }
    }
}

class TranscodeSource(
    context: Context,
    uri: Uri,
    targetSampleRate: Int = 0,
    targetChannels: Int = 0
) : AudioPacketSource {
    private val extractor = MediaExtractor()
    private var decoder: MediaCodec? = null
    private var encoder: MediaCodec? = null
    override val config: Mp4Muxer.AudioConfig
    override val durationUs: Long
    override val fastPath: Boolean = false

    private val decInfo = MediaCodec.BufferInfo()
    private val encInfo = MediaCodec.BufferInfo()
    private var extractorDone = false
    private var decoderDone = false
    private var encoderDone = false
    private var encoderInputDone = false

    private val pcmQueue = ArrayDeque<ByteArray>()
    private var pcmTimeUs = 0L
    private var pendingPcm: ByteArray? = null
    private var pendingOff = 0
    private var decChannels = -1
    private var decSampleRate = -1
    private var resamplePos = 0.0

    init {
        try {
            extractor.setDataSource(context, uri, null)
            val (trackIdx, fmt) = AacExtractorSource.findAudioTrack(extractor)
                ?: throw IllegalStateException("No audio track")
            extractor.selectTrack(trackIdx)
            val mime = fmt.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Missing audio MIME type")
            val srcRate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val srcChannels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceIn(1, 2)

            val rawOutRate = if (targetSampleRate > 0) targetSampleRate else srcRate
            val outCh = if (targetChannels > 0) targetChannels else srcChannels

            // Snap to valid AAC sample rate so MediaFormat, AudioConfig, and csd-0 always agree
            val aacRates = intArrayOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350)
            var srIdx = aacRates.indexOf(rawOutRate)
            val outRate = if (srIdx >= 0) {
                rawOutRate
            } else {
                srIdx = 4 // 44100 Hz fallback
                44100
            }

            durationUs = if (fmt.containsKey(MediaFormat.KEY_DURATION)) {
                fmt.getLong(MediaFormat.KEY_DURATION)
            } else {
                0L
            }

            val dec = MediaCodec.createDecoderByType(mime)
            decoder = dec
            dec.configure(fmt, null, null, 0)
            dec.start()

            val bitrate = if (outCh == 1) 96_000 else 160_000
            val encFmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, outRate, outCh).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65_536)
            }
            val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder = enc
            enc.configure(encFmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            enc.start()

            val asc = byteArrayOf(
                ((2 shl 3) or (srIdx ushr 1)).toByte(),
                (((srIdx and 1) shl 7) or (outCh shl 3)).toByte()
            )
            config = Mp4Muxer.AudioConfig(
                sampleRate = outRate,
                channels = outCh,
                samplesPerFrame = 1024,
                objectTypeIndication = 0x40,
                decoderSpecificInfo = asc,
                avgBitrate = bitrate
            )
        } catch (t: Throwable) {
            close()
            throw t
        }
    }

    override fun next(out: AudioPacketSource.Packet): Int {
        val enc = encoder ?: return -1
        while (!encoderDone) {
            val outIdx = enc.dequeueOutputBuffer(encInfo, if (encoderInputDone) 5_000L else 0L)
            if (outIdx >= 0) {
                val outBuf = enc.getOutputBuffer(outIdx)!!
                val isConfig = (encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                val isEos = (encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                var result = -2
                if (!isConfig && encInfo.size > 0) {
                    outBuf.position(encInfo.offset)
                    outBuf.limit(encInfo.offset + encInfo.size)
                    if (out.data.size < encInfo.size) {
                        out.data = ByteArray(encInfo.size * 2)
                    }
                    outBuf.get(out.data, 0, encInfo.size)
                    out.length = encInfo.size
                    result = encInfo.size
                }
                enc.releaseOutputBuffer(outIdx, false)
                if (isEos) encoderDone = true
                if (result > 0) return result
                continue
            }
            var progressed = false
            while (feedEncoder()) {
                progressed = true
            }
            if (!decoderDone) {
                if (pumpDecoder()) progressed = true
            }
            if (!progressed && !encoderInputDone) {
                try { Thread.sleep(1) } catch (_: InterruptedException) {}
            }
        }
        return -1
    }

    private fun feedEncoder(): Boolean {
        val enc = encoder ?: return false
        if (encoderInputDone) return false
        if (pendingPcm == null) {
            val nextBuf = pcmQueue.pollFirst()
            pendingPcm = nextBuf
            pendingOff = 0
            if (nextBuf == null) {
                if (!decoderDone) return false
                val inIdx = enc.dequeueInputBuffer(0L)
                if (inIdx < 0) return false
                enc.queueInputBuffer(inIdx, 0, 0, pcmTimeUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                encoderInputDone = true
                return true
            }
        }
        val inIdx = enc.dequeueInputBuffer(0L)
        if (inIdx < 0) return false
        val inBuf = enc.getInputBuffer(inIdx)!!
        val pcm = pendingPcm!!
        val take = minOf(inBuf.capacity(), pcm.size - pendingOff)
        inBuf.clear()
        inBuf.put(pcm, pendingOff, take)
        enc.queueInputBuffer(inIdx, 0, take, pcmTimeUs, 0)
        pcmTimeUs += (take.toLong() * 1_000_000L) / (config.channels * 2L * config.sampleRate)
        pendingOff += take
        if (pendingOff >= pcm.size) {
            pendingPcm = null
        }
        return true
    }

    private fun pumpDecoder(): Boolean {
        var progressed = false
        val dec = decoder ?: return false
        if (!extractorDone) {
            val inIdx = dec.dequeueInputBuffer(0L)
            if (inIdx >= 0) {
                val inBuf = dec.getInputBuffer(inIdx)!!
                val n = extractor.readSampleData(inBuf, 0)
                if (n < 0) {
                    dec.queueInputBuffer(inIdx, 0, 0, 0L, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    extractorDone = true; progressed = true
                } else {
                    dec.queueInputBuffer(inIdx, 0, n, extractor.sampleTime, 0)
                    extractor.advance(); progressed = true
                }
            }
        }
        if (decoderDone) return progressed
        val outIdx = dec.dequeueOutputBuffer(decInfo, 0L)
        if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
            // Refresh actual output format (critical for HE-AAC/SBR streams)
            readDecoderFormat(force = true)
            return true
        }
        if (outIdx < 0) return progressed
        if (decInfo.size > 0) {
            val outBuf = dec.getOutputBuffer(outIdx)!!
            outBuf.position(decInfo.offset)
            outBuf.limit(decInfo.offset + decInfo.size)
            val pcm = ByteArray(decInfo.size)
            outBuf.get(pcm)
            pcmQueue.addLast(resampleIfNeeded(convertChannels(pcm)))
        }
        dec.releaseOutputBuffer(outIdx, false)
        if ((decInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
            decoderDone = true
        }
        return true
    }

    private fun readDecoderFormat(force: Boolean = false) {
        val dec = decoder ?: return false
        if (decChannels < 0 || force) {
            decChannels = try {
                dec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } catch (_: Exception) {
                config.channels
            }
            decSampleRate = try {
                dec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } catch (_: Exception) {
                config.sampleRate
            }
        }
    }

    private fun convertChannels(pcm: ByteArray): ByteArray {
        readDecoderFormat()
        val inCh = decChannels
        val outCh = config.channels
        if (inCh == outCh || inCh <= 0) return pcm
        val frames = pcm.size / (inCh * 2)
        val out = ByteArray(frames * 2 * outCh)
        var outOff = 0
        for (f in 0 until frames) {
            val base = f * 2 * inCh
            if (outCh == 1) {
                var sum = 0
                for (c in 0 until inCh) {
                    val idx = base + c * 2
                    val sample = (pcm[idx + 1].toInt() shl 8) or (pcm[idx].toInt() and 0xFF)
                    sum += sample
                }
                val avg = sum / inCh
                out[outOff] = avg.toByte()
                out[outOff + 1] = (avg shr 8).toByte()
                outOff += 2
            } else {
                for (c in 0 until outCh) {
                    val srcIdx = base + minOf(c, inCh - 1) * 2
                    out[outOff] = pcm[srcIdx]
                    out[outOff + 1] = pcm[srcIdx + 1]
                    outOff += 2
                }
            }
        }
        return out
    }

    private fun resampleIfNeeded(pcm: ByteArray): ByteArray {
        readDecoderFormat()
        val inRate = decSampleRate
        val outRate = config.sampleRate
        if (inRate == outRate || inRate <= 0) return pcm
        val ch = config.channels
        val frames = pcm.size / (ch * 2)
        if (frames < 2) return ByteArray(0)

        val step = inRate.toDouble() / outRate.toDouble()
        val outFrames = ((frames.toDouble() - resamplePos) / step).toInt().coerceAtLeast(0)
        val out = ByteArray(outFrames * 2 * ch)
        var pos = resamplePos
        var outOff = 0
        for (i in 0 until outFrames) {
            val i0 = pos.toInt().coerceIn(0, frames - 1)
            val i1 = minOf(i0 + 1, frames - 1)
            val frac = pos - i0
            for (c in 0 until ch) {
                val off0 = (i0 * ch + c) * 2
                val off1 = (i1 * ch + c) * 2
                val s0 = (pcm[off0].toInt() and 0xFF) or (pcm[off0 + 1].toInt() shl 8)
                val s1 = (pcm[off1].toInt() and 0xFF) or (pcm[off1 + 1].toInt() shl 8)
                val sample = (s0 + (s1 - s0) * frac).toInt().coerceIn(-32768, 32767)
                out[outOff] = sample.toByte()
                out[outOff + 1] = (sample shr 8).toByte()
                outOff += 2
            }
            pos += step
        }
        resamplePos = pos - frames.toDouble()
        return out
    }

    override fun close() {
        try {
            decoder?.stop()
        } catch (_: Exception) {
        }
        try {
            decoder?.release()
        } catch (_: Exception) {
        }
        decoder = null
        try {
            encoder?.stop()
        } catch (_: Exception) {
        }
        try {
            encoder?.release()
        } catch (_: Exception) {
        }
        encoder = null
        try {
            extractor.release()
        } catch (_: Exception) {
        }
    }
}

class ConcatAudioSource(private val sources: List<AudioPacketSource>) : AudioPacketSource {
    private var index = 0
    override val config: Mp4Muxer.AudioConfig = sources.first().config
    override val durationUs: Long = sources.sumOf { it.durationUs }
    override val fastPath: Boolean = sources.all { it.fastPath }
    override val mp3Version: Int get() = sources.first().mp3Version
    override val mp3Layer: Int get() = sources.first().mp3Layer

    override fun next(out: AudioPacketSource.Packet): Int {
        while (index < sources.size) {
            val n = sources[index].next(out)
            if (n >= 0) return n
            sources[index].close()
            index++
        }
        return -1
    }

    override fun close() {
        for (i in index until sources.size) {
            try {
                sources[i].close()
            } catch (_: Exception) {
            }
        }
    }

    companion object {
        fun sameFormat(a: Mp4Muxer.AudioConfig, b: Mp4Muxer.AudioConfig): Boolean {
            if (a.sampleRate != b.sampleRate ||
                a.channels != b.channels ||
                a.objectTypeIndication != b.objectTypeIndication ||
                a.samplesPerFrame != b.samplesPerFrame
            ) {
                return false
            }
            val dsiA = a.decoderSpecificInfo
            val dsiB = b.decoderSpecificInfo
            return if (dsiA != null) {
                dsiB != null && dsiA.contentEquals(dsiB)
            } else {
                dsiB == null
            }
        }
    }
}
