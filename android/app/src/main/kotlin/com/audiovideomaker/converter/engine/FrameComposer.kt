package com.audiovideomaker.converter.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileInputStream
import java.io.InputStream
import kotlin.math.max
import kotlin.math.min

class FrameComposer(
    private val context: Context,
    private val spec: RenderSpec
) {
    private val w: Int
    private val h: Int
    private val shortSide: Int
    private var logoBitmap: Bitmap? = null
    private var logoLoaded: Boolean = false

    init {
        val (dw, dh) = spec.dimensions()
        w = dw
        h = dh
        shortSide = min(dw, dh)
    }

    fun mainFrame(index: Int): Bitmap {
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        c.drawColor(Color.BLACK)

        val uri = spec.images.getOrNull(index)
        val src = if (uri != null) {
            decodeScaled(uri, w, h) ?: defaultBackground()
        } else {
            defaultBackground()
        }
        if (src != null) {
            drawBackground(c, src)
            src.recycle()
        } else {
            drawGradient(c)
        }

        if (spec.dimPercent > 0) {
            c.drawColor(Color.argb((spec.dimPercent * 255) / 100, 0, 0, 0))
        }
        if (spec.showMusicIcon && uri == null) {
            drawMusicGlyph(c)
        }
        drawCaption(c, spec.title, spec.subtitle, spec.captionPosition)
        drawOverlays(c)
        return bmp
    }

    fun cardFrame(title: String, subtitle: String, isOutro: Boolean): Bitmap {
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)

        val uri = spec.images.firstOrNull()
        val src = if (uri != null) {
            decodeScaled(uri, w / 4, h / 4) ?: defaultBackground()
        } else {
            defaultBackground()
        }
        if (src != null) {
            val tiny = Bitmap.createScaledBitmap(src, max(8, w / 24), max(8, h / 24), true)
            src.recycle()
            drawCover(c, tiny, Paint(Paint.FILTER_BITMAP_FLAG))
            tiny.recycle()
            c.drawColor(Color.argb(170, 10, 10, 20))
        } else {
            drawGradient(c)
            c.drawColor(Color.argb(90, 0, 0, 0))
        }

        val barPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                w * 0.35f, 0f, w * 0.65f, 0f,
                Color.parseColor("#FF4B6E"),
                Color.parseColor("#FF8A3D"),
                Shader.TileMode.CLAMP
            )
        }
        val barTop = h * 0.5f + shortSide * 0.11f
        val barRect = RectF(w * 0.4f, barTop, w * 0.6f, barTop + shortSide * 0.012f)
        c.drawRoundRect(barRect, shortSide * 0.01f, shortSide * 0.01f, barPaint)

        val resolvedTitle = if (title.isBlank()) {
            if (isOutro) {
                "Thanks for watching"
            } else {
                spec.title.ifBlank { "Audio Video Maker Pro" }
            }
        } else {
            title
        }
        val resolvedSubtitle = if (subtitle.isBlank()) {
            if (isOutro) "Like • Share • Subscribe" else spec.subtitle
        } else {
            subtitle
        }

        val titleSize = shortSide * if (resolvedTitle.length > 24) 0.075f else 0.10f
        val titleLayout = textLayout(
            resolvedTitle,
            titleSize,
            Typeface.create(Typeface.DEFAULT, Typeface.BOLD),
            Color.WHITE,
            (w * 0.84f).toInt(),
            Layout.Alignment.ALIGN_CENTER
        )
        val subLayout = if (resolvedSubtitle.isBlank()) {
            null
        } else {
            textLayout(
                resolvedSubtitle,
                shortSide * 0.045f,
                Typeface.DEFAULT,
                Color.argb(220, 255, 255, 255),
                (w * 0.80f).toInt(),
                Layout.Alignment.ALIGN_CENTER
            )
        }

        val titleY = (h * 0.5f) - (titleLayout.height / 2f) -
            (if (subLayout != null) (subLayout.height / 2f) + shortSide * 0.03f else 0f)
        drawLayout(c, titleLayout, (w - titleLayout.width) / 2f, titleY)

        if (subLayout != null) {
            val subY = titleY + titleLayout.height + shortSide * 0.17f
            drawLayout(c, subLayout, (w - subLayout.width) / 2f, subY)
        }

        if (isOutro) {
            val creditLayout = textLayout(
                "Made with Audio Video Maker Pro",
                shortSide * 0.03f,
                Typeface.DEFAULT,
                Color.argb(150, 255, 255, 255),
                w,
                Layout.Alignment.ALIGN_CENTER
            )
            drawLayout(
                c,
                creditLayout,
                (w - creditLayout.width) / 2f,
                h - creditLayout.height - shortSide * 0.05f
            )
        }

        drawLogo(c)
        drawWatermark(c)
        return bmp
    }

    fun release() {
        logoBitmap?.recycle()
        logoBitmap = null
    }

    private fun drawBackground(c: Canvas, src: Bitmap) {
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        when (spec.fillMode) {
            "fill" -> drawCover(c, src, paint)
            "fit" -> {
                c.drawColor(Color.BLACK)
                drawContain(c, src, paint)
            }
            else -> {
                val blurred = Bitmap.createScaledBitmap(
                    src,
                    max(8, src.width / 20),
                    max(8, src.height / 20),
                    true
                )
                drawCover(c, blurred, paint)
                blurred.recycle()
                c.drawColor(Color.argb(70, 0, 0, 0))
                drawContain(c, src, paint)
            }
        }
    }

    private fun drawCover(c: Canvas, b: Bitmap, p: Paint) {
        val scale = max(w.toFloat() / b.width.toFloat(), h.toFloat() / b.height.toFloat())
        val matrix = Matrix().apply {
            setScale(scale, scale)
            postTranslate((w - b.width * scale) / 2f, (h - b.height * scale) / 2f)
        }
        c.drawBitmap(b, matrix, p)
    }

    private fun drawContain(c: Canvas, b: Bitmap, p: Paint) {
        val scale = min(w.toFloat() / b.width.toFloat(), h.toFloat() / b.height.toFloat())
        val dw = b.width * scale
        val dh = b.height * scale
        val dst = RectF((w - dw) / 2f, (h - dh) / 2f, (w + dw) / 2f, (h + dh) / 2f)
        c.drawBitmap(b, null as Rect?, dst, p)
    }

    private fun drawGradient(c: Canvas) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                0f, 0f, w.toFloat(), h.toFloat(),
                intArrayOf(Color.parseColor("#FF4B6E"), Color.parseColor("#FF8A3D")),
                null,
                Shader.TileMode.CLAMP
            )
        }
        c.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
    }

    private fun drawMusicGlyph(c: Canvas) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = shortSide * 0.32f
            textAlign = Paint.Align.CENTER
            setShadowLayer(shortSide * 0.02f, 0f, 0f, Color.argb(160, 0, 0, 0))
        }
        c.drawText("♫", w / 2f, (h / 2f) + (paint.textSize * 0.35f), paint)
    }

    private fun defaultBackground(): Bitmap? {
        return try {
            context.assets.open("flutter_assets/assets/images/default_bg.jpg").use {
                BitmapFactory.decodeStream(it)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun openUriStream(uri: Uri): InputStream? {
        val scheme = uri.scheme
        if (scheme == null || scheme == "file") {
            val path = uri.path ?: return null
            val f = File(path)
            if (f.exists()) return FileInputStream(f)
            return null
        }
        return context.contentResolver.openInputStream(uri)
    }

    private fun decodeScaled(uri: Uri, reqW: Int, reqH: Int): Bitmap? {
        // 1. Prefer ImageDecoder on Android 9+ (supports HEIC, AVIF, WebP, PNG, JPG + auto EXIF rotation)
        if (Build.VERSION.SDK_INT >= 28) {
            try {
                val src = if (uri.scheme == null || uri.scheme == "file") {
                    val f = File(uri.path ?: "")
                    if (f.exists()) ImageDecoder.createSource(f) else null
                } else {
                    ImageDecoder.createSource(context.contentResolver, uri)
                }
                if (src != null) {
                    return ImageDecoder.decodeBitmap(src) { decoder, info, _ ->
                        decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                        val ow = info.size.width
                        val oh = info.size.height
                        if (ow > 0 && oh > 0) {
                            var sample = 1
                            while (ow / (sample * 2) >= reqW && oh / (sample * 2) >= reqH) {
                                sample *= 2
                            }
                            if (sample > 1) decoder.setTargetSampleSize(sample)
                        }
                    }
                }
            } catch (_: Throwable) {
            }
        }

        // 2. Fallback to BitmapFactory + ExifInterface
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            openUriStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            } ?: return null

            var sampleSize = 1
            while (bounds.outWidth / (sampleSize * 2) >= reqW &&
                bounds.outHeight / (sampleSize * 2) >= reqH
            ) {
                sampleSize *= 2
            }

            val opts = BitmapFactory.Options().apply {
                inSampleSize = sampleSize
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            val decoded = openUriStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, opts)
            } ?: return null

            val rotation = try {
                openUriStream(uri)?.use {
                    ExifInterface(it).rotationDegrees
                } ?: 0
            } catch (_: Throwable) {
                0
            }

            if (rotation == 0) return decoded
            val matrix = Matrix().apply { postRotate(rotation.toFloat()) }
            val rotated = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
            if (rotated != decoded) decoded.recycle()
            rotated
        } catch (_: Exception) {
            null
        }
    }

    private fun drawOverlays(c: Canvas) {
        drawLogo(c)
        drawWatermark(c)
        if (spec.showBadge) {
            drawBadge(c)
        }
    }

    private fun drawCaption(c: Canvas, title: String, subtitle: String, position: String) {
        if (title.isBlank() && subtitle.isBlank()) return
        val maxW = (w * 0.86f).toInt()
        val titleLayout = if (title.isBlank()) {
            null
        } else {
            textLayout(
                title,
                shortSide * 0.07f,
                Typeface.create(Typeface.DEFAULT, Typeface.BOLD),
                Color.WHITE,
                maxW,
                Layout.Alignment.ALIGN_CENTER
            )
        }
        val subLayout = if (subtitle.isBlank()) {
            null
        } else {
            textLayout(
                subtitle,
                shortSide * 0.042f,
                Typeface.DEFAULT,
                Color.argb(230, 255, 255, 255),
                maxW,
                Layout.Alignment.ALIGN_CENTER
            )
        }

        val gap = shortSide * 0.015f
        val pad = shortSide * 0.035f
        val pad2 = pad * 2f
        val totalH = (titleLayout?.height ?: 0) +
            (subLayout?.height ?: 0) +
            (if (titleLayout != null && subLayout != null) gap else 0f) +
            pad2

        val boxTop = when (position) {
            "top" -> shortSide * 0.06f
            "center" -> (h - totalH) / 2f
            else -> (h - totalH) - (shortSide * 0.07f) - (if (spec.showBadge) shortSide * 0.06f else 0f)
        }
        val boxW = max(titleLayout?.width ?: 0, subLayout?.width ?: 0) + pad2
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(110, 0, 0, 0)
        }
        val bgRect = RectF((w - boxW) / 2f, boxTop, (w + boxW) / 2f, boxTop + totalH)
        c.drawRoundRect(bgRect, shortSide * 0.03f, shortSide * 0.03f, bgPaint)

        var y = boxTop + pad
        if (titleLayout != null) {
            drawLayout(c, titleLayout, (w - titleLayout.width) / 2f, y)
            y += titleLayout.height + gap
        }
        if (subLayout != null) {
            drawLayout(c, subLayout, (w - subLayout.width) / 2f, y)
        }
    }

    private fun drawWatermark(c: Canvas) {
        val text = spec.watermarkText.trim()
        if (text.isEmpty()) return

        val alpha = (spec.watermarkOpacity * 255) / 100
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(alpha, 255, 255, 255)
            textSize = shortSide * 0.045f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            setShadowLayer(
                shortSide * 0.008f,
                0f,
                shortSide * 0.003f,
                Color.argb((alpha * 3) / 4, 0, 0, 0)
            )
        }

        val textW = paint.measureText(text)
        val margin = shortSide * 0.035f
        val fm = paint.fontMetrics
        val textH = fm.descent - fm.ascent

        val (x, baseY) = when (spec.watermarkPosition) {
            "tl" -> Pair(margin, margin - fm.ascent)
            "bl" -> Pair(margin, h - margin - fm.descent)
            "br" -> Pair(w - margin - textW, h - margin - fm.descent)
            "center" -> Pair((w - textW) / 2f, ((h + textH) / 2f) - fm.descent)
            else -> Pair(w - margin - textW, margin - fm.ascent)
        }

        var yShift = 0f
        if (spec.logo != null && spec.logoPosition == spec.watermarkPosition) {
            val offset = logoPx() + margin * 0.6f
            yShift = if (spec.watermarkPosition.startsWith("t")) offset else -offset
        }
        c.drawText(text, x, baseY + yShift, paint)
    }

    private fun logoPx(): Float {
        return shortSide * when (spec.logoSize) {
            "small" -> 0.10f
            "large" -> 0.22f
            else -> 0.15f
        }
    }

    private fun drawLogo(c: Canvas) {
        val uri = spec.logo ?: return
        if (!logoLoaded) {
            logoLoaded = true
            logoBitmap = decodeScaled(uri, 512, 512)
        }
        val bmp = logoBitmap ?: return
        val maxSide = logoPx()
        val scale = min(maxSide / bmp.width.toFloat(), maxSide / bmp.height.toFloat())
        val dw = bmp.width * scale
        val dh = bmp.height * scale
        val margin = shortSide * 0.035f

        val (x, y) = when (spec.logoPosition) {
            "tr" -> Pair(w - margin - dw, margin)
            "bl" -> Pair(margin, h - margin - dh)
            "br" -> Pair(w - margin - dw, h - margin - dh)
            else -> Pair(margin, margin)
        }
        c.drawBitmap(
            bmp,
            null as Rect?,
            RectF(x, y, x + dw, y + dh),
            Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        )
    }

    private fun drawBadge(c: Canvas) {
        val text = "Made with Audio Video Maker"
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = shortSide * 0.03f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val textW = paint.measureText(text)
        val padX = shortSide * 0.02f
        val padY = shortSide * 0.012f
        val fm = paint.fontMetrics
        val boxH = (fm.descent - fm.ascent) + padY * 2f
        val boxW = textW + padX * 2f
        val margin = shortSide * 0.03f

        val brOccupied = (spec.watermarkText.isNotBlank() && spec.watermarkPosition == "br") ||
            (spec.logo != null && spec.logoPosition == "br")
        val left = if (brOccupied) margin else w - margin - boxW
        val top = h - margin - boxH

        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                left, 0f, left + boxW, 0f,
                Color.argb(200, 255, 75, 110),
                Color.argb(200, 255, 138, 61),
                Shader.TileMode.CLAMP
            )
        }
        val radius = boxH / 2f
        c.drawRoundRect(RectF(left, top, left + boxW, top + boxH), radius, radius, bgPaint)
        c.drawText(text, left + padX, top + padY - fm.ascent, paint)
    }

    private fun textLayout(
        text: String,
        size: Float,
        tf: Typeface,
        color: Int,
        maxWidth: Int,
        align: Layout.Alignment
    ): StaticLayout {
        val tp = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = color
            this.textSize = size
            this.typeface = tf
            setShadowLayer(size * 0.08f, 0f, size * 0.04f, Color.argb(170, 0, 0, 0))
        }
        val first = StaticLayout.Builder.obtain(text, 0, text.length, tp, maxWidth)
            .setAlignment(align)
            .setIncludePad(false)
            .setMaxLines(4)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()

        var maxLineW = 0f
        for (i in 0 until first.lineCount) {
            maxLineW = max(maxLineW, first.getLineWidth(i))
        }
        val tightW = min(maxWidth, (maxLineW + 2f).toInt().coerceAtLeast(1))
        if (tightW == maxWidth) return first
        return StaticLayout.Builder.obtain(text, 0, text.length, tp, tightW)
            .setAlignment(align)
            .setIncludePad(false)
            .setMaxLines(4)
            .setEllipsize(TextUtils.TruncateAt.END)
            .build()
    }

    private fun drawLayout(c: Canvas, l: StaticLayout, x: Float, y: Float) {
        c.save()
        c.translate(x, y)
        l.draw(c)
        c.restore()
    }
}
