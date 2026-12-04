package com.audiovideomaker.converter.engine

import java.io.InputStream

class Mp3FrameReader(private val input: InputStream) : AutoCloseable {

    class Frame(val data: ByteArray, val length: Int)

    class StreamInfo(
        val sampleRate: Int,
        val channels: Int,
        val samplesPerFrame: Int,
        val mpegVersion: Int,
        val layer: Int,
        val firstBitrate: Int
    )

    class UnsupportedStreamException(msg: String) : Exception(msg)

    private class Header(
        val version: Int,
        val layer: Int,
        val bitrate: Int,
        val sampleRate: Int,
        val channels: Int,
        val samplesPerFrame: Int,
        val frameSize: Int
    )

    private val buf = ByteArray(2 * 1024 * 1024)
    private var bufStart = 0
    private var bufEnd = 0
    private var eof = false
    private var frameBuf = ByteArray(8192)

    lateinit var info: StreamInfo
        private set

    var framesRead: Long = 0L
        private set

    fun open(): StreamInfo {
        skipId3v2()
        val hdr = findNextHeader() ?: throw UnsupportedStreamException("No MPEG audio frames found")
        info = StreamInfo(
            sampleRate = hdr.sampleRate,
            channels = hdr.channels,
            samplesPerFrame = hdr.samplesPerFrame,
            mpegVersion = hdr.version,
            layer = hdr.layer,
            firstBitrate = hdr.bitrate
        )
        return info
    }

    fun nextFrame(): Frame? {
        while (true) {
            val hdr = findNextHeader() ?: return null
            if (hdr.sampleRate != info.sampleRate || hdr.samplesPerFrame != info.samplesPerFrame) {
                throw UnsupportedStreamException("Sample rate changes inside MP3")
            }
            if (!ensure(hdr.frameSize)) return null
            if (frameBuf.size < hdr.frameSize) {
                frameBuf = ByteArray(hdr.frameSize * 2)
            }
            System.arraycopy(buf, bufStart, frameBuf, 0, hdr.frameSize)
            bufStart += hdr.frameSize
            if (framesRead == 0L && isXingOrInfo(frameBuf, hdr)) {
                continue
            }
            framesRead++
            return Frame(frameBuf, hdr.frameSize)
        }
    }

    private fun isXingOrInfo(f: ByteArray, hdr: Header): Boolean {
        val sideInfoSize = when {
            hdr.version == 1 -> if (hdr.channels == 1) 17 else 32
            else -> if (hdr.channels == 1) 9 else 17
        }
        val off = sideInfoSize + 4
        if (off + 4 > hdr.frameSize) return false
        return (f[off] == 'X'.code.toByte() && f[off + 1] == 'i'.code.toByte() &&
                f[off + 2] == 'n'.code.toByte() && f[off + 3] == 'g'.code.toByte()) ||
               (f[off] == 'I'.code.toByte() && f[off + 1] == 'n'.code.toByte() &&
                f[off + 2] == 'f'.code.toByte() && f[off + 3] == 'o'.code.toByte())
    }

    private fun parseHeader(b0: Int, b1: Int, b2: Int, b3: Int): Header? {
        if (b0 != 0xFF || (b1 and 0xE0) != 0xE0) return null
        val versionBits = (b1 shr 3) and 3
        val layerBits = (b1 shr 1) and 3
        if (versionBits == 1 || layerBits == 0) return null

        val version = when (versionBits) {
            3 -> 1
            2 -> 2
            else -> 25
        }
        val layer = 4 - layerBits
        val bitrateIdx = (b2 shr 4) and 0x0F
        val sampleRateIdx = (b2 shr 2) and 3
        val padding = (b2 shr 1) and 1
        if (bitrateIdx == 0 || bitrateIdx == 15 || sampleRateIdx == 3) return null

        val bitrateKbps = bitrateTable(version, layer, bitrateIdx)
        val bitrate = bitrateKbps * 1000
        val sampleRate = when (version) {
            1 -> SR_V1[sampleRateIdx]
            2 -> SR_V2[sampleRateIdx]
            else -> SR_V25[sampleRateIdx]
        }
        val channels = if (((b3 shr 6) and 3) == 3) 1 else 2
        val samplesPerFrame = when {
            layer == 1 -> 384
            layer == 2 || version == 1 -> 1152
            else -> 576
        }
        val frameSize = when (layer) {
            1 -> (((bitrateKbps * 12000) / sampleRate) + padding) * 4
            2 -> ((bitrateKbps * 144000) / sampleRate) + padding
            else -> ((bitrateKbps * if (version == 1) 144000 else 72000) / sampleRate) + padding
        }
        if (frameSize < 24) return null
        return Header(version, layer, bitrate, sampleRate, channels, samplesPerFrame, frameSize)
    }

