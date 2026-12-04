package com.audiovideomaker.converter.engine

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import kotlin.math.max
import kotlin.math.min

class Mp4Muxer(private val channel: FileChannel) {

    class VideoConfig(
        val width: Int,
        val height: Int,
        val timescale: Int,
        val sampleDelta: Int,
        val sps: ByteArray,
        val pps: ByteArray
    )

    class AudioConfig(
        val sampleRate: Int,
        val channels: Int,
        val samplesPerFrame: Int,
        val objectTypeIndication: Int,
        val decoderSpecificInfo: ByteArray?,
        val avgBitrate: Int
    )

    class IntList {
        private var data = IntArray(1024)
        var size: Int = 0
            private set

        fun add(v: Int) {
            if (size == data.size) {
                data = data.copyOf(data.size * 2)
            }
            data[size++] = v
        }

        operator fun get(i: Int): Int = data[i]
        operator fun set(i: Int, v: Int) { data[i] = v }
    }

    class LongList {
        private var data = LongArray(1024)
        var size: Int = 0
            private set

        fun add(v: Long) {
            if (size == data.size) {
                data = data.copyOf(data.size * 2)
            }
            data[size++] = v
        }

        operator fun get(i: Int): Long = data[i]
    }

    private class Track {
        val sizes = IntList()
        val chunkOffsets = LongList()
        val chunkSampleCounts = IntList()
        val syncSamples = IntList()
        val durationRunCounts = IntList()
        val durationRunDeltas = IntList()
        var totalDurationTicks: Long = 0L
        var sampleCount: Int = 0
        var currentChunkCount: Int = 0
        var allSameSize: Boolean = true
        var firstSize: Int = -1

        fun addDuration(delta: Int) {
            val n = durationRunDeltas.size
            if (n > 0 && durationRunDeltas[n - 1] == delta) {
                durationRunCounts[n - 1] = durationRunCounts[n - 1] + 1
            } else {
                durationRunCounts.add(1)
                durationRunDeltas.add(delta)
            }
            totalDurationTicks += delta.toLong()
        }
    }

    private val videoTrack = Track()
    private val audioTrack = Track()
    private lateinit var videoConfig: VideoConfig
    private lateinit var audioConfig: AudioConfig
    private val writeBuffer: ByteBuffer = ByteBuffer.allocateDirect(4 * 1024 * 1024)
    private var position: Long = 0L
    private var mdatHeaderOffset: Long = 0L
    private var mdatDataStart: Long = 0L
    private var currentTrack: Track? = null
    private var started: Boolean = false

    val bytesWritten: Long get() = position

    val videoDurationMs: Long
        get() = (videoTrack.totalDurationTicks * 1000L) / videoConfig.timescale

    val audioDurationUs: Long
        get() = (audioTrack.totalDurationTicks * 1_000_000L) / audioConfig.sampleRate

    fun start(video: VideoConfig, audio: AudioConfig) {
        videoConfig = video
        audioConfig = audio

        val ftyp = box("ftyp") {
            writeBytes("isom".toByteArray(Charsets.UTF_8))
            writeInt(512)
            writeBytes("isom".toByteArray(Charsets.UTF_8))
            writeBytes("iso2".toByteArray(Charsets.UTF_8))
            writeBytes("avc1".toByteArray(Charsets.UTF_8))
            writeBytes("mp41".toByteArray(Charsets.UTF_8))
        }
        write(ftyp)

        mdatHeaderOffset = position
        val mdatHdr = ByteArray(16)
        ByteBuffer.wrap(mdatHdr)
            .putInt(1)
            .put("mdat".toByteArray(Charsets.UTF_8))
            .putLong(0L)
        write(mdatHdr)
        mdatDataStart = position
        started = true
    }

    fun writeVideoSample(
        data: ByteArray,
        offset: Int,
        length: Int,
        isSync: Boolean,
        durationTicks: Int = videoConfig.sampleDelta
    ) {
        writeSample(videoTrack, data, offset, length, isSync)
        videoTrack.addDuration(durationTicks)
    }

    fun writeAudioSample(data: ByteArray, offset: Int, length: Int) {
        writeSample(audioTrack, data, offset, length, false)
        audioTrack.addDuration(audioConfig.samplesPerFrame)
    }

    fun endChunk() {
        closeCurrentChunk()
        currentTrack = null
    }

