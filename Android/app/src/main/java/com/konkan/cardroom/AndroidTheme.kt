package com.konkan.cardroom

import android.graphics.Color
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface

/** The same design tokens as App/Theme.swift. Native surfaces share one selected palette. */
object AndroidTheme {
    data class Palette(val feltBase: Int, val feltLight: Int, val feltDark: Int, val accent: Int,
                       val cream: Int, val dim: Int, val ready: Int, val panel: Int)
    val tableKeys = listOf("emerald", "royalBlue", "burgundy", "midnight", "walnut")
    val tableNames = listOf("Emerald felt", "Royal blue", "Burgundy", "Midnight", "Walnut")
    var tableTheme = "emerald"
    var soundVolume = .8f
    var computerSpeed = "normal"
    var showHandPoints = true
    val palette: Palette get() = paletteFor(tableTheme)
    /** One opaque color for both the native status bar and the table header. */
    val toolbarColor: Int get() { val p=palette;return mix(mix(p.feltLight,p.feltDark,.53f),Color.BLACK,.15f) }
    private fun mix(a:Int,b:Int,t:Float)=Color.rgb((Color.red(a)*(1-t)+Color.red(b)*t+.5f).toInt(),(Color.green(a)*(1-t)+Color.green(b)*t+.5f).toInt(),(Color.blue(a)*(1-t)+Color.blue(b)*t+.5f).toInt())
    fun retint(color:Int,old:Palette,new:Palette):Int {
        if(Color.alpha(color)==0)return color
        val before=listOf(old.feltBase,old.feltLight,old.feltDark,old.accent,old.cream,old.dim,old.ready,old.panel,mix(old.accent,Color.WHITE,.24f))
        val after=listOf(new.feltBase,new.feltLight,new.feltDark,new.accent,new.cream,new.dim,new.ready,new.panel,mix(new.accent,Color.WHITE,.24f))
        val index=before.indexOfFirst{(it and 0x00ffffff)==(color and 0x00ffffff)}
        return if(index<0)color else (after[index] and 0x00ffffff) or (color and -0x1000000)
    }
    val serif: Typeface = Typeface.create("serif", Typeface.NORMAL)
    val sans: Typeface = Typeface.create("sans-serif", Typeface.NORMAL)
    val medium: Typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    val mono: Typeface = Typeface.create("monospace", Typeface.NORMAL)
    const val MENU_RADIUS = 16f
    const val SETUP_RADIUS = 22f
    const val OPTION_RADIUS = 14f
    const val FACE_RADIUS = 12f

    private fun rgb(r: Float, g: Float, b: Float) = Color.rgb((r * 255 + .5f).toInt(), (g * 255 + .5f).toInt(), (b * 255 + .5f).toInt())
    fun alpha(color: Int, fraction: Float) = (color and 0x00ffffff) or ((fraction.coerceIn(0f, 1f) * 255 + .5f).toInt() shl 24)
    fun paletteFor(key: String): Palette = when (key) {
        "royalBlue" -> Palette(rgb(.05f,.1f,.21f),rgb(.13f,.24f,.43f),rgb(.045f,.09f,.19f),rgb(.88f,.76f,.48f),rgb(.95f,.95f,.97f),rgb(.63f,.7f,.81f),rgb(.5f,.88f,.95f),rgb(.035f,.075f,.16f))
        "burgundy" -> Palette(rgb(.2f,.05f,.08f),rgb(.39f,.11f,.16f),rgb(.17f,.04f,.07f),rgb(.91f,.77f,.5f),rgb(.97f,.93f,.9f),rgb(.8f,.66f,.68f),rgb(.55f,.9f,.7f),rgb(.15f,.035f,.06f))
        "midnight" -> Palette(rgb(.07f,.075f,.09f),rgb(.18f,.19f,.22f),rgb(.05f,.055f,.07f),rgb(.85f,.74f,.5f),rgb(.94f,.94f,.95f),rgb(.62f,.64f,.69f),rgb(.5f,.89f,.7f),rgb(.05f,.05f,.065f))
        "walnut" -> Palette(rgb(.17f,.11f,.07f),rgb(.34f,.22f,.13f),rgb(.13f,.08f,.05f),rgb(.93f,.79f,.5f),rgb(.97f,.94f,.88f),rgb(.78f,.7f,.62f),rgb(.6f,.9f,.62f),rgb(.12f,.08f,.05f))
        else -> Palette(rgb(.055f,.18f,.145f),rgb(.14f,.34f,.26f),rgb(.055f,.19f,.15f),rgb(.86f,.73f,.46f),rgb(.96f,.94f,.86f),rgb(.64f,.74f,.69f),rgb(.48f,.91f,.68f),rgb(.045f,.15f,.12f))
    }
    fun paceFactor() = when (computerSpeed) { "relaxed" -> 1.45; "fast" -> .55; else -> 1.0 }

