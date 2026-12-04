package com.audiovideomaker.converter.engine

import android.net.Uri

class RenderSpec(
    val audios: List<Uri>,
    val images: List<Uri>,
    val aspect: String,
    val quality: String,
    val fps: Int,
    val outputName: String,
    val fillMode: String,
    val dimPercent: Int,
    val showMusicIcon: Boolean,
    val title: String,
    val subtitle: String,
    val captionPosition: String,
    val watermarkText: String,
    val watermarkPosition: String,
    val watermarkOpacity: Int,
    val logo: Uri?,
    val logoPosition: String,
    val logoSize: String,
    val showBadge: Boolean,
    val introEnabled: Boolean,
    val introSeconds: Int,
    val introTitle: String,
    val introSubtitle: String,
    val outroEnabled: Boolean,
    val outroSeconds: Int,
    val outroTitle: String,
    val outroSubtitle: String,
    val slideSeconds: Int
) {
    val longSide: Int
        get() = when (quality) {
            "fullhd" -> 1920
            "hd" -> 1280
            "small" -> 640
            else -> 960
        }

    val videoBitrate: Int
        get() = when (quality) {
            "fullhd" -> 2_500_000
            "hd" -> 1_200_000
            "small" -> 300_000
            else -> 600_000
        }

    fun dimensions(): Pair<Int, Int> {
        val side = longSide
        return when (aspect) {
            "9:16" -> Pair(((side * 9) / 16) and -2, side)
            "1:1" -> {
                val sq = ((side * 3) / 4) and -2
                Pair(sq, sq)
            }
            else -> Pair(side, ((side * 9) / 16) and -2)
        }
    }

    companion object {
        fun fromMap(m: Map<*, *>): RenderSpec {
            fun str(key: String, def: String = ""): String =
                (m[key] as? String) ?: def

            fun intVal(key: String, def: Int): Int =
                (m[key] as? Number)?.toInt() ?: def

            fun boolVal(key: String, def: Boolean): Boolean =
                (m[key] as? Boolean) ?: def

            fun uris(key: String): List<Uri> {
                val list = m[key] as? List<*> ?: return emptyList()
                return list.mapNotNull { (it as? String)?.let { s -> Uri.parse(s) } }
            }

            val logoStr = str("logoUri").takeIf { it.isNotEmpty() }
            return RenderSpec(
                audios = uris("audios"),
                images = uris("images"),
                aspect = str("aspect", "16:9"),
                quality = str("quality", "balanced"),
                fps = intVal("fps", 1).coerceIn(1, 5),
                outputName = str("outputName", "video_${System.currentTimeMillis()}"),
                fillMode = str("fillMode", "blur"),
                dimPercent = intVal("dim", 0).coerceIn(0, 80),
                showMusicIcon = boolVal("showMusicIcon", true),
                title = str("title"),
                subtitle = str("subtitle"),
                captionPosition = str("captionPosition", "bottom"),
                watermarkText = str("watermarkText"),
                watermarkPosition = str("watermarkPosition", "tr"),
                watermarkOpacity = intVal("watermarkOpacity", 70).coerceIn(10, 100),
                logo = logoStr?.let { Uri.parse(it) },
                logoPosition = str("logoPosition", "tl"),
                logoSize = str("logoSize", "medium"),
                showBadge = boolVal("showBadge", true),
                introEnabled = boolVal("introEnabled", false),
                introSeconds = intVal("introSeconds", 5).coerceIn(1, 30),
                introTitle = str("introTitle"),
                introSubtitle = str("introSubtitle"),
                outroEnabled = boolVal("outroEnabled", false),
                outroSeconds = intVal("outroSeconds", 5).coerceIn(1, 30),
                outroTitle = str("outroTitle"),
                outroSubtitle = str("outroSubtitle"),
                slideSeconds = intVal("slideSeconds", 30).coerceIn(3, 3600)
            )
        }
    }
}
