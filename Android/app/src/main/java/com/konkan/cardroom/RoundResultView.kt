package com.konkan.cardroom

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import com.konkan.cardroom.core.*

/** Native counterpart of the Apple round result. Coordinates are logical points/dp. */
class RoundResultView(
    private val controller: GameController,
    private val painter: CardPainter,
    private val onInvalidate: () -> Unit
) {
    private data class Hit(val bounds: RectF, val body: Boolean, val action: () -> Unit)
    private data class Row(val player: Player, val rect: RectF, val inspect: RectF?, val compact: Boolean)
    private data class Group(val cards: List<Card>, val rect: RectF, val step: Float)
    private data class TeamGroup(val side: Int, val rect: RectF)
    private val frame = RectF()
    private val body = RectF()
    private val next = RectF()
    private val roundPanel = RectF()
    private val matchPanel = RectF()
    private val finalCard = RectF()
    private val hits = mutableListOf<Hit>()
    private val rows = mutableListOf<Row>()
    private val winning = mutableListOf<Group>()
    private val teamGroups = mutableListOf<TeamGroup>()
    private val expanded = mutableSetOf<Int>()
    private val horizontal = mutableMapOf<Int, Float>()
    private val stripWidths = mutableMapOf<Int, Float>()
    private var focusedInspection: Int? = null
    private var scrollY = 0f
    private var maxScroll = 0f
    private var dirty = true
    private var roundKey = -1
    private var resultKey: RoundResult? = null
    private var paletteKey = ""
    private var titleLines = emptyList<String>()
    private var handLines = emptyList<String>()
    private var matchLines = emptyList<String>()
    private var titleTop = 0f
    private var handTop = 0f
    private var matchTop = 0f
    private var compactHeight = false
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 1f }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG)
    private val cardRect = RectF()
    private val crownPath = Path()
    private val palette get() = AndroidTheme.palette

    fun layout(rect: RectF) {
        if (frame != rect) { frame.set(rect); dirty = true }
        ensureLayout()
    }
    private fun ensureLayout() {
        val result = controller.state.result
        if (roundKey != controller.roundNumber || resultKey != result) {
            roundKey = controller.roundNumber; resultKey = result
            scrollY = 0f; expanded.clear(); horizontal.clear(); dirty = true
        }
        if (paletteKey != AndroidTheme.tableTheme) { paletteKey = AndroidTheme.tableTheme; dirty = true }
        if (!dirty || frame.width() <= 0 || frame.height() <= 0) return
        dirty = false; hits.clear(); rows.clear(); winning.clear(); teamGroups.clear(); stripWidths.clear()
        if (result == null) return
        compactHeight = frame.height() < 500
        val state = controller.state
        val teamWin = controller.configuration.teams == MatchTeams.OPPOSITE_PAIRS
        val title = if (teamWin) "${controller.sideName(controller.configuration.sideID(result.winnerIndex))} win the round"
            else if (result.winnerIndex == controller.localPlayerIndex) "You win the round!"
            else "${state.players[result.winnerIndex].name} wins the round"
        titleLines = wrap(title, frame.width() - 24, if(compactHeight)24f else 36f, AndroidTheme.serif)
        handLines = if (result.isPerfect) wrap("HAND · UNOPENED OPPONENTS PAY DOUBLE", frame.width() - 28, 13f, AndroidTheme.medium, 1.5f)
            else if (result.isKonkan) wrap("KONKAN · COMPLETE LAYOUT", frame.width() - 28, 13f, AndroidTheme.medium, 1.5f) else emptyList()
        matchLines = controller.matchWinnerName?.let { wrap("$it wins the match${if(controller.roundOutcome?.pointsChallengeSucceeded == false) " · points gap not covered" else ""}", frame.width() - 24, 26f, AndroidTheme.serif) } ?: emptyList()
        var y = frame.top + if(compactHeight)36 else 80
        titleTop = y; y += titleLines.size * if(compactHeight)28 else 42
        handTop = y + 3; if (handLines.isNotEmpty()) y = handTop + handLines.size * if(compactHeight)14 else 18
        matchTop = y + 3; if (matchLines.isNotEmpty()) y = matchTop + matchLines.size * if(compactHeight)25 else 31
        val label = if (controller.matchWinnerName == null) "Play next round" else "Start a new match"
        text.typeface = AndroidTheme.medium; text.textSize = 19f
        val bw = minOf(frame.width() - 24, text.measureText(label) + 86)
        next.set(frame.centerX() - bw / 2, y + if(compactHeight)8 else 14, frame.centerX() + bw / 2, y + if(compactHeight)48 else 68)
        hits += Hit(RectF(next), false) { controller.newGame(keepScores = true); onInvalidate() }
        body.set(frame.left + 12, next.bottom + if(compactHeight)12 else 20, frame.right - 12, frame.bottom - 12)
        val contentWidth = body.width().coerceAtLeast(1f)
        val melds = (state.table + state.finishedMelds).filter { it.ownerIndex == result.winnerIndex }
        val withDiscard = state.discard.lastOrNull() != null
        val groupWidth = if (withDiscard) (contentWidth - 100).coerceAtLeast(60f) else contentWidth
        var gx = body.left; var gy = body.top; var rowHeight = 0f
        for (meld in melds) {
            val available = groupWidth.coerceAtLeast(60f)
            val step = if (meld.cards.size <= 1) 0f else minOf(36f, (available - 60) / (meld.cards.size - 1)).coerceAtLeast(1f)
            val width = 60 + step * (meld.cards.size - 1)
            if (gx > body.left && gx + width > body.left + groupWidth) { gx = body.left; gy += rowHeight + 16; rowHeight = 0f }
            winning += Group(meld.cards, RectF(gx, gy, gx + width, gy + 85.2f), step)
            gx += width + 16; rowHeight = maxOf(rowHeight, 85.2f)
        }
        val meldBottom = if (melds.isEmpty()) body.top else gy + rowHeight
        var sectionsY = maxOf(meldBottom, body.top + if (withDiscard) 119f else 0f) + 20
        if (withDiscard) {
            val left = if (melds.isEmpty()) body.centerX() - 35 else body.right - 70
            finalCard.set(left, body.top, left + 70, body.top + 99.4f)
        } else finalCard.setEmpty()
        val sideBySide = contentWidth >= 720
        val rw = if (sideBySide) minOf(560f, (contentWidth - 22) * .59f) else contentWidth
        val rh = 18 + 14 + 12 + state.players.sumOf { rowHeight(it, rw - 36).toDouble() }.toFloat() + maxOf(0, state.players.size - 1) * 12 + 18 + if(teamWin) 132 else 0
        roundPanel.set(body.left, sectionsY, body.left + rw, sectionsY + rh)
        var ry = roundPanel.top + 44
        val orderedPlayers = if(teamWin)state.players.sortedBy { controller.configuration.sideID(it.id) } else state.players
        var activeSide = -1
        var teamTop = 0f
        for ((position, player) in orderedPlayers.withIndex()) {
            val side = controller.configuration.sideID(player.id)
            if(teamWin && side != activeSide) { activeSide=side;teamTop=ry;ry+=60 }
            val h = rowHeight(player, rw - 36)
            val rect = RectF(roundPanel.left + 18, ry, roundPanel.right - 18, ry + h)
            val compact = rect.width() < 400
            val collapsed = if (compact && player.hand.isNotEmpty()) 108f else 66f
            val inspect = if (player.id in expanded && player.hand.isNotEmpty()) RectF(rect.left + 10, rect.top + collapsed + 6, rect.right - 10, rect.bottom - 10) else null
            rows += Row(player, rect, inspect, compact)
            if (player.hand.isNotEmpty()) hits += Hit(RectF(rect.left, rect.top, rect.right, rect.top + collapsed), true) {
                if (!expanded.add(player.id)) expanded.remove(player.id)
                focusedInspection = player.id; dirty = true; onInvalidate()
            }
            if (inspect != null) {
                stripWidths[player.id] = inspect.width() - 16
                val max = (player.hand.size * 86 - 10 - stripWidths.getValue(player.id)).coerceAtLeast(0f)
                horizontal[player.id] = (horizontal[player.id] ?: 0f).coerceIn(0f, max)
                hits += Hit(RectF(inspect.right - 28, inspect.top, inspect.right, inspect.top + 26), true) { expanded.remove(player.id); dirty = true; onInvalidate() }
                if (max > 0) {
                    hits += Hit(RectF(inspect.right - 84, inspect.top, inspect.right - 58, inspect.top + 26), true) { shift(player.id, -stripWidths.getValue(player.id) * .7f) }
                    hits += Hit(RectF(inspect.right - 56, inspect.top, inspect.right - 30, inspect.top + 26), true) { shift(player.id, stripWidths.getValue(player.id) * .7f) }
                }
            }
            ry += h + 12
            if(teamWin && (position == orderedPlayers.lastIndex || controller.configuration.sideID(orderedPlayers[position+1].id) != side)) {
                teamGroups += TeamGroup(side,RectF(roundPanel.left+10,teamTop,roundPanel.right-10,ry))
                ry+=6
            }
        }
        val mw = if (sideBySide) contentWidth - rw - 22 else contentWidth
        val my = if (sideBySide) sectionsY else roundPanel.bottom + 18
        val mx = if (sideBySide) roundPanel.right + 22 else body.left
        val mh = 18 + 14 + 12 + controller.matchStandings.size * 57 + 6
        matchPanel.set(mx, my, mx + mw, my + mh)
        val bottom = maxOf(roundPanel.bottom, matchPanel.bottom) + 12
        maxScroll = (bottom - body.bottom).coerceAtLeast(0f)
        scrollY = scrollY.coerceIn(0f, maxScroll)
    }
    private fun rowHeight(player: Player, width: Float): Float {
        val base = if (width < 400 && player.hand.isNotEmpty()) 108f else 66f
        return base + if (player.id in expanded && player.hand.isNotEmpty()) 196f else 0f
    }

    fun draw(c: Canvas) {
        ensureLayout()
        val result = controller.state.result ?: return
        if (frame.width() <= 0 || frame.height() <= 0) return
        c.save(); c.clipRect(frame)
        crown(c, frame.centerX(), frame.top + if(compactHeight)20 else 47, if(compactHeight)24f else 46f, palette.accent)
        var y = titleTop
        for (line in titleLines) { label(c, line, frame.centerX(), y + if(compactHeight)23 else 34, if(compactHeight)24f else 36f, palette.cream, AndroidTheme.serif, Paint.Align.CENTER); y += if(compactHeight)28 else 42 }
        y = handTop
        for (line in handLines) { tracked(c, line, frame.centerX(), y + if(compactHeight)10 else 13, if(compactHeight)10f else 13f, 1.5f, palette.accent); y += if(compactHeight)14 else 18 }
        y = matchTop
        for (line in matchLines) { label(c, line, frame.centerX(), y + if(compactHeight)21 else 25, if(compactHeight)22f else 26f, palette.accent, AndroidTheme.serif, Paint.Align.CENTER); y += if(compactHeight)25 else 31 }
        round(c, next, 9f, palette.accent)
        label(c, if (controller.matchWinnerName == null) "Play next round" else "Start a new match", next.centerX(), next.centerY() + 6, 19f, Color.rgb(26,46,36), AndroidTheme.medium, Paint.Align.CENTER)
        c.save(); c.clipRect(body); c.translate(0f, -scrollY)
        for (group in winning) group.cards.forEachIndexed { i, card -> cardRect.set(group.rect.left + i * group.step, group.rect.top, group.rect.left + i * group.step + 60, group.rect.bottom); painter.draw(c, card, cardRect) }
        if (!finalCard.isEmpty) {
            controller.state.discard.lastOrNull()?.let { painter.draw(c, it, finalCard) }
            tracked(c, "FINAL DISCARD", finalCard.centerX(), finalCard.bottom + 18, 10f, 1.2f, palette.dim)
        }
        round(c, roundPanel, 18f, Color.argb(36,0,0,0))
        trackedLeft(c, "THIS ROUND", roundPanel.left + 18, roundPanel.top + 29, 11f, 2f, palette.accent)
        for(team in teamGroups) drawTeamHeader(c,team,result)
        for (row in rows) drawRow(c, row, result)
        drawMatch(c)
        c.restore()
        if (maxScroll > 0 && body.height() > 20) {
            val thumb = maxOf(24f, body.height() * body.height() / (body.height() + maxScroll))
            val top = body.top + (body.height() - thumb) * scrollY / maxScroll
            round(c, RectF(frame.right - 4, top, frame.right - 1, top + thumb), 2f, AndroidTheme.alpha(palette.dim, .45f))
        }
        c.restore()
    }
    private fun drawRow(c: Canvas, row: Row, result: RoundResult) {
        val p = row.player; val r = row.rect; val won = if(controller.configuration.teams == MatchTeams.OPPOSITE_PAIRS) controller.configuration.sideID(p.id) == controller.configuration.sideID(result.winnerIndex) else p.id == result.winnerIndex
        val teams=controller.configuration.teams == MatchTeams.OPPOSITE_PAIRS
        round(c, r, 12f, Color.argb(if (teams) 18 else if (won) 56 else 31,0,0,0), if(teams)null else AndroidTheme.alpha(palette.accent, if (won) .5f else .1f))
        val x = r.left + 12
        if (won && !teams) crown(c, x + 8, r.top + 23, 16f, palette.accent)
        label(c, p.name, x + if (won && !teams) 25 else 0, r.top + 28, 19f, palette.cream, AndroidTheme.medium)
        val status = if (won) (if(p.id != result.winnerIndex) "Winning partner · no penalty" else "Winner") else if (p.isOpen) "Opened · pays the cards left" else "Never opened · pays ${if (result.isPerfect) 200 else 100}"
        label(c, if(teams) "${p.hand.size} cards remaining" else status, x, r.top + 46, 11f, palette.dim)
        val points = (controller.roundOutcome?.penalties ?: result.penalties).getOrElse(p.id) { 0 }.toString()
        if(!teams) {
            label(c, "pts", r.right - 12, r.top + 33, 12f, palette.dim, AndroidTheme.sans, Paint.Align.RIGHT)
            label(c, points, r.right - 37, r.top + 34, 28f, if (won) palette.accent else palette.cream, AndroidTheme.serif, Paint.Align.RIGHT)
        }
        if (p.hand.isNotEmpty()) {
            val previewLeft = if (row.compact) x else x + 162
            val previewRight = if (row.compact || teams) r.right - 12 else r.right - 83
            val cards = p.hand.take(14)
            val step = if (cards.size <= 1) 0f else minOf(14f, ((previewRight-previewLeft-30)/(cards.size-1)).coerceAtLeast(1f))
            val top = if (row.compact) r.top + 56 else r.top + 11
            for ((i,card) in cards.withIndex()) { cardRect.set(previewLeft+i*step,top,previewLeft+i*step+30,top+42.6f); painter.draw(c,card,cardRect) }
        }
        row.inspect?.let { box ->
            round(c,box,10f,Color.argb(41,0,0,0))
            AndroidTheme.drawIcon(c,"cards",box.left+15,box.top+14,15f,palette.accent)
            label(c,"${p.hand.size} remaining cards",box.left+29,box.top+18,11f,palette.accent,AndroidTheme.medium)
            AndroidTheme.drawIcon(c,"close",box.right-14,box.top+14,15f,palette.dim)
            val max = (p.hand.size*86-10-(stripWidths[p.id]?:0f)).coerceAtLeast(0f)
            if(max>0) { AndroidTheme.drawIcon(c,"back",box.right-71,box.top+14,13f,palette.dim);AndroidTheme.drawIcon(c,"chevron",box.right-43,box.top+14,13f,palette.dim) }
            val strip=RectF(box.left+8,box.top+30,box.right-8,box.bottom-4)
            c.save();c.clipRect(strip)
            val offset=horizontal[p.id]?:0f
            for((i,card)in p.hand.withIndex()) {
                val left=strip.left+i*86-offset
                cardRect.set(left,strip.top+4,left+76,strip.top+111.8f)
                if(cardRect.right>=strip.left&&cardRect.left<=strip.right) {painter.draw(c,card,cardRect);label(c,card.label,left+38,strip.top+129,11f,palette.cream,AndroidTheme.medium,Paint.Align.CENTER)}
            }
            c.restore()
        }
    }
    private fun drawTeamHeader(c:Canvas,team:TeamGroup,result:RoundResult) {
        val won=team.side==controller.configuration.sideID(result.winnerIndex)
        val r=team.rect
        round(c,r,18f,AndroidTheme.alpha(palette.accent,if(won).045f else .015f),AndroidTheme.alpha(palette.accent,if(won).5f else .18f))
        val members=controller.state.players.filter { controller.configuration.sideID(it.id)==team.side }
        val code=members.joinToString(""){it.name.take(1).uppercase()}
        val x=r.left+14
        if(won)crown(c,x+9,r.top+24,18f,palette.accent)
        label(c,code,x+if(won)26 else 0,r.top+30,24f,palette.cream,AndroidTheme.medium)
        label(c,members.joinToString(" & "){it.name},x,r.top+48,11f,palette.dim)
        val penalty=controller.roundOutcome?.sidePenalties?.getOrNull(team.side) ?: 0
        label(c,"$penalty",r.right-38,r.top+35,29f,if(won)palette.accent else palette.cream,AndroidTheme.serif,Paint.Align.RIGHT)
        label(c,"pts",r.right-12,r.top+34,11f,palette.dim,AndroidTheme.sans,Paint.Align.RIGHT)
    }
    private fun drawMatch(c:Canvas) {
        round(c,matchPanel,18f,Color.argb(36,0,0,0))
        trackedLeft(c,"MATCH · ${controller.roundLabel.uppercase()}",matchPanel.left+18,matchPanel.top+29,11f,2f,palette.accent)
        var y=matchPanel.top+49
        for(p in controller.matchStandings) {
            val a=if(p.eliminated).55f else 1f
            label(c,p.name,matchPanel.left+18,y+17,17f,AndroidTheme.alpha(palette.cream,a),AndroidTheme.medium)
            if(p.eliminated) {
                text.textSize=17f;text.typeface=AndroidTheme.medium
                val ox=matchPanel.left+24+text.measureText(p.name)
                round(c,RectF(ox,y+2,ox+31,y+19),8f,Color.argb(25,255,255,255))
                label(c,"OUT",ox+15.5f,y+14,9f,AndroidTheme.alpha(palette.cream,a),AndroidTheme.medium,Paint.Align.CENTER)
            }
            label(c,p.score.toString(),matchPanel.right-18,y+19,20f,AndroidTheme.alpha(palette.cream,a),AndroidTheme.serif,Paint.Align.RIGHT)
            val bar=RectF(matchPanel.left+18,y+28,matchPanel.right-18,y+32)
            round(c,bar,2f,Color.argb(24,255,255,255))
            val part=RectF(bar.left,bar.top,bar.left+bar.width()*(controller.roundNumber.toFloat()/controller.configuration.effectiveRoundCount).coerceIn(0f,1f),bar.bottom)
            round(c,part,2f,AndroidTheme.alpha(if(p.eliminated)Color.rgb(230,102,89)else palette.accent,a))
            y+=57
        }
    }

    fun tap(x:Float,y:Float):Boolean {
        ensureLayout()
        if(!frame.contains(x,y))return false
        for(hit in hits.asReversed()) {
            if(hit.body&&!body.contains(x,y))continue
            if(hit.bounds.contains(x,if(hit.body)y+scrollY else y)){hit.action();return true}
        }
        rows.firstOrNull{it.inspect?.contains(x,y+scrollY)==true}?.let{focusedInspection=it.player.id}
        return true
    }
    /** Positive delta advances down the result, matching the table's finger-up scroll convention. */
    fun scroll(deltaY:Float) {ensureLayout();scrollY=(scrollY+deltaY).coerceIn(0f,maxScroll);onInvalidate()}
    /** Optional horizontal gesture hook; arrow controls also expose every card without it. */
    fun scrollHorizontal(deltaX:Float) {focusedInspection?.let{shift(it,deltaX)}}
    private fun shift(id:Int,amount:Float) {
        val count=controller.state.players.firstOrNull{it.id==id}?.hand?.size?:return
        val max=(count*86-10-(stripWidths[id]?:0f)).coerceAtLeast(0f)
        horizontal[id]=((horizontal[id]?:0f)+amount).coerceIn(0f,max);focusedInspection=id;onInvalidate()
    }

    private fun round(c:Canvas,r:RectF,radius:Float,color:Int,border:Int?=null) {
        fill.color=color;c.drawRoundRect(r,radius,radius,fill)
        if(border!=null){edge.color=border;c.drawRoundRect(r,radius,radius,edge)}
    }
    private fun label(c:Canvas,value:String,x:Float,y:Float,size:Float,color:Int,face:Typeface=AndroidTheme.sans,align:Paint.Align=Paint.Align.LEFT) {
        text.typeface=face;text.textSize=size;text.color=color;text.textAlign=align;c.drawText(value,x,y,text)
    }
    private fun tracked(c:Canvas,value:String,cx:Float,y:Float,size:Float,gap:Float,color:Int) {
        text.typeface=AndroidTheme.medium;text.textSize=size
        val width=text.measureText(value)+maxOf(0,value.length-1)*gap
        trackedLeft(c,value,cx-width/2,y,size,gap,color)
    }
    private fun trackedLeft(c:Canvas,value:String,x:Float,y:Float,size:Float,gap:Float,color:Int) {
        text.typeface=AndroidTheme.medium;text.textSize=size;text.color=color;text.textAlign=Paint.Align.LEFT
        var dx=x;for(char in value){val s=char.toString();c.drawText(s,dx,y,text);dx+=text.measureText(s)+gap}
    }
    private fun wrap(value:String,width:Float,size:Float,face:Typeface,tracking:Float=0f):List<String> {
        text.typeface=face;text.textSize=size
        val result=mutableListOf<String>();var line=""
        for(word in value.split(' ')){val next=if(line.isEmpty())word else "$line $word";if(line.isNotEmpty()&&text.measureText(next)+maxOf(0,next.length-1)*tracking>width){result+=line;line=word}else line=next}
        if(line.isNotEmpty())result+=line
        return result
    }
    private fun crown(c:Canvas,cx:Float,cy:Float,size:Float,color:Int) {
        val p=crownPath;p.reset();val x=cx-size/2;val y=cy-size/2
        p.moveTo(x,y+size*.25f);p.lineTo(x+size*.23f,y+size*.48f);p.lineTo(cx,y+size*.08f);p.lineTo(x+size*.77f,y+size*.48f);p.lineTo(x+size,y+size*.25f);p.lineTo(x+size*.87f,y+size*.82f);p.lineTo(x+size*.13f,y+size*.82f);p.close()
        fill.color=color;c.drawPath(p,fill);c.drawRoundRect(RectF(x+size*.13f,y+size*.88f,x+size*.87f,y+size*.99f),size*.04f,size*.04f,fill)
    }
}
