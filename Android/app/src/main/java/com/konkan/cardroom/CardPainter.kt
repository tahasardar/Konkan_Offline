package com.konkan.cardroom

import android.app.Activity
import android.content.Context
import android.graphics.*
import android.os.Handler
import android.os.Looper
import com.konkan.cardroom.core.*
import java.lang.ref.WeakReference
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger

/**
 * Canonical 220×312 textures, made from the same unmodified artwork as the Apple app.
 * draw() never decodes or composes artwork: a cold entry is queued and temporarily gets a
 * simple paper/index placeholder. preload() blocks only when called off the main thread;
 * on the main thread it queues the work. Completion invalidates the activity decor view.
 * Style setters are cheap; call preload() after changing them. This class owns its worker.
 */
class CardPainter(context: Context) {
    private val assets = context.applicationContext.assets
    private val decor = WeakReference((context as? Activity)?.window?.decorView)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { task -> Thread(task, "Konkan-card-textures").apply { isDaemon = true } }
    private val renderLock = Any()
    private val textures = ConcurrentHashMap<Int, Bitmap>()
    private val pending = ConcurrentHashMap.newKeySet<Int>()
    private val sources = LinkedHashMap<String, Bitmap>(8, 0.75f, true)
    private val missingSources = mutableSetOf<String>()
    private var sourceBytes = 0
    @Volatile private var roundMask: Bitmap? = null
    @Volatile private var cardShadow: Bitmap? = null
    @Volatile private var disposed = false
    @Volatile private var faceIndex = 0
    @Volatile private var backIndex = 0
    private val generation = AtomicInteger(0)
    /** Runs on the main thread after preloading or a newly requested texture becomes ready. */
    var onReady: (() -> Unit)? = null

    var faceStyle: String
        get() = FACE_STYLES[faceIndex]
        set(value) {
            val next = FACE_STYLES.indexOf(value).coerceAtLeast(0)
            if (next != faceIndex) { faceIndex = next; generation.incrementAndGet(); textures.keys.removeAll { it < BACK_KEY } }
        }
    var backStyle: String
        get() = BACK_STYLES[backIndex]
        set(value) {
            val next = BACK_STYLES.indexOf(value).coerceAtLeast(0)
            if (next != backIndex) { backIndex = next; generation.incrementAndGet(); textures.keys.removeAll { it >= BACK_KEY } }
        }