    private fun bitrateTable(version: Int, layer: Int, idx: Int): Int {
        return if (version == 1) {
            when (layer) {
                1 -> BR_V1_L1[idx]
                2 -> BR_V1_L2[idx]
                else -> BR_V1_L3[idx]
            }
        } else {
            if (layer == 1) BR_V2_L1[idx] else BR_V2_L23[idx]
        }
    }

    private fun findNextHeader(): Header? {
        while (ensure(4)) {
            val hdr = parseHeader(
                buf[bufStart].toInt() and 0xFF,
                buf[bufStart + 1].toInt() and 0xFF,
                buf[bufStart + 2].toInt() and 0xFF,
                buf[bufStart + 3].toInt() and 0xFF
            )
            if (hdr != null) {
                if (ensure(hdr.frameSize + 4)) {
                    val nextOff = bufStart + hdr.frameSize
                    val nextHdr = parseHeader(
                        buf[nextOff].toInt() and 0xFF,
                        buf[nextOff + 1].toInt() and 0xFF,
                        buf[nextOff + 2].toInt() and 0xFF,
                        buf[nextOff + 3].toInt() and 0xFF
                    )
                    val validNext = nextHdr != null &&
                        nextHdr.sampleRate == hdr.sampleRate &&
                        nextHdr.layer == hdr.layer
                    val isId3v1Tag = buf[nextOff] == 'T'.code.toByte() &&
                        buf[nextOff + 1] == 'A'.code.toByte() &&
                        buf[nextOff + 2] == 'G'.code.toByte()
                    if (validNext || isId3v1Tag) {
                        return hdr
                    }
                } else {
                    return if (bufEnd - bufStart >= hdr.frameSize) hdr else null
                }
            }
            bufStart++
        }
        return null
    }

    private fun skipId3v2() {
        while (ensure(10)) {
            if (buf[bufStart] == 'I'.code.toByte() &&
                buf[bufStart + 1] == 'D'.code.toByte() &&
                buf[bufStart + 2] == '3'.code.toByte()
            ) {
                val flags = buf[bufStart + 5].toInt()
                val size = ((buf[bufStart + 6].toInt() and 0x7F) shl 21) or
                    ((buf[bufStart + 7].toInt() and 0x7F) shl 14) or
                    ((buf[bufStart + 8].toInt() and 0x7F) shl 7) or
                    (buf[bufStart + 9].toInt() and 0x7F)
                val total = size + if ((flags and 0x10) != 0) 20 else 10
                skip(total)
            } else {
                break
            }
        }
    }

    private fun skip(n: Int) {
        var remaining = n
        while (remaining > 0) {
            if (bufEnd - bufStart == 0 && !fill()) return
            val take = minOf(remaining, bufEnd - bufStart)
            bufStart += take
            remaining -= take
        }
    }

    private fun ensure(n: Int): Boolean {
        if (n > buf.size) return false
        while (bufEnd - bufStart < n) {
            if (!fill()) return false
        }
        return true
    }

    private fun fill(): Boolean {
        if (eof) return false
        if (bufStart > 0) {
            System.arraycopy(buf, bufStart, buf, 0, bufEnd - bufStart)
            bufEnd -= bufStart
            bufStart = 0
        }
        val read = input.read(buf, bufEnd, buf.size - bufEnd)
        if (read <= 0) {
            eof = true
            return false
        }
        bufEnd += read
        return true
    }

    override fun close() {
        try {
            input.close()
        } catch (_: Exception) {
        }
    }

    companion object {
        private val SR_V1 = intArrayOf(44100, 48000, 32000)
        private val SR_V2 = intArrayOf(22050, 24000, 16000)
        private val SR_V25 = intArrayOf(11025, 12000, 8000)
        private val BR_V1_L1 = intArrayOf(0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448)
        private val BR_V1_L2 = intArrayOf(0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384)
        private val BR_V1_L3 = intArrayOf(0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320)
        private val BR_V2_L1 = intArrayOf(0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256)
        private val BR_V2_L23 = intArrayOf(0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160)
    }
}
