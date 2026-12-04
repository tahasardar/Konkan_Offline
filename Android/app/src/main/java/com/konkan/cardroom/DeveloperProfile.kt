package com.konkan.cardroom

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Outline
import android.graphics.drawable.ColorDrawable
import android.view.View
import android.view.ViewOutlineProvider
import android.widget.ImageView

/** Public profile reused from the developer's Ayko Translation Plus About page. */
internal object DeveloperProfile {
    const val name = "Taha Sardar"
    const val title = "Mobile & Web Developer"
    const val bio = "Hi! I'm Taha Sardar, a passionate software developer from Kurdistan Region, Iraq. I specialize in building beautiful, high-performance mobile and web applications. With expertise in Flutter, native mobile development, and modern web technologies, I bring ideas to life with clean code and intuitive designs."
    val contacts = listOf(
        Triple("Website", "www.tahasardar.com", "https://www.tahasardar.com"),
        Triple("Email", "taha@tahasardar.com", "mailto:taha@tahasardar.com"),
        Triple("Instagram", "@taha._.sardar", "https://www.instagram.com/taha._.sardar/"),
        Triple("LinkedIn", "Taha Sardar", "https://www.linkedin.com/in/taha-sardar-5a70b1392"),
        Triple("GitHub", "tahasardar", "https://github.com/tahasardar")
    )
}

/** Decode the portrait only when About is opened, away from the animation/UI thread. */
internal class DeveloperPortraitView(context: Context) : ImageView(context) {
    private var generation = 0
    init {
        scaleType = ScaleType.CENTER_CROP
        contentDescription = "Taha Sardar, developer"
        background = ColorDrawable(AndroidTheme.palette.panel)
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setOval(0, 0, view.width, view.height)
            }
        }
        clipToOutline = true
    }
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        val request = ++generation
        val cached = portrait
        if (cached != null) { setImageBitmap(cached); return }
        val app = context.applicationContext
        Thread({
            val decoded = runCatching {
                app.assets.open("developer/portrait.jpg").use {
                    BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = 4 })
                }
            }.getOrNull()
            if (decoded != null) {
                portrait = decoded
                post { if (isAttachedToWindow && request == generation) setImageBitmap(decoded) }
            }
        }, "Konkan-developer-portrait").apply { isDaemon = true }.start()
    }
    override fun onDetachedFromWindow() { generation++; super.onDetachedFromWindow() }
    companion object { @Volatile private var portrait: Bitmap? = null }
}
