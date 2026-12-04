package com.audiovideomaker.converter.engine

import android.graphics.Bitmap
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min

class StillVideoEncoder {

    class Sample(var data: ByteArray, val isSync: Boolean)

    class Result(
        val width: Int,
        val height: Int,
        val sps: ByteArray,
        val pps: ByteArray,
        val samples: List<Sample>
    ) {
        fun ensureInBandParamSets(reference: Result) {
            if (this === reference) return
            if (sps.contentEquals(reference.sps) && pps.contentEquals(reference.pps)) return
            val syncSample = samples.firstOrNull { it.isSync } ?: return
            val out = ByteArrayOutputStream(syncSample.data.size + sps.size + pps.size + 8)
            for (nal in arrayOf(sps, pps)) {
                out.write(
                    byteArrayOf(
                        (nal.size ushr 24).toByte(),
                        (nal.size ushr 16).toByte(),
                        (nal.size ushr 8).toByte(),
                        nal.size.toByte()
                    )
                )
                out.write(nal)
            }
            out.write(syncSample.data)
            syncSample.data = out.toByteArray()
        }
    }

    private class Yuv(val y: ByteArray, val u: ByteArray, val v: ByteArray)

    fun encodeGop(bitmap: Bitmap, gopFrames: Int, bitrate: Int): Result {
        val w = bitmap.width and -2
        val h = bitmap.height and -2
        val yuv = toYuv420(bitmap, w, h)
        var lastError: Exception? = null
        for (codecName in candidateEncoders()) {
            try {
                return encodeWith(codecName, w, h, yuv, gopFrames, bitrate)
            } catch (e: Exception) {
                lastError = e
            }
        }
        throw lastError ?: IllegalStateException("No H.264 encoder available")
    }