    private val iconPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val iconPath = Path()
    /** Small monochrome vector equivalents of the Apple app's familiar interface symbols. */
    fun drawIcon(c: Canvas, name: String, cx: Float, cy: Float, size: Float, color: Int) {
        c.save(); c.translate(cx - size / 2, cy - size / 2); c.scale(size / 24, size / 24)
        val p = iconPaint; p.color = color; p.style = Paint.Style.FILL; p.strokeWidth = 2f; p.strokeCap = Paint.Cap.ROUND; p.strokeJoin = Paint.Join.ROUND
        val path = iconPath; path.reset()
        fun line(vararg points: Float) { path.reset(); path.moveTo(points[0], points[1]); var i = 2; while (i < points.size) { path.lineTo(points[i], points[i + 1]); i += 2 }; p.style = Paint.Style.STROKE; c.drawPath(path, p) }
        when (name) {
            "spade", "suit.spade.fill" -> {
                path.moveTo(12f,1f); path.cubicTo(9f,6f,1f,9f,1f,14f); path.cubicTo(1f,20f,8f,21f,11f,16f)
                path.cubicTo(11f,20f,9f,22f,7f,23f); path.lineTo(17f,23f); path.cubicTo(15f,22f,13f,20f,13f,16f)
                path.cubicTo(16f,21f,23f,20f,23f,14f); path.cubicTo(23f,9f,15f,6f,12f,1f); path.close(); c.drawPath(path,p)
            }
            "play", "play.fill" -> { path.moveTo(7f,3f); path.lineTo(21f,12f); path.lineTo(7f,21f); path.close(); c.drawPath(path,p) }
            "chevron", "chevron.right" -> line(9f,5f,16f,12f,9f,19f)
            "back", "chevron.left" -> line(15f,5f,8f,12f,15f,19f)
            "check" -> line(4f,12f,10f,18f,21f,5f)
            "cross" -> { line(6f,6f,18f,18f); line(18f,6f,6f,18f) }
            "close", "xmark.circle.fill" -> { c.drawCircle(12f,12f,11f,p);p.color=palette.panel;line(8f,8f,16f,16f);line(16f,8f,8f,16f) }
            "meld", "rectangle.stack.badge.plus" -> {
                p.style=Paint.Style.STROKE;c.drawRoundRect(RectF(2f,8f,19f,21f),2f,2f,p);line(4f,5f,18f,5f);line(7f,2f,15f,2f)
                p.style=Paint.Style.FILL;p.color=palette.panel;c.drawCircle(19f,17f,6f,p);p.color=color;p.style=Paint.Style.STROKE;c.drawCircle(19f,17f,5f,p);line(19f,14f,19f,20f);line(16f,17f,22f,17f)
            }
            "sliders", "slider.horizontal.3" -> {
                for ((y,x) in listOf(5f to 8f,12f to 16f,19f to 10f)) { line(2f,y,22f,y); p.style=Paint.Style.FILL; c.drawCircle(x,y,3.2f,p); p.color=palette.panel;c.drawCircle(x,y,1.3f,p);p.color=color }
            }
            "book", "book.closed.fill", "book.fill" -> {
                c.drawRoundRect(RectF(4f,2f,21f,22f),2f,2f,p);p.color=palette.panel;c.drawRect(7f,3f,8.5f,18f,p);c.drawRoundRect(RectF(7f,18.5f,21f,21f),.6f,.6f,p)
            }
            "house" -> { line(1f,11f,12f,1f,23f,11f);line(4f,10f,4f,23f,10f,23f,10f,15f,14f,15f,14f,23f,20f,23f,20f,10f) }
            "house.fill" -> {
                path.moveTo(1f,11f);path.lineTo(12f,1f);path.lineTo(23f,11f);path.lineTo(20f,11f);path.lineTo(20f,23f);path.lineTo(4f,23f);path.lineTo(4f,11f);path.close();c.drawPath(path,p);p.color=palette.panel;c.drawRoundRect(RectF(10f,15f,14f,24f),.8f,.8f,p)
            }
            "person", "person.fill" -> { c.drawCircle(12f,6f,4f,p);c.drawRoundRect(RectF(4f,12f,20f,23f),7f,7f,p) }
            "cards", "group" -> {
                p.style=Paint.Style.STROKE
                c.save();c.rotate(-12f,7f,13f);c.drawRoundRect(RectF(2f,5f,11f,21f),1.5f,1.5f,p);c.restore()
                c.drawRoundRect(RectF(8f,3f,18f,20f),1.5f,1.5f,p)
                if(name=="group") {line(13f,8f,22f,8f);line(19f,5f,22f,8f,19f,11f)}
            }
            "switch" -> {line(2f,7f,21f,7f,17f,3f);line(22f,17f,3f,17f,7f,21f)}
            "undo", "arrow.counterclockwise" -> {p.style=Paint.Style.STROKE;c.drawArc(RectF(4f,4f,22f,22f),-160f,265f,false,p);line(3f,2f,3f,9f,10f,9f)}
            "timer" -> {p.style=Paint.Style.STROKE;c.drawCircle(12f,13f,9f,p);line(12f,13f,12f,7f);line(9f,1f,15f,1f)}
            "help", "questionmark.circle" -> {p.style=Paint.Style.STROKE;c.drawCircle(12f,12f,10f,p);p.style=Paint.Style.FILL;p.typeface=medium;p.textSize=18f;p.textAlign=Paint.Align.CENTER;c.drawText("?",12f,18f,p);p.textAlign=Paint.Align.LEFT}
            "speaker", "speaker.wave.2.fill", "speaker.fill" -> {
                path.moveTo(2f,9f);path.lineTo(7f,9f);path.lineTo(14f,3f);path.lineTo(14f,21f);path.lineTo(7f,15f);path.lineTo(2f,15f);path.close();c.drawPath(path,p)
                if(name!="speaker.fill") {p.style=Paint.Style.STROKE;c.drawArc(RectF(11f,5f,23f,19f),-65f,130f,false,p)}
            }
            "normal" -> {p.style=Paint.Style.FILL;c.drawCircle(14f,3.5f,2.5f,p);line(13f,8f,10f,15f,5f,21f);line(10f,15f,17f,21f);line(12f,10f,18f,13f);line(12f,8f,6f,12f)}
            "relaxed" -> {c.drawOval(RectF(3f,8f,20f,18f),p);c.drawCircle(22f,12f,2f,p);c.drawRect(5f,16f,8f,21f,p);c.drawRect(15f,16f,18f,21f,p)}
            "fast" -> {c.drawOval(RectF(3f,9f,18f,19f),p);c.drawCircle(19f,8f,4f,p);c.drawOval(RectF(16f,0f,19f,8f),p);c.drawOval(RectF(20f,0f,23f,8f),p);line(6f,17f,1f,22f);line(17f,17f,23f,20f)}
            "number" -> {line(9f,2f,5f,22f);line(19f,2f,15f,22f);line(3f,8f,22f,8f);line(2f,16f,21f,16f)}
        }
        c.restore()
    }
}