    private val bitmapPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val shadowPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val maskPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN) }
    private val fallbackPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val shadowRect = RectF()

    /** Current normalized back for curved shuffle meshes; cold entries queue work without blocking. */
    fun backTexture(color: DeckColor): Bitmap? {
        if (disposed) return null
        val style = backIndex
        val key = BACK_KEY + style * 2 + if (color == DeckColor.RED) 0 else 1
        val bitmap = textures[key]
        if (bitmap != null && !bitmap.isRecycled) return bitmap
        request(Card.joker(if (color == DeckColor.RED) 104 else 105), style, true)
        return null
    }

    fun draw(canvas: Canvas, card: Card, rect: RectF, faceDown: Boolean = false, alpha: Int = 255) {
        if (disposed || rect.width() <= 0 || rect.height() <= 0 || alpha <= 0) return
        val opacity = alpha.coerceIn(0, 255)
        val red = card.deckColor == DeckColor.RED
        val style = if (faceDown) backIndex else faceIndex
        val key = key(card, style, faceDown)
        val radius = rect.width() * 0.065f
        cardShadow?.let { shadow ->
            val px = rect.width() * SHADOW_PAD / WF
            val py = rect.height() * SHADOW_PAD / HF
            shadowRect.set(rect.left - px, rect.top - py, rect.right + px, rect.bottom + py)
            shadowPaint.alpha = opacity
            canvas.drawBitmap(shadow, null, shadowRect, shadowPaint)
        }
        val bitmap = textures[key]
        if (bitmap != null && !bitmap.isRecycled) {
            bitmapPaint.alpha = opacity
            canvas.drawBitmap(bitmap, null, rect, bitmapPaint)
        } else {
            // The cold path stays cheap: decoding is always scheduled on the texture worker.
            fallbackPaint.color = if (faceDown) if (red) RED_BACK else BLUE_BACK else Color.WHITE
            fallbackPaint.alpha = opacity
            canvas.drawRoundRect(rect, radius, radius, fallbackPaint)
            if (!faceDown) {
                fallbackPaint.color = if (card.suit?.isRed == true) RED_INK else BLACK_INK
                fallbackPaint.alpha = opacity; fallbackPaint.typeface = Typeface.DEFAULT_BOLD
                fallbackPaint.textSize = rect.width() * 0.17f
                canvas.drawText(card.label, rect.left + rect.width() * 0.08f, rect.top + rect.width() * 0.23f, fallbackPaint)
            }
            request(card, style, faceDown)
        }
    }

    fun preload() {
        if (disposed) return
        val f = faceIndex; val b = backIndex; val version = generation.get()
        val work = {
            for (card in Deck.standard()) {
                if (disposed || version != generation.get()) break
                load(card, f, false, version)
            }
            if (!disposed && version == generation.get()) {
                load(Card.joker(104), b, true, version); load(Card.joker(105), b, true, version)
                notifyReady()
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            try { worker.execute(work) } catch (_: RejectedExecutionException) { /* dispose won the race */ }
        } else work()
    }

    fun dispose() {
        disposed = true; generation.incrementAndGet(); worker.shutdownNow(); textures.clear(); pending.clear()
        synchronized(renderLock) {
            sources.values.forEach { if (!it.isRecycled) it.recycle() }
            sources.clear(); sourceBytes = 0; missingSources.clear()
            // Hardware display lists may still reference the shared shadow; let their native
            // pixel references finish naturally instead of explicitly recycling it underneath them.
            roundMask = null; cardShadow = null
        }
        onReady = null
    }

    private fun key(card: Card, style: Int, back: Boolean): Int = if (back) BACK_KEY + style * 2 + if (card.deckColor == DeckColor.RED) 0 else 1 else {
        val canonical = if (card.isJoker) if (card.deckColor == DeckColor.RED) 104 else 105
            else (if (card.deckColor == DeckColor.BLUE) 52 else 0) + card.suit!!.ordinal * 13 + card.rank!!.rawValue - 1
        style * 106 + canonical
    }
    private fun request(card: Card, style: Int, back: Boolean) {
        val key = key(card, style, back)
        if (disposed || !pending.add(key)) return
        val version = generation.get()
        try {
            worker.execute {
                try { load(card, style, back, version); notifyReady() } finally { pending.remove(key) }
            }
        } catch (_: RejectedExecutionException) { pending.remove(key) }
    }
    private fun load(card: Card, style: Int, back: Boolean, version: Int) {
        val key = key(card, style, back)
        if (disposed || version != generation.get() || textures.containsKey(key)) return
        synchronized(renderLock) {
            if (disposed || version != generation.get() || textures.containsKey(key)) return
            ensureRasterAssets()
            val bitmap = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
            val c = Canvas(bitmap)
            c.drawColor(Color.WHITE)
            if (back) renderBack(c, card.deckColor == DeckColor.RED, BACK_STYLES[style])
            else if (style == 0) renderClassic(c, card) else renderApproved(c, card, FACE_STYLES[style])
            if (back) {
                val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    color = if (card.deckColor == DeckColor.RED) Color.argb(125, 165, 35, 45) else Color.argb(125, 32, 65, 125)
                    this.style = Paint.Style.STROKE; strokeWidth = 1.8f
                }
                c.drawRoundRect(RectF(.9f, .9f, WF - .9f, HF - .9f), WF * .065f, WF * .065f, edge)
            }
            // Software Canvas.clipPath is not antialiased. A retained rounded alpha mask
            // gives rotated cards and mesh textures the same smooth edge as the Apple app.
            roundMask?.let { c.drawBitmap(it, 0f, 0f, maskPaint) }
            if (!disposed && version == generation.get()) {
                textures[key] = bitmap
                // Disposal or a style switch may win between the check and insertion. Never
                // leave that entry installed; do not recycle a bitmap a drawing thread may hold.
                if (disposed || version != generation.get()) textures.remove(key, bitmap)
            } else bitmap.recycle()
        }
    }
    private fun notifyReady() {
        if (!disposed) main.post { if (!disposed) { decor.get()?.postInvalidateOnAnimation(); onReady?.invoke() } }
    }

    /** Both expensive raster effects are made once on the texture worker, never in draw(). */
    private fun ensureRasterAssets() {
        if (roundMask == null) {
            val mask = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
            Canvas(mask).drawRoundRect(RectF(0f, 0f, WF, HF), WF * .065f, WF * .065f, p)
            roundMask = mask
        }
        if (cardShadow == null) {
            val shadow = Bitmap.createBitmap(W + SHADOW_PAD * 2, H + SHADOW_PAD * 2, Bitmap.Config.ARGB_8888)
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.argb(77, 0, 0, 0)
                maskFilter = BlurMaskFilter(9f, BlurMaskFilter.Blur.NORMAL)
            }
            Canvas(shadow).drawRoundRect(RectF(SHADOW_PAD.toFloat(), SHADOW_PAD + 5f,
                SHADOW_PAD + WF, SHADOW_PAD + HF + 5f), WF * .065f, WF * .065f, p)
            cardShadow = shadow
        }
    }

    /** Raw source images are bounded to 16 MiB and touched only while holding renderLock. */
    private fun source(name: String): Bitmap? {
        sources[name]?.let { return it }
        if (name in missingSources) return null
        val bitmap = runCatching { assets.open("cards/$name.png").use { BitmapFactory.decodeStream(it) } }.getOrNull()
        if (bitmap == null) { missingSources += name; return null }
        sources[name] = bitmap; sourceBytes += bitmap.byteCount
        val iterator = sources.entries.iterator()
        while (sourceBytes > 16 * 1024 * 1024 && sources.size > 1 && iterator.hasNext()) {
            val oldest = iterator.next(); sourceBytes -= oldest.value.byteCount; oldest.value.recycle(); iterator.remove()
        }
        return bitmap
    }

    private fun renderClassic(c: Canvas, card: Card) {
        val image = source(if (card.isJoker) if (card.deckColor == DeckColor.RED) "card_joker_red" else "card_joker_blue"
            else "card_${card.suit!!.name.lowercase()}_${card.rank!!.label}")
        if (image == null) { renderPlain(c, card); return }
        if (card.isJoker) { crop(c, image, RectF(0f, 0f, 450f, 630f), fit(450f, 630f, box(.04f, .04f, .92f, .92f))); return }
        val rank = card.rank!!
        val rankInk = when {
            rank == Rank.ACE -> RectF(18f, 18f, 58f, 81f)
            rank in listOf(Rank.FIVE, Rank.SIX, Rank.EIGHT, Rank.NINE) -> RectF(20f, 18f, 57f, 81f)
            rank == Rank.SEVEN && card.suit!!.isRed -> RectF(18f, 18f, 58f, 81f)
            else -> RectF(18f, 18f, 59f, 81f)
        }
        val suitInk = when (card.suit) {
            Suit.HEARTS -> RectF(19f, 90f, 58f, 134f)
            Suit.DIAMONDS -> RectF(23f, 91f, 54f, 133f)
            Suit.CLUBS -> RectF(18f, 90f, 59f, 134f)
            else -> RectF(21f, 90f, 56f, 134f)
        }
        when {
            rank.rawValue >= 11 -> crop(c, image, RectF(64f, 56f, 386f, 574f), fit(322f, 518f, box(.20f, .16f, .60f, .68f)))
            rank == Rank.ACE && card.suit == Suit.SPADES -> crop(c, image, RectF(118.5f, 179.5f, 331.5f, 450.5f), fit(213f, 271f, box(.24f, .22f, .52f, .56f)))
            rank == Rank.ACE -> printedPip(c, image, suitInk, .5f, .5f, WF * .48f)
            else -> for (point in pips(rank.rawValue)) printedPip(c, image, suitInk, point.first, point.second, WF * .15f)
        }
        val height = WF * .14f; val inset = WF * .07f; val suitHeight = height * .5f; val gap = height * .28f
        val rankWidth = height * rankInk.width() / rankInk.height()
        val suitWidth = suitHeight * suitInk.width() / suitInk.height()
        fun corner() {
            crop(c, image, rankInk, RectF(inset, inset, inset + rankWidth, inset + height))
            val x = inset + (rankWidth - suitWidth) / 2
            crop(c, image, suitInk, RectF(x, inset + height + gap, x + suitWidth, inset + height + gap + suitHeight))
        }
        corner(); c.save(); c.rotate(180f, WF / 2, HF / 2); corner(); c.restore()
    }
    private fun printedPip(c: Canvas, image: Bitmap, ink: RectF, x: Float, y: Float, height: Float) {
        val width = height * ink.width() / ink.height()
        c.save(); c.translate(x * WF, y * HF); if (y > .5f) c.rotate(180f)
        crop(c, image, ink, RectF(-width / 2, -height / 2, width / 2, height / 2)); c.restore()
    }

    private data class Art(val name: String, val region: RectF, val masks: List<RectF>? = null)
    private fun artwork(style: String, card: Card): Art? {
        val r = card.rank; val red = card.deckColor == DeckColor.RED
        if (style == "arab" || style == "kurdish") {
            val name = if (style == "arab") "deck_arab_art" else "deck_kurdish_art"
            if (card.isJoker) return Art(name, if (red) rect(1149, 19, 327, 452) else rect(1150, 498, 327, 480))
            return when (r) {
                Rank.JACK -> Art(name, rect(61, 498, 322, 481), listOf(rect(80,509,43,53),rect(80,577,43,49),rect(327,907,38,55),rect(319,846,45,44)))
                Rank.QUEEN -> Art(name, rect(414, 498, 339, 481), listOf(rect(433,509,56,59),rect(433,577,41,44),rect(681,902,56,59),rect(693,850,40,40)))
                Rank.KING -> Art(name, rect(781, 498, 336, 481), listOf(rect(805,510,47,53),rect(805,577,44,45),rect(1053,905,48,55),rect(1056,846,40,44)))
                Rank.ACE -> if (card.suit == Suit.SPADES) Art(name, rect(62, 19, 319, 452), aceMasks(rect(62,19,319,452))) else null
                else -> null
            }
        }
        if (style == "football" || style == "celebrities") {
            val name = if (style == "football") "deck_football_art" else "deck_celebrities_art"
            if (card.isJoker) return Art(name, rect(1019,515,368,486))
            return when (r) {
                Rank.JACK -> Art(name, rect(1018,21,369,466))
                Rank.QUEEN -> Art(name, rect(151,515,367,486))
                Rank.KING -> Art(name, rect(583,515,368,486))
                Rank.ACE -> if (card.suit == Suit.SPADES) Art(name, rect(150,21,367,466), aceMasks(rect(150,21,367,466))) else null
                else -> null
            }
        }
        if (card.isJoker) return if (red) Art("deck_classic_art", rect(1018,514,369,487)) else Art("deck_classic_extra", rect(794,29,617,958))
        return when (r) {
            Rank.JACK -> Art("deck_classic_extra", rect(124,29,611,958), emptyList())
            Rank.QUEEN -> Art("deck_classic_art", rect(151,515,366,486))
            Rank.KING -> Art("deck_classic_art", rect(583,515,368,486))
            Rank.ACE -> if (card.suit == Suit.SPADES) Art("deck_classic_art", rect(149,20,369,467), aceMasks(rect(149,20,369,467))) else null
            else -> null
        }
    }
    private fun renderApproved(c: Canvas, card: Card, style: String) {
        val paper = if (style == "arab" || style == "kurdish") Color.rgb(252,252,250) else Color.rgb(250,243,234)
        c.drawColor(paper)
        val art = artwork(style, card)
        val image = art?.let { source(it.name) }
        if (art != null && image != null) {
            crop(c, image, art.region, RectF(0f, 0f, WF, HF))
            if (!card.isJoker) {
                val masks = art.masks ?: listOf(relative(art.region,.018f,.012f,.205f,.275f), relative(art.region,.775f,.71f,.21f,.28f))
                val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = paper }
                for (mask in masks) c.drawRect(RectF((mask.left-art.region.left)/art.region.width()*WF, (mask.top-art.region.top)/art.region.height()*HF,
                    (mask.right-art.region.left)/art.region.width()*WF, (mask.bottom-art.region.top)/art.region.height()*HF), paint)
            }
        } else {
            val points = if (card.rank == Rank.ACE) listOf(.5f to .51f) else pips(card.rank?.rawValue ?: 0)
            for ((x,y) in points) vectorPip(c, card.suit ?: Suit.SPADES, x, y, WF * if (card.rank == Rank.ACE) .48f else .15f)
        }
        if (!card.isJoker) vectorIndices(c, card, style == "illustratedClassic" || style == "celebrities")
    }
    private fun renderPlain(c: Canvas, card: Card) {
        if (card.isJoker) {
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = BLACK_INK; textSize = 36f; typeface = Typeface.DEFAULT_BOLD; textAlign = Paint.Align.CENTER }
            c.drawText("JOKER", WF/2, HF/2, p)
        } else {
            for ((x,y) in if (card.rank == Rank.ACE) listOf(.5f to .5f) else pips(card.rank!!.rawValue)) vectorPip(c, card.suit!!, x, y, WF * if (card.rank == Rank.ACE) .48f else .15f)
            vectorIndices(c, card, true)
        }
    }
    private fun vectorIndices(c: Canvas, card: Card, serif: Boolean) {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = if (card.suit!!.isRed) RED_INK else BLACK_INK; typeface = if (serif) Typeface.create("serif",Typeface.BOLD) else Typeface.create("sans-serif-medium",Typeface.NORMAL); textSize = 100f }
        val rank = Path(); paint.getTextPath(card.rank!!.label,0,card.rank.label.length,0f,0f,rank)
        val bounds = RectF(); rank.computeBounds(bounds,true)
        val height = WF*.14f; val scale = height/bounds.height().coerceAtLeast(1f)
        rank.transform(Matrix().apply { setValues(floatArrayOf(scale,0f,-bounds.left*scale,0f,scale,-bounds.top*scale,0f,0f,1f)) })
        val width = bounds.width()*scale; val inset=WF*.07f
        fun corner() {
            c.save(); c.translate(inset,inset); c.drawPath(rank,paint)
            val sh=height*.5f; val path=suitPath(card.suit!!)
            val sb=RectF(); path.computeBounds(sb,true); val sw=sb.width()*sh/sb.height()
            c.translate((width-sw)/2,height+height*.28f); c.scale(sh/sb.height(),sh/sb.height()); c.drawPath(path,paint); c.restore()
        }
        corner();c.save();c.rotate(180f,WF/2,HF/2);corner();c.restore()
    }
    private fun vectorPip(c:Canvas,suit:Suit,x:Float,y:Float,height:Float) {
        val path=suitPath(suit); val bounds=RectF();path.computeBounds(bounds,true)
        val p=Paint(Paint.ANTI_ALIAS_FLAG).apply{color=if(suit.isRed)RED_INK else BLACK_INK}
        c.save();c.translate(x*WF,y*HF);if(y>.5f)c.rotate(180f);c.scale(height/bounds.height(),height/bounds.height());c.translate(-bounds.centerX(),-bounds.centerY());c.drawPath(path,p);c.restore()
    }
    private fun suitPath(suit:Suit)=Path().apply {
        when(suit) {
            Suit.HEARTS->{moveTo(.5f,1f);cubicTo(.38f,.86f,0f,.54f,0f,.28f);cubicTo(0f,-.02f,.36f,-.12f,.5f,.16f);cubicTo(.64f,-.12f,1f,-.02f,1f,.28f);cubicTo(1f,.54f,.62f,.86f,.5f,1f);close()}
            Suit.DIAMONDS->{moveTo(.38f,0f);lineTo(.76f,.5f);lineTo(.38f,1f);lineTo(0f,.5f);close()}
            Suit.SPADES->{moveTo(.5f,0f);cubicTo(.38f,.14f,0f,.43f,0f,.64f);cubicTo(0f,.89f,.32f,.98f,.45f,.74f);lineTo(.33f,1f);lineTo(.67f,1f);lineTo(.55f,.74f);cubicTo(.68f,.98f,1f,.89f,1f,.64f);cubicTo(1f,.43f,.62f,.14f,.5f,0f);close()}
            Suit.CLUBS->{
                addCircle(.5f,.25f,.25f,Path.Direction.CW)
                addCircle(.25f,.60f,.25f,Path.Direction.CW)
                addCircle(.75f,.60f,.25f,Path.Direction.CW)
                // Match the circles' winding so the stem fills their overlap.
                moveTo(.45f,.45f);lineTo(.55f,.45f);lineTo(.68f,1f);lineTo(.32f,1f);close()
            }
        }
    }

    private fun renderBack(c:Canvas,red:Boolean,style:String) {
        if(style=="classic") { source(if(red)"card_back_red" else "card_back_blue")?.let{crop(c,it,RectF(0f,0f,it.width.toFloat(),it.height.toFloat()),RectF(0f,0f,WF,HF));return} }
        val ink=when(style){"emerald"->if(red)Color.rgb(189,143,51)else Color.rgb(13,107,77);"onyx"->if(red)Color.rgb(41,41,48)else Color.rgb(140,148,161);"royal"->if(red)Color.rgb(107,48,153)else Color.rgb(10,120,133);"madridBarcelona"->if(red)Color.rgb(246,244,237)else Color.rgb(14,48,122);"duhokZakho"->if(red)Color.rgb(204,19,41)else Color.rgb(6,48,145);else->if(red)RED_BACK else BLUE_BACK}
        val trim=when(style){"onyx"->if(red)Color.rgb(199,168,102)else Color.WHITE;"madridBarcelona"->if(red)Color.rgb(163,120,48)else Color.rgb(143,14,48);"duhokZakho"->if(red)Color.WHITE else Color.rgb(247,194,20);else->Color.rgb(231,216,166)}
        val p=Paint(Paint.ANTI_ALIAS_FLAG).apply{color=ink};c.drawRoundRect(box(.025f,.018f,.95f,.964f),10f,10f,p)
        c.save();c.clipRect(box(.05f,.04f,.90f,.92f))
        p.color=trim;p.alpha=if(style=="madridBarcelona"||style=="duhokZakho")150 else 100;p.strokeWidth=1.2f
        if(style=="madridBarcelona"||style=="duhokZakho")for(x in -30..W step 26){p.style=Paint.Style.FILL;c.drawRect(x.toFloat(),0f,x+12f,HF,p)}
        else for(x in -H..W step 15){c.drawLine(x.toFloat(),0f,x+HF,HF,p);c.drawLine(x.toFloat(),HF,x+HF,0f,p)}
        c.restore();p.alpha=255;p.style=Paint.Style.STROKE;p.strokeWidth=2.8f;c.drawRoundRect(box(.065f,.05f,.87f,.90f),9f,9f,p);p.strokeWidth=1f;c.drawRoundRect(box(.09f,.07f,.82f,.86f),7f,7f,p)
        val logo=when(style){"madridBarcelona"->if(red)"club_madrid"else"club_barcelona";"duhokZakho"->if(red)"club_zakho"else"club_duhok";else->null}
        val image=logo?.let{source(it)}
        if(image!=null)crop(c,image,RectF(0f,0f,image.width.toFloat(),image.height.toFloat()),fit(image.width.toFloat(),image.height.toFloat(),box(.18f,.27f,.64f,.46f)))
        else{p.style=Paint.Style.FILL;p.color=ink;c.drawOval(box(.22f,.30f,.56f,.40f),p);p.style=Paint.Style.STROKE;p.color=trim;p.strokeWidth=2f;c.drawOval(box(.22f,.30f,.56f,.40f),p);c.save();c.translate(WF*.35f,HF*.40f);c.scale(WF*.30f,WF*.30f);p.style=Paint.Style.FILL;c.drawPath(suitPath(Suit.SPADES),p);c.restore()}
    }

    private fun crop(c:Canvas,image:Bitmap,from:RectF,to:RectF) {c.drawBitmap(image,Rect(from.left.toInt(),from.top.toInt(),from.right.toInt(),from.bottom.toInt()),to,Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))}
    private fun fit(w:Float,h:Float,b:RectF):RectF {val s=minOf(b.width()/w,b.height()/h);return RectF(b.centerX()-w*s/2,b.centerY()-h*s/2,b.centerX()+w*s/2,b.centerY()+h*s/2)}
    private fun box(x:Float,y:Float,w:Float,h:Float)=RectF(x*WF,y*HF,(x+w)*WF,(y+h)*HF)
    private fun rect(x:Int,y:Int,w:Int,h:Int)=RectF(x.toFloat(),y.toFloat(),(x+w).toFloat(),(y+h).toFloat())
    private fun relative(b:RectF,x:Float,y:Float,w:Float,h:Float)=RectF(b.left+x*b.width(),b.top+y*b.height(),b.left+(x+w)*b.width(),b.top+(y+h)*b.height())
    private fun aceMasks(b:RectF)=listOf(relative(b,.018f,.012f,.205f,.33f),relative(b,.775f,.658f,.21f,.33f))
    private fun pips(value:Int):List<Pair<Float,Float>> {
        fun rows(vararg ys:Float)=ys.flatMap{listOf(.33f to it,.67f to it)}
        return when(value){2->listOf(.5f to .27f,.5f to .73f);3->pips(2)+(.5f to .5f);4->rows(.27f,.73f);5->pips(4)+(.5f to .5f);6->rows(.25f,.5f,.75f);7->rows(.25f,.75f)+listOf(.24f to .5f,.5f to .5f,.76f to .5f);8->rows(.23f,.41f,.59f,.77f);9->pips(8)+(.5f to .5f);10->pips(8)+listOf(.5f to .32f,.5f to .68f);else->emptyList()}
    }
    companion object {
        private const val W=220;private const val H=312;private const val WF=220f;private const val HF=312f;private const val BACK_KEY=10_000
        private const val SHADOW_PAD=32
        private val RED_BACK=Color.rgb(184,31,43);private val BLUE_BACK=Color.rgb(31,61,140)
        private val RED_INK=Color.rgb(194,4,9);private val BLACK_INK=Color.rgb(9,11,10)
        val FACE_STYLES=listOf("classic","illustratedClassic","kurdish","arab","football","celebrities")
        val BACK_STYLES=listOf("classic","emerald","onyx","royal","madridBarcelona","duhokZakho")
    }
}