    private fun closeCurrentChunk() {
        val t = currentTrack ?: return
        if (t.currentChunkCount > 0) {
            t.chunkSampleCounts.add(t.currentChunkCount)
            t.currentChunkCount = 0
        }
    }

    private fun writeSample(track: Track, data: ByteArray, offset: Int, length: Int, isSync: Boolean) {
        check(started)
        if (currentTrack !== track) {
            closeCurrentChunk()
            track.chunkOffsets.add(position)
            currentTrack = track
        }
        track.sizes.add(length)
        if (track.firstSize < 0) {
            track.firstSize = length
        } else if (track.firstSize != length) {
            track.allSameSize = false
        }
        track.sampleCount++
        track.currentChunkCount++
        if (isSync) {
            track.syncSamples.add(track.sampleCount)
        }
        write(data, offset, length)
    }

    fun finish() {
        closeCurrentChunk()
        currentTrack = null
        check(videoTrack.chunkOffsets.size == videoTrack.chunkSampleCounts.size) { "video chunk table mismatch" }
        check(audioTrack.chunkOffsets.size == audioTrack.chunkSampleCounts.size) { "audio chunk table mismatch" }
        flush()

        val mdatSizeBuf = ByteBuffer.allocate(8).putLong(position - mdatHeaderOffset)
        mdatSizeBuf.flip()
        channel.position(mdatHeaderOffset + 8)
        while (mdatSizeBuf.hasRemaining()) {
            channel.write(mdatSizeBuf)
        }

        channel.position(position)
        write(buildMoov())
        flush()
        channel.force(true)
    }

    private fun buildMoov(): ByteArray {
        val vTicks = videoTrack.totalDurationTicks
        val aTicks = audioTrack.totalDurationTicks
        val vDurMs = (vTicks * 1000L) / videoConfig.timescale
        val aDurMs = (aTicks * 1000L) / audioConfig.sampleRate
        val movieDurMs = max(vDurMs, aDurMs)
        val now = 2082844800L + (System.currentTimeMillis() / 1000L)

        return box("moov") {
            writeBytes(fullBox("mvhd", 1, 0) {
                writeLong(now)
                writeLong(now)
                writeInt(1000)
                writeLong(movieDurMs)
                writeInt(0x00010000)
                writeShort(0x0100)
                writeShort(0)
                writeInt(0)
                writeInt(0)
                writeMatrix()
                repeat(6) { writeInt(0) }
                writeInt(3)
            })
            writeBytes(buildVideoTrak(now, vDurMs, vTicks))
            writeBytes(buildAudioTrak(now, aDurMs, aTicks))
            writeBytes(box("udta") {
                writeBytes(fullBox("meta", 0, 0) {
                    writeBytes(hdlr("mdir", ""))
                    writeBytes(box("ilst") {
                        writeBytes(box("\u00A9too") {
                            writeBytes(box("data") {
                                writeInt(1)
                                writeInt(0)
                                writeBytes("Audio Video Maker Pro".toByteArray(Charsets.UTF_8))
                            })
                        })
                    })
                })
            })
        }
    }

