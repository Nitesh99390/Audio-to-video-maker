package com.audiovideomaker.converter.engine

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import java.nio.ByteBuffer

object SilenceGenerator {

    fun silentPacket(config: Mp4Muxer.AudioConfig, mp3Version: Int, mp3Layer: Int): ByteArray {
        return if (config.objectTypeIndication == 0x40) {
            aacSilence(config.sampleRate, config.channels)
        } else {
            mp3Silence(config.sampleRate, config.channels, mp3Version, mp3Layer)
        }
    }

    private fun aacSilence(sampleRate: Int, channels: Int): ByteArray {
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, if (channels == 1) 64_000 else 96_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 65_536)
        }
        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        val packets = ArrayList<ByteArray>()
        try {
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            val info = MediaCodec.BufferInfo()
            val pcmFrame = ByteArray(channels * 2048)
            var loops = 0
            var framesFed = 0
            var inputDone = false
            while (packets.size < 6 && loops < 2000) {
                loops++
                if (!inputDone) {
                    val inIdx = encoder.dequeueInputBuffer(10_000L)
                    if (inIdx >= 0) {
                        if (framesFed >= 8) {
                            encoder.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                (framesFed.toLong() * 1_024_000_000L) / sampleRate,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            inputDone = true
                        } else {
                            val inBuf = encoder.getInputBuffer(inIdx)!!
                            inBuf.clear()
                            inBuf.put(pcmFrame)
                            encoder.queueInputBuffer(
                                inIdx,
                                0,
                                pcmFrame.size,
                                (framesFed.toLong() * 1_024_000_000L) / sampleRate,
                                0
                            )
                            framesFed++
                        }
                    }
                }
                val outIdx = encoder.dequeueOutputBuffer(info, 10_000L)
                if (outIdx >= 0) {
                    if ((info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0 && info.size > 0) {
                        val outBuf = encoder.getOutputBuffer(outIdx)!!
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        val pkt = ByteArray(info.size)
                        outBuf.get(pkt)
                        packets.add(pkt)
                    }
                    encoder.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
            return packets.getOrNull(3) ?: packets.lastOrNull() ?: knownAacSilence(channels)
        } finally {
            try {
                encoder.stop()
            } catch (_: Exception) {
            }
            encoder.release()
        }
    }

    private fun knownAacSilence(channels: Int): ByteArray {
        return if (channels == 1) {
            byteArrayOf(0x01, 0x40, 0x20, 0x06, 0xFF.toByte(), 0x10)
        } else {
            byteArrayOf(0x21, 0x00, 0x49, 0x90.toByte(), 0x02, 0x19, 0x00, 0x23, 0x80.toByte())
        }
    }

    private fun mp3Silence(sampleRate: Int, channels: Int, version: Int, layer: Int): ByteArray {
        val versionBits = when (version) {
            1 -> 3
            2 -> 2
            else -> 0
        }
        val layerBits = 4 - layer
        val srIdx = when (sampleRate) {
            44100, 22050, 11025 -> 0
            48000, 24000, 12000 -> 1
            else -> 2
        }
        val bitrateIdx = if (version == 1) 5 else 8
        val bitrateKbps = if (version == 1) {
            intArrayOf(0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320)[bitrateIdx]
        } else {
            intArrayOf(0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160)[bitrateIdx]
        }
        val factor = if (version == 1) 144 else 72
        val frameSize = (bitrateKbps * 1000 * factor) / sampleRate
        val channelMode = if (channels == 1) 3 else 0

        val b1 = 0xE0 or (versionBits shl 3) or (layerBits shl 1) or 1
        val b2 = (bitrateIdx shl 4) or (srIdx shl 2)
        val b3 = channelMode shl 6

        val frame = ByteArray(frameSize)
        frame[0] = 0xFF.toByte()
        frame[1] = b1.toByte()
        frame[2] = b2.toByte()
        frame[3] = b3.toByte()
        return frame
    }
}
