package com.konkan.cardroom

import android.annotation.TargetApi
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.os.Build

/**
 * UI-thread retained base scene. [record] receives a pixel-coordinate canvas, exactly once
 * after invalidation/resize. The owner draws only the moving cards/deck above this layer.
 * API29+ retains a composited RenderNode; older/software canvases retain a raster bitmap.
 */
class TableSceneCache {
    private var backend: Backend? = null
    private var hardware = false
    private var width = 0
    private var height = 0
    private var valid = false

    fun invalidate() { valid = false }

    fun draw(canvas: Canvas, widthPx: Int, heightPx: Int, record: (Canvas) -> Unit) {
        if (widthPx <= 0 || heightPx <= 0) return
        val useNode = Build.VERSION.SDK_INT >= 29 && canvas.isHardwareAccelerated
        if (backend == null || hardware != useNode || width != widthPx || height != heightPx) {
            backend?.dispose()
            backend = if (useNode) Api29(widthPx, heightPx) else Raster(widthPx, heightPx)
            width = widthPx; height = heightPx; hardware = useNode; valid = false
        }
        val scene = backend!!
        if (!valid || !scene.hasContent()) {
            // Do not mark a partial recording valid if the caller throws while painting it.
            scene.record(record)
            valid = scene.hasContent()
        }
        if (valid) scene.draw(canvas) else record(canvas) // raster allocation may fail on a low-memory device
    }

    fun dispose() {
        backend?.dispose(); backend = null
        width = 0; height = 0; valid = false
    }

    private interface Backend {
        fun record(draw: (Canvas) -> Unit)
        fun hasContent(): Boolean
        fun draw(canvas: Canvas)
        fun dispose()
    }

    /** Keep every RenderNode reference inside the API-gated implementation for Android26–28. */
    @TargetApi(29)
    private class Api29(private val width: Int, private val height: Int) : Backend {
        private val node = android.graphics.RenderNode("Konkan static card table").apply {
            // RenderNode itself also exposes width/height. Qualify the outer dimensions:
            // the receiver's initial 0×0 bounds would otherwise clip the entire display list.
            setPosition(0, 0, this@Api29.width, this@Api29.height)
            setUseCompositingLayer(true, null)
            clipToBounds = true
        }
        override fun record(draw: (Canvas) -> Unit) {
            val recording = node.beginRecording(width, height)
            try {
                recording.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                draw(recording)
            } finally { node.endRecording() }
        }
        override fun hasContent(): Boolean = node.hasDisplayList()
        override fun draw(canvas: Canvas) { canvas.drawRenderNode(node) }
        override fun dispose() { node.discardDisplayList(); node.setUseCompositingLayer(false, null) }
    }

    private class Raster(private val width: Int, private val height: Int) : Backend {
        private var bitmap: Bitmap? = null
        private var recorded = false
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        override fun record(draw: (Canvas) -> Unit) {
            recorded = false
            val image = bitmap ?: try {
                Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap = it }
            } catch (_: OutOfMemoryError) { return }
            image.eraseColor(Color.TRANSPARENT)
            draw(Canvas(image))
            recorded = true
        }
        override fun hasContent(): Boolean = recorded && bitmap != null
        override fun draw(canvas: Canvas) { bitmap?.let { canvas.drawBitmap(it, 0f, 0f, paint) } }
        override fun dispose() {
            // Drop our reference; an in-flight hardware display list may still own the pixels.
            bitmap = null; recorded = false
        }
    }
}