    private fun buildVideoTrak(now: Long, durMs: Long, durTicks: Long): ByteArray = box("trak") {
        writeBytes(fullBox("tkhd", 1, 3) {
            writeLong(now)
            writeLong(now)
            writeInt(1)
            writeInt(0)
            writeLong(durMs)
            writeLong(0L)
            writeShort(0)
            writeShort(0)
            writeShort(0)
            writeShort(0)
            writeMatrix()
            writeInt(videoConfig.width shl 16)
            writeInt(videoConfig.height shl 16)
        })
        writeBytes(box("mdia") {
            writeBytes(fullBox("mdhd", 1, 0) {
                writeLong(now)
                writeLong(now)
                writeInt(videoConfig.timescale)
                writeLong(durTicks)
                writeShort(0x55C4)
                writeShort(0)
            })
            writeBytes(hdlr("vide", "VideoHandler"))
            writeBytes(box("minf") {
                writeBytes(fullBox("vmhd", 0, 1) {
                    writeShort(0)
                    writeShort(0)
                    writeShort(0)
                    writeShort(0)
                })
                writeBytes(dinf())
                writeBytes(box("stbl") {
                    writeBytes(fullBox("stsd", 0, 0) {
                        writeInt(1)
                        writeBytes(box("avc1") {
                            repeat(6) { writeByte(0) }
                            writeShort(1)
                            writeShort(0)
                            writeShort(0)
                            repeat(3) { writeInt(0) }
                            writeShort(videoConfig.width)
                            writeShort(videoConfig.height)
                            writeInt(0x00480000)
                            writeInt(0x00480000)
                            writeInt(0)
                            writeShort(1)
                            repeat(32) { writeByte(0) }
                            writeShort(24)
                            writeShort(-1)
                            writeBytes(box("avcC") {
                                val sps = videoConfig.sps
                                val pps = videoConfig.pps
                                writeByte(1)
                                writeByte(sps[1].toInt())
                                writeByte(sps[2].toInt())
                                writeByte(sps[3].toInt())
                                writeByte(0xFF)
                                writeByte(0xE1)
                                writeShort(sps.size)
                                writeBytes(sps)
                                writeByte(1)
                                writeShort(pps.size)
                                writeBytes(pps)
                            })
                        })
                    })
                    writeBytes(stts(videoTrack))
                    writeBytes(stss(videoTrack))
                    writeBytes(stsc(videoTrack))
                    writeBytes(stsz(videoTrack))
                    writeBytes(co64(videoTrack))
                })
            })
        })
    }

    private fun buildAudioTrak(now: Long, durMs: Long, durTicks: Long): ByteArray = box("trak") {
        writeBytes(fullBox("tkhd", 1, 3) {
            writeLong(now)
            writeLong(now)
            writeInt(2)
            writeInt(0)
            writeLong(durMs)
            writeLong(0L)
            writeShort(0)
            writeShort(0)
            writeShort(0x0100)
            writeShort(0)
            writeMatrix()
            writeInt(0)
            writeInt(0)
        })
        writeBytes(box("mdia") {
            writeBytes(fullBox("mdhd", 1, 0) {
                writeLong(now)
                writeLong(now)
                writeInt(audioConfig.sampleRate)
                writeLong(durTicks)
                writeShort(0x55C4)
                writeShort(0)
            })
            writeBytes(hdlr("soun", "SoundHandler"))
            writeBytes(box("minf") {
                writeBytes(fullBox("smhd", 0, 0) {
                    writeShort(0)
                    writeShort(0)
                })
                writeBytes(dinf())
                writeBytes(box("stbl") {
                    writeBytes(fullBox("stsd", 0, 0) {
                        writeInt(1)
                        writeBytes(box("mp4a") {
                            repeat(6) { writeByte(0) }
                            writeShort(1)
                            writeShort(0)
                            writeShort(0)
                            writeInt(0)
                            writeShort(audioConfig.channels)
                            writeShort(16)
                            writeShort(0)
                            writeShort(0)
                            writeInt(min(audioConfig.sampleRate, 65535) shl 16)
                            writeBytes(esds())
                        })
                    })
                    writeBytes(stts(audioTrack))
                    writeBytes(stsc(audioTrack))
                    writeBytes(stsz(audioTrack))
                    writeBytes(co64(audioTrack))
                })
            })
        })
    }

    private fun esds(): ByteArray = fullBox("esds", 0, 0) {
        val dsi = audioConfig.decoderSpecificInfo
        val dsiBlockLen = if (dsi != null) dsi.size + 5 else 0
        writeByte(0x03)
        writeDescLen(dsiBlockLen + 27)
        writeShort(0)
        writeByte(0)
        writeByte(0x04)
        writeDescLen(dsiBlockLen + 13)
        writeByte(audioConfig.objectTypeIndication)
        writeByte(0x15)
        writeByte(0)
        writeShort(0)
        val br = audioConfig.avgBitrate.coerceAtLeast(0)
        writeInt(br)
        writeInt(br)
        if (dsi != null) {
            writeByte(0x05)
            writeDescLen(dsi.size)
            writeBytes(dsi)
        }
        writeByte(0x06)
        writeDescLen(1)
        writeByte(0x02)
    }

    private fun DataOutputStream.writeMatrix() {
        writeInt(0x00010000); writeInt(0); writeInt(0)
        writeInt(0); writeInt(0x00010000); writeInt(0)
        writeInt(0); writeInt(0); writeInt(0x40000000)
    }