    private fun candidateEncoders(): List<String?> {
        val result = ArrayList<String?>()
        result.add(null)
        try {
            val infos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            for (info in infos) {
                if (!info.isEncoder) continue
                if (info.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true) }) {
                    val name = info.name
                    if (name.contains("google", ignoreCase = true) || name.startsWith("c2.android", ignoreCase = true)) {
                        result.add(name)
                    }
                }
            }
        } catch (_: Exception) {
        }
        return result
    }

    private fun toYuv420(bmp: Bitmap, w: Int, h: Int): Yuv {
        val size = w * h
        val pixels = IntArray(size)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)
        val yPlane = ByteArray(size)
        val uvW = w / 2
        val uvSize = (h / 2) * uvW
        val uPlane = ByteArray(uvSize)
        val vPlane = ByteArray(uvSize)

        var idx = 0
        for (row in 0 until h) {
            for (col in 0 until w) {
                val p = pixels[idx]
                val r = (p shr 16) and 0xFF
                val g = (p shr 8) and 0xFF
                val b = p and 0xFF
                yPlane[idx] = ((((r * 66 + g * 129 + b * 25 + 128) shr 8) + 16).coerceIn(16, 235)).toByte()
                if ((row and 1) == 0 && (col and 1) == 0) {
                    val uvIdx = (row / 2) * uvW + (col / 2)
                    uPlane[uvIdx] = ((((r * -38 - g * 74 + b * 112 + 128) shr 8) + 128).coerceIn(16, 240)).toByte()
                    vPlane[uvIdx] = ((((r * 112 - g * 94 - b * 18 + 128) shr 8) + 128).coerceIn(16, 240)).toByte()
                }
                idx++
            }
        }
        return Yuv(yPlane, uPlane, vPlane)
    }

    private fun encodeWith(
        codecName: String?,
        w: Int,
        h: Int,
        yuv: Yuv,
        gopFrames: Int,
        bitrate: Int
    ): Result {
        val fps = 10
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, max(1, gopFrames / fps))
        }
        val codec = if (codecName == null) {
            MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        } else {
            MediaCodec.createByCodecName(codecName)
        }

        val samples = ArrayList<Sample>()
        var sps: ByteArray? = null
        var pps: ByteArray? = null

        try {
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val info = MediaCodec.BufferInfo()
            val frameDurationUs = 1_000_000L / fps
            val yuvBytes = (w * h * 3) / 2
            var inputFrames = 0
            var inputDone = false
            var outputDone = false
            var stallCount = 0

            while (!outputDone) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(10_000L)
                    if (inIdx >= 0) {
                        if (inputFrames >= gopFrames) {
                            codec.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                inputFrames * frameDurationUs,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            val img = codec.getInputImage(inIdx)
                                ?: throw IllegalStateException("Encoder has no flexible input image")
                            fillImage(img, yuv, w, h)
                            codec.queueInputBuffer(
                                inIdx,
                                0,
                                yuvBytes,
                                inputFrames * frameDurationUs,
                                0
                            )
                            inputFrames++
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, 10_000L)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val outFmt = codec.outputFormat
                    outFmt.getByteBuffer("csd-0")?.let { buf ->
                        val (s, p) = extractParamSets(toArray(buf))
                        if (s != null) sps = s
                        if (p != null) pps = p
                    }
                    outFmt.getByteBuffer("csd-1")?.let { buf ->
                        val (s, p) = extractParamSets(toArray(buf))
                        if (s != null) sps = s
                        if (p != null) pps = p
                    }
                } else if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)!!
                    outBuf.position(info.offset)
                    outBuf.limit(info.offset + info.size)
                    val bytes = ByteArray(info.size)
                    outBuf.get(bytes)

                    if ((info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        val (s, p) = extractParamSets(bytes)
                        if (s != null) sps = s
                        if (p != null) pps = p
                    } else if (info.size > 0) {
                        val nals = splitAnnexB(bytes)
                        var isSync = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                        val avcc = ByteArrayOutputStream()
                        for (nal in nals) {
                            val nalType = nal[0].toInt() and 0x1F
                            when (nalType) {
                                7 -> { sps = nal; continue }
                                8 -> { pps = nal; continue }
                                6, 9 -> continue
                                5 -> isSync = true
                            }
                            avcc.write(
                                byteArrayOf(
                                    (nal.size ushr 24).toByte(),
                                    (nal.size ushr 16).toByte(),
                                    (nal.size ushr 8).toByte(),
                                    nal.size.toByte()
                                )
                            )
                            avcc.write(nal)
                        }
                        if (avcc.size() > 0) {
                            samples.add(Sample(avcc.toByteArray(), isSync))
                        }
                    }

                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputDone = true
                    }
                    stallCount = 0
                } else if (inputDone) {
                    stallCount++
                    if (stallCount > 400) {
                        outputDone = true
                    }
                }
            }
        } finally {
            try {
                codec.stop()
            } catch (_: Exception) {
            }
            codec.release()
        }

        val finalSps = sps ?: throw IllegalStateException("Encoder did not produce SPS")
        val finalPps = pps ?: throw IllegalStateException("Encoder did not produce PPS")
        val firstSync = samples.indexOfFirst { it.isSync }
        if (firstSync < 0) throw IllegalStateException("Encoder did not produce a key frame")

        val gop = ArrayList<Sample>()
        for (i in firstSync until samples.size) {
            if (i != firstSync && samples[i].isSync) break
            gop.add(samples[i])
        }
        return Result(w, h, finalSps, finalPps, gop)
    }

    private fun fillImage(image: Image, yuv: Yuv, w: Int, h: Int) {
        val planes = image.planes
        copyPlane(planes[0], yuv.y, w, h)
        copyPlane(planes[1], yuv.u, w / 2, h / 2)
        copyPlane(planes[2], yuv.v, w / 2, h / 2)
    }

    private fun copyPlane(plane: Image.Plane, src: ByteArray, w: Int, h: Int) {
        val buf = plane.buffer
        val rowStride = plane.rowStride
        val pixelStride = plane.pixelStride
        if (pixelStride == 1) {
            for (r in 0 until h) {
                buf.position(r * rowStride)
                buf.put(src, r * w, w)
            }
            return
        }
        val rowBuf = ByteArray(rowStride)
        for (r in 0 until h) {
            val rowOff = r * rowStride
            buf.position(rowOff)
            val avail = min(rowStride, buf.remaining())
            buf.get(rowBuf, 0, avail)
            for (c in 0 until w) {
                val dstIdx = c * pixelStride
                if (dstIdx < avail) {
                    rowBuf[dstIdx] = src[r * w + c]
                }
            }
            buf.position(rowOff)
            buf.put(rowBuf, 0, avail)
        }
    }

    private fun toArray(b: ByteBuffer): ByteArray {
        val dup = b.duplicate()
        dup.rewind()
        val arr = ByteArray(dup.remaining())
        dup.get(arr)
        return arr
    }

    private fun extractParamSets(bytes: ByteArray): Pair<ByteArray?, ByteArray?> {
        var sps: ByteArray? = null
        var pps: ByteArray? = null
        for (nal in splitAnnexB(bytes)) {
            when (nal[0].toInt() and 0x1F) {
                7 -> sps = nal
                8 -> pps = nal
            }
        }
        return Pair(sps, pps)
    }

    private fun splitAnnexB(data: ByteArray): List<ByteArray> {
        val starts = ArrayList<Int>()
        var i = 0
        while (i + 3 <= data.size) {
            if (data[i] == 0.toByte() && data[i + 1] == 0.toByte()) {
                if (data[i + 2] == 1.toByte()) {
                    starts.add(i + 3)
                    i += 3
                    continue
                } else if (i + 4 <= data.size && data[i + 2] == 0.toByte() && data[i + 3] == 1.toByte()) {
                    starts.add(i + 4)
                    i += 4
                    continue
                }
            }
            i++
        }
        if (starts.isEmpty()) {
            return if (data.isNotEmpty()) listOf(data) else emptyList()
        }
        val result = ArrayList<ByteArray>()
        for (idx in starts.indices) {
            val start = starts[idx]
            var end = if (idx + 1 < starts.size) starts[idx + 1] else data.size
            if (idx + 1 < starts.size) {
                end = if (end - 4 >= start && data[end - 4] == 0.toByte()) end - 4 else end - 3
            }
            while (end > start && data[end - 1] == 0.toByte()) {
                end--
            }
            if (end > start) {
                result.add(data.copyOfRange(start, end))
            }
        }
        return result
    }
}