    private fun DataOutputStream.writeDescLen(len: Int) {
        writeByte(((len shr 21) and 0x7F) or 0x80)
        writeByte(((len shr 14) and 0x7F) or 0x80)
        writeByte(((len shr 7) and 0x7F) or 0x80)
        writeByte(len and 0x7F)
    }

    private fun hdlr(type: String, name: String): ByteArray = fullBox("hdlr", 0, 0) {
        writeInt(0)
        writeBytes(type.toByteArray(Charsets.UTF_8))
        repeat(3) { writeInt(0) }
        writeBytes(name.toByteArray(Charsets.UTF_8))
        writeByte(0)
    }

    private fun dinf(): ByteArray = box("dinf") {
        writeBytes(fullBox("dref", 0, 0) {
            writeInt(1)
            writeBytes(fullBox("url ", 0, 1) {})
        })
    }

    private fun stts(track: Track): ByteArray = fullBox("stts", 0, 0) {
        val n = track.durationRunCounts.size
        writeInt(n)
        for (i in 0 until n) {
            writeInt(track.durationRunCounts[i])
            writeInt(track.durationRunDeltas[i])
        }
    }

    private fun stss(track: Track): ByteArray = fullBox("stss", 0, 0) {
        val n = track.syncSamples.size
        writeInt(n)
        for (i in 0 until n) {
            writeInt(track.syncSamples[i])
        }
    }

    private fun stsc(track: Track): ByteArray {
        val firstChunks = IntList()
        val samplesPerChunk = IntList()
        var lastCount = -1
        for (i in 0 until track.chunkSampleCounts.size) {
            val cnt = track.chunkSampleCounts[i]
            if (cnt != lastCount) {
                firstChunks.add(i + 1)
                samplesPerChunk.add(cnt)
                lastCount = cnt
            }
        }
        return fullBox("stsc", 0, 0) {
            writeInt(firstChunks.size)
            for (i in 0 until firstChunks.size) {
                writeInt(firstChunks[i])
                writeInt(samplesPerChunk[i])
                writeInt(1)
            }
        }
    }

    private fun stsz(track: Track): ByteArray = fullBox("stsz", 0, 0) {
        if (track.allSameSize && track.sampleCount > 0) {
            writeInt(track.firstSize)
            writeInt(track.sampleCount)
        } else {
            writeInt(0)
            writeInt(track.sampleCount)
            for (i in 0 until track.sizes.size) {
                writeInt(track.sizes[i])
            }
        }
    }

    private fun co64(track: Track): ByteArray = fullBox("co64", 0, 0) {
        val n = track.chunkOffsets.size
        writeInt(n)
        for (i in 0 until n) {
            writeLong(track.chunkOffsets[i])
        }
    }

    private fun write(data: ByteArray, offset: Int = 0, length: Int = data.size) {
        var off = offset
        var rem = length
        while (rem > 0) {
            if (!writeBuffer.hasRemaining()) flush()
            val take = min(rem, writeBuffer.remaining())
            writeBuffer.put(data, off, take)
            off += take
            rem -= take
        }
        position += length.toLong()
    }

    private fun flush() {
        writeBuffer.flip()
        while (writeBuffer.hasRemaining()) {
            channel.write(writeBuffer)
        }
        writeBuffer.clear()
    }

    private inline fun box(type: String, body: DataOutputStream.() -> Unit): ByteArray {
        val baos = ByteArrayOutputStream()
        val dos = DataOutputStream(baos)
        dos.writeInt(0)
        dos.writeBytes(type)
        dos.body()
        dos.flush()
        val arr = baos.toByteArray()
        ByteBuffer.wrap(arr).putInt(arr.size)
        return arr
    }

    private inline fun fullBox(type: String, version: Int, flags: Int, body: DataOutputStream.() -> Unit): ByteArray {
        val baos = ByteArrayOutputStream()
        val dos = DataOutputStream(baos)
        dos.writeInt(0)
        dos.writeBytes(type)
        dos.writeInt((version shl 24) or (flags and 0x00FFFFFF))
        dos.body()
        dos.flush()
        val arr = baos.toByteArray()
        ByteBuffer.wrap(arr).putInt(arr.size)
        return arr
    }

    private fun DataOutputStream.writeBytes(b: ByteArray) {
        write(b)
    }
}
