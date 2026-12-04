package com.konkan.cardroom

import android.content.Context
import android.graphics.*
import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.os.Handler
import android.os.Looper
import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import android.view.MotionEvent
import android.view.View
import android.view.animation.PathInterpolator
import com.konkan.cardroom.core.*
import java.util.UUID
import kotlin.math.*

/** A single hardware-accelerated card table. Rules/searches live in GameController;
 * frames only place cached card textures and interpolate active motions. */
class CanvasGameView(context: Context, private val controller: GameController) : View(context) {
    var onMenu: (() -> Unit)? = null
    var onSettings: (() -> Unit)? = null
    var onHelp: (() -> Unit)? = null
    var onResult: (() -> Unit)? = null
    private val painter = CardPainter(context)
    var cardFaceStyle: String = "classic"
        set(value) { if (field != value) { field = value; painter.faceStyle = value; painter.preload(); invalidate() } }
    var cardBackStyle: String = "classic"
        set(value) { if (field != value) { field = value; painter.backStyle = value; painter.preload(); invalidate() } }
    var soundEnabled: Boolean = true
        set(value) { field = value; AndroidSound.enabled = value }
    var bottomSafeInset: Float = 0f
        set(value) {
            val next = value.coerceAtLeast(0f)
            if (field == next) return
            field = next; viewH = (height / density - next).coerceAtLeast(0f)
            rebuildFelt(); layoutDirty = true; sceneCache.invalidate(); invalidate()
        }
    private val ui = Handler(Looper.getMainLooper())
    private val density = resources.displayMetrics.density
    private val cream: Int get() = AndroidTheme.palette.cream
    private val gold: Int get() = AndroidTheme.palette.accent
    private val muted: Int get() = AndroidTheme.palette.dim
    private val mint: Int get() = AndroidTheme.palette.ready
    private val ink = Color.rgb(9, 34, 27)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL) }
    private val serif = Typeface.create("serif", Typeface.NORMAL)
    private val normal = Typeface.create("sans-serif", Typeface.NORMAL)
    private val boldFace = Typeface.create("sans-serif-medium", Typeface.BOLD)
    private val deckVertices = FloatArray((12 + 1) * 2 * 2)
    private val motionCurve = PathInterpolator(.42f, 0f, .58f, 1f)
    private val settleCurve = PathInterpolator(0f, 0f, .58f, 1f)
    private val particlePath = Path()
    private var choiceTitle = ""
    private var choiceSubtitle = emptyList<String>()
    private val deckPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val working = RectF()
    private var backgroundBitmap: Bitmap? = null
    private val backgroundPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    private val sceneCache = TableSceneCache()
    private val resultView = RoundResultView(controller, painter) { sceneCache.invalidate(); layoutDirty = true; invalidate() }
    private var cachedHidden = emptySet<Int>()
    private var cachedTheme = ""
    private var compact = true
    private var shortRoom = false
    private val contentBounds = RectF()
    private val tablePanel = RectF()
    private val tableCore = RectF()
    private val centerBlocked = RectF()
    private var showsPileLabels = true
    private val clockRect = RectF()
    private val errorRect = RectF()
    private var weave: Shader? = null
    private var viewW = 0f
    private var viewH = 0f
    private var safeX = 0f
    private var safeY = 0f
    private var layoutDirty = true
    private var released = false
    private var lastMotionID = 0L

    private data class Seat(val player: Player, val count: Int, val score: Int)
    private data class Snapshot(
        val hand: List<Card>, val selected: Set<Int>, val ready: List<Meld>, val ranges: List<IntRange>,
        val table: List<Meld>, val discard: List<Card>, val seats: List<Seat>, val phase: TurnPhase,
        val actor: Int, val local: Int?, val canArrange: Boolean, val canAct: Boolean, val canMeld: Boolean,
        val canMeldAll: Boolean, val handFinish: Boolean, val isOpen: Boolean, val prepared: Int,
        val opening: Int, val points: Int, val phaseText: String, val stock: Int, val score: Int,
        val round: Int, val error: String?, val pickup: Boolean, val hasDraft: Boolean,
        val motions: List<CardMotion>, val dealing: Boolean, val dealStage: GameController.DealStage?,
        val choice: Boolean, val options: List<Meld>, val result: Boolean, val declaration: Boolean
    )
    private lateinit var model: Snapshot
    private data class Button(val rect: RectF, val label: String, val enabled: Boolean = true, val primary: Boolean = false, val action: () -> Unit)
    private data class TableCell(val meld: Meld, val rect: RectF, val cardRects: List<RectF>, val contentWidth: Float = rect.width())
    private data class MeldFlightOrigin(val card: RectF, val viewport: RectF)
    private data class ReadyBadge(val index: Int, val rect: RectF, val points: Int, val canMeld: Boolean)
    private val buttons = ArrayList<Button>()
    private val cells = ArrayList<TableCell>()
    private val allCells = LinkedHashMap<UUID, TableCell>()
    private var meldFlow = MeldFlowResult(emptyList(), 1, emptyList())
    private val cardPans = HashMap<UUID, Float>()
    private val badges = ArrayList<ReadyBadge>()
    private val handRects = LinkedHashMap<Int, RectF>()
    private val cardFrames = HashMap<Int, RectF>()
    private var oldFrames = HashMap<Int, RectF>()
    private val motionOrigins = HashMap<Long, RectF>()
    private val meldFlightOrigins = HashMap<Long, MeldFlightOrigin>()
    private val seatFrames = HashMap<Int, RectF>()
    private val choiceButtons = ArrayList<Button>()
    private val choicePanel = RectF()
    private val choiceBody = RectF()
    private var choiceScroll = 0f
    private var choiceMaxScroll = 0f
    private val stockRect = RectF()
    private val discardRect = RectF()
    private val dealerRect = RectF()
    private val handPanel = RectF()
    private val handZone = RectF()
    private val tableZone = RectF()
    private val menuRect = RectF()
    /** Logical dp inside the Activity’s existing system-bar/cutout safe area. */
    fun gameplayMenuBounds(): RectF = RectF(menuRect)
    private var handWidth = 76f
    private var handHeight = 108f
    private var handStep = 20f
    private var handTop = 0f
    private var titleY = 0f
    private var infoStartY = 0f
    private var statusLines: List<String> = emptyList()
    private var handSubtitleError: String? = null
    private var panMeldID: UUID? = null
    private var panTouchX = 0f
    private var panningMeld = false
    private var reorderStarts = 0L
    private var reorderFrom: Map<Int, RectF> = emptyMap()
    private var downCard: Card? = null
    private var downX = 0f
    private var downY = 0f
    private var touchX = 0f
    private var touchY = 0f
    private var dragging = false
    private var dragIDs: List<Int> = emptyList()
    private var dragOffsetX = 0f
    private var dragOffsetY = 0f
    private var dragInsertion = 0
    private var dragFrames: Map<Int, RectF> = emptyMap()
    private var previewFrom: Map<Int, RectF> = emptyMap()
    private var previewTo: Map<Int, RectF> = emptyMap()
    private var previewStarts = 0L
    private var previewBoundary = -2
    private var releaseFrames: Map<Int, RectF>? = null
    private var settlingIDs = emptySet<Int>()
    private val droppedOrigins = HashMap<Int, RectF>()
    private val occlusionPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_OUT) }
    private var scrollTouch = false
    private var lastTapID = -1
    private var lastTapTime = 0L
    private var lastTapX = 0f
    private var lastTapY = 0f
    private var shufflePhase = 0f
    private var zoomedMeldID: UUID? = null
    private var zoomCell: TableCell? = null
    private var zoomProgress = 0f
    private var zoomPinned = false
    private var zoomAnimator: ValueAnimator? = null
    private val zoomHit = RectF()

    init {
        isFocusable = true
        setWillNotDraw(false)
        controller.onChanged = { refresh() }
        controller.onSound = { playSound(it) }
        painter.onReady = { sceneCache.invalidate(); postInvalidateOnAnimation() }
        painter.preload()
        AndroidSound.prepare(context)
        refresh()
    }

    private fun refresh() {
        if (released) return
        val prior = if (::model.isInitialized) model else null
        oldFrames = HashMap(cardFrames.mapValues { RectF(it.value) })
        val state = controller.state
        val hand = controller.hand
        val ready = controller.readyMelds
        model = Snapshot(hand, controller.selected, ready, controller.readyRanges,
            controller.visibleTable, controller.visibleDiscard,
            controller.draft.players.mapIndexed { i, p -> Seat(p, controller.heldCount(p), controller.scores.getOrElse(i) { 0 }) },
            state.phase, state.currentPlayerIndex, controller.localPlayerIndex, controller.canArrange,
            controller.canAct, controller.canMeld, controller.canMeldAll, controller.canFinishHand,
            controller.human.isOpen, controller.preparedPoints, controller.openingPoints, controller.handPoints,
            controller.phaseLabel, controller.stockCount, controller.humanScore, controller.roundNumber,
            controller.error, state.drawnDiscardID != null, controller.actions.isNotEmpty(), controller.cardMotions,
            controller.isDealing, controller.dealStage, controller.showingMeldChoice, controller.options, controller.showsResult, controller.canDeclareKonkan)
        if (prior != null && dragging && prior.hand.map { it.id } != hand.map { it.id }) {
            dragging = false; dragIDs = emptyList(); previewTo = emptyMap(); previewFrom = emptyMap()
        }
        if (prior != null && !model.dealing && prior.hand.map { it.id }.toSet() == hand.map { it.id }.toSet() && (releaseFrames != null || prior.hand.map { it.id } != hand.map { it.id })) {
            reorderFrom = releaseFrames ?: HashMap(handRects.mapValues { RectF(it.value) })
            if (releaseFrames == null) settlingIDs = emptySet()
            releaseFrames = null; reorderStarts = System.nanoTime()
        }
        captureMeldFlightOrigins()
        val last = model.motions.maxOfOrNull { it.id } ?: 0L
        if (zoomCell != null && (model.selected.isNotEmpty() || model.choice || model.result || model.dealing ||
                prior?.hand != model.hand || model.table.firstOrNull { it.id == zoomedMeldID } != zoomCell?.meld || last > lastMotionID)) clearZoom(true)
        lastMotionID = last
        contentDescription = "Konkan. ${controller.roundLabel}. ${model.phaseText}. ${model.selected.size} selected. Your hand: ${hand.joinToString { it.label }}. ${if(controller.configuration.teams == MatchTeams.OPPOSITE_PAIRS) "Team" else "Your"} penalty total ${model.score}." + (model.error?.let { " $it" } ?: "")
        if (model.error != null && model.error != prior?.error) announceGameError(model.error!!)
        layoutDirty = true
        sceneCache.invalidate()
        invalidate()
        if (prior?.result != model.result || prior?.hand?.isEmpty() != hand.isEmpty()) {
            ui.post { if (!released) onResult?.invoke() }
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        clearZoom(true)
        viewW = w / density; viewH = (h / density - bottomSafeInset).coerceAtLeast(0f)
        rebuildFelt(); layoutDirty = true; sceneCache.invalidate()
    }
    private fun rebuildFelt() {
        if (width <= 0 || height <= 0) return
        cachedTheme = AndroidTheme.tableTheme
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val c = Canvas(bitmap); c.scale(density, density)
        val pal = AndroidTheme.palette
        c.drawColor(pal.feltBase)
        fill.color = Color.WHITE
        fill.shader = RadialGradient(viewW * .5f, viewH * .38f, max(viewW, viewH) * .72f, pal.feltLight, pal.feltDark, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, viewW, viewH, fill); fill.shader = null
        // Match the exact 120-point sparse weave in FeltBackground; bake only on resize/theme.
        for (row in 0 until ceil(viewH / 120).toInt()) for (col in 0 until ceil(viewW / 120).toInt()) {
            for (r in 0 until 30) for (q in 0 until 30) if ((r * 17 + q * 13) % 5 == 0) {
                val x = col * 120 + q * 4 + (r * 7 + q) % 3f
                val y = row * 120 + r * 4 + (q * 3 + r) % 3f
                fill.color = if ((r + q) % 2 == 0) Color.argb(9, 255, 255, 255) else Color.argb(19, 0, 0, 0)
                c.drawRect(x, y, x + .65f, y + 1.25f, fill)
            }
        }
        backgroundBitmap = bitmap
        sceneCache.invalidate()
    }

    private fun wrap(text: String, width: Float, size: Float, maxLines: Int = 2): List<String> {
        textPaint.textSize = size; textPaint.typeface = normal
        val result = ArrayList<String>(); var line = ""
        for (word in text.split(' ')) {
            val next = if (line.isEmpty()) word else "$line $word"
            if (line.isNotEmpty() && textPaint.measureText(next) > width) {
                if (result.size == maxLines - 1) {
                    var clipped = line
                    while (clipped.isNotEmpty() && textPaint.measureText(clipped + "…") > width) clipped = clipped.dropLast(1)
                    result += clipped + "…"; line = ""; break
                }
                result += line; line = word
            } else line = next
        }
        if (line.isNotEmpty() && result.size < maxLines) result += line
        return result
    }

    private fun layoutTable() {
        layoutDirty = false
        sceneCache.invalidate()
        buttons.clear(); cells.clear(); badges.clear(); handRects.clear(); cardFrames.clear(); seatFrames.clear(); choiceButtons.clear()
        val w = viewW; val h = viewH
        if (w <= 0 || h <= 0) return
        compact = w < 700
        shortRoom = h < 600 && w > h
        val gap = if(shortRoom)2f else if (compact) 4f else 5f
        contentBounds.set(0f, 0f, w, h)
        menuRect.set(w - 52, 8f, w - 8, 52f)
        val rowWidth = max(160f, w - if (compact) 12 else 24)
        val count = max(1, model.hand.size)
        handWidth = TableLayoutGeometry.handCardWidth(rowWidth, h, compact, count)
        handHeight = handWidth * 1.42f
        val showing = TableLayoutGeometry.handCardExposure(handWidth, shortRoom)
        handStep = if (count > 1) min(handWidth * .62f, (rowWidth - handWidth) / (count - 1)) else handWidth
        val lift = (handWidth * .11f).roundToInt().toFloat()
        val topInset = max(if (model.selected.isEmpty()) 3f else lift + 3, if (model.ready.isEmpty() || dragging) 3f else 15f)
        val panelPadding = if (compact) 6f else 12f
        data class Act(val title: String, val width: Float, val enabled: Boolean, val primary: Boolean, val run: () -> Unit)
        val acts = ArrayList<Act>()
        fun action(control: HandControl, title: String = control.title, enabled: Boolean = true,
                   primary: Boolean = false, run: () -> Unit) {
            acts += Act(title, buttonWidth(title, control.minimumWidth), enabled, primary, run)
        }
        if (model.hasDraft) action(HandControl.UNDO) { controller.clearDraft() }
        if (model.pickup && model.canAct) action(HandControl.PUT_BACK) { controller.undoDraw() }
        if (model.declaration) action(HandControl.DECLARE) { controller.declareKonkan() }
        if (model.handFinish) action(HandControl.FINISH, primary = true) { controller.finishHand() }
        if (model.canMeldAll) action(HandControl.MELD_ALL, "Meld all · ${model.ready.sumOf { it.points }}", primary = true) { controller.meldAll() }
        if (controller.canMeldSelection) action(HandControl.MELD) { controller.meldSelected() }
        if (controller.canDiscardSelection) action(HandControl.DISCARD, primary = true) { controller.discard() }
        if (model.selected.size >= 2) action(HandControl.GROUP, enabled = model.canArrange) { controller.groupSelectedAtFront() }
        if (model.selected.size == 2) action(HandControl.SWITCH, enabled = model.canArrange) { controller.switchSelected() }
        if (model.selected.isNotEmpty()) action(HandControl.CLEAR) { controller.clearSelection() }
        val buttonGap = TableLayoutGeometry.controlGap
        val controlHeight = TableLayoutGeometry.controlHeight
        val headerLeft = panelPadding + handDetailsWidth + 12
        val headerRight = w - panelPadding - 130
        val headingWidth = if (shortRoom || !compact) headerRight - headerLeft else 0f
        val controlsWidth = w - panelPadding * 2
        val controlRows = TableLayoutGeometry.handControlRows(acts.map { it.width }, headingWidth, controlsWidth)
        val headerActions = acts.take(controlRows.headingCount)
        val rows = controlRows.rows.map { acts.subList(it.first, it.last + 1) }
        val defaultHeaderH = if (shortRoom) 28f else 31f
        val headerH = controlRows.headingHeight(defaultHeaderH)
        val actionsH = controlRows.rowsHeight(gap)
        val hideHand = model.result || controller.isEliminated
        val handPad = if(shortRoom)6f else if(compact)8f else 10f
        val controlMode = when {
            controller.roundRules.roles.firstOrNull() == MatchRole.FORCED_KONKAN -> HandControlMode.FORCED_KONKAN
            controller.roundRules.canDeclareKonkan(0) -> HandControlMode.OPTIONAL_KONKAN
            else -> HandControlMode.POINTS
        }
        val maxCardWidth = TableLayoutGeometry.handCardWidth(rowWidth, h, compact, 1)
        val maxInset = max(15f, (maxCardWidth * .11f).roundToInt() + 3f)
        val reservedControls = TableLayoutGeometry.reservedHandControls(handControlWidths, controlMode,
            headingWidth, controlsWidth, defaultHeaderH, gap)
        // Board clearance depends on the viewport and round role. Turn and selection changes only affect the hand.
        val reservedHandH = if (hideHand) 0f else handPad + reservedControls + gap +
            TableLayoutGeometry.handCardExposure(maxCardWidth, shortRoom) + maxInset
        val handContentH = handPad + headerH + gap + actionsH + showing + topInset
        val availableErrorH = reservedHandH - handContentH
        val showErrorText = !shortRoom && (!compact || h >= 700)
        val errorLines = if (showErrorText) ((availableErrorH - 20 - gap) / 16).toInt().coerceIn(0, 3) else 0
        statusLines = if (errorLines == 0) emptyList() else model.error?.let { wrap(it, w - 32, 12f, errorLines) }.orEmpty()
        val subtitleWidth = min(handDetailsWidth, w - panelPadding * 2 - 130)
        handSubtitleError = model.error?.takeIf { showErrorText && statusLines.isEmpty() && subtitleWidth > 0 }?.let {
            wrap(it, subtitleWidth, 10f, 1).firstOrNull()
        }
        val errorH = if (statusLines.isEmpty()) 0f else statusLines.size * 16f + 20 + gap
        val handH = if (hideHand) 0f else handContentH + errorH
        handPanel.set(0f, h - handH, w, h)
        titleY = handPanel.top + handPad + 10
        handTop = h - showing
        var hx = headerRight - headerActions.sumOf { it.width.toDouble() }.toFloat() -
            max(0, headerActions.size - 1) * buttonGap
        for (a in headerActions) {
            buttons += Button(RectF(hx, handPanel.top + handPad, hx + a.width, handPanel.top + handPad + controlHeight), a.title, a.enabled, a.primary, a.run)
            hx += a.width + buttonGap
        }
        var rowY = handPanel.top + handPad + headerH + gap
        for (row in rows) {
            val width = row.sumOf { it.width.toDouble() }.toFloat() + (row.size - 1) * buttonGap
            var x = w - panelPadding - width
            for (a in row) {
                buttons += Button(RectF(x, rowY, x + a.width, rowY + controlHeight), a.title, a.enabled, a.primary, a.run)
                x += a.width + buttonGap
            }
            rowY += controlHeight + buttonGap
        }
        if (rows.isNotEmpty()) rowY += gap - buttonGap
        errorRect.setEmpty()
        if (statusLines.isNotEmpty()) {
            errorRect.set(panelPadding, rowY, w - panelPadding, rowY + errorH - gap)
            infoStartY = rowY + if(shortRoom)16 else 22
        }
        val span = if (model.hand.isEmpty()) handWidth else handWidth + handStep * (model.hand.size - 1)
        val x0 = (w - span) / 2
        handZone.set(panelPadding, handTop - topInset - 4, w - panelPadding, h)
        model.hand.forEachIndexed { i, card ->
            val y = handTop - if (card.id in model.selected) lift else 0f
            val r = RectF(x0 + i * handStep, y, x0 + i * handStep + handWidth, y + handHeight)
            handRects[card.id] = r; cardFrames[card.id] = r
        }
        model.ranges.forEachIndexed { i, range ->
            val first = model.hand.getOrNull(range.first)?.id?.let { handRects[it] }
            if (first != null) {
                val right = if (range.last < model.hand.lastIndex) handRects[model.hand[range.last + 1].id]!!.left - 1.5f else handRects[model.hand[range.last].id]!!.right + 2
                val canMeld = controller.canMeldReady(i)
                val labelW = if (canMeld) 76f else 49f
                val middle = (first.left - 2 + right) / 2
                badges += ReadyBadge(i, RectF(middle - labelW / 2, handTop - 12, middle + labelW / 2, handTop + 6), model.ready.getOrNull(i)?.points ?: 0, canMeld)
            }
        }
        val margin = if (compact) 10f else 18f
        val tableGap = if (compact) 8f else 12f
        val local = model.local ?: 0
        val hasSideOpponents = model.local != null && model.seats.size > 2 && !model.result
        fun seatAt(offset: Int) = model.seats.firstOrNull { it.player.id == (local + offset) % model.seats.size }
        val across = if (model.result) null else if (model.seats.size == 2) model.seats.firstOrNull { it.player.id != model.local }
            else if (model.seats.size == 4) seatAt(2) else null
        if (across != null) {
            val width = min(110f, (menuRect.left - 16).coerceAtLeast(64f))
            val cx = (w / 2).coerceAtMost(menuRect.left - 8 - width / 2)
            seatFrames[across.player.id] = RectF(cx - width / 2, 8f, cx + width / 2, 44f)
        }
        // The touch target, not just the painted circle, has a ten-point gap above the table.
        tablePanel.set(margin, menuRect.bottom + 10, w - margin, handPanel.top - tableGap)
        tableCore.set(tablePanel)
        tableCore.bottom = h - reservedHandH - tableGap
        val innerPad = if (shortRoom) 6f else if (compact) 8f else 14f
        tableZone.set(tablePanel); tableZone.inset(innerPad, innerPad)
        val coreZone = RectF(tableCore).apply { inset(innerPad, innerPad) }
        val pileWidth = if (compact) 50f else 66f
        val referencePiles = TableLayoutGeometry.piles(tableCore.flow(), pileWidth, true)
        val geometry = TableLayoutGeometry.piles(tablePanel.flow(), pileWidth, !model.dealing && !model.result)
        stockRect.set(geometry.stock.android()); discardRect.set(geometry.discard.android())
        centerBlocked.set(geometry.blocked.android()); showsPileLabels = geometry.showsLabels
        clockRect.setEmpty(); if (controller.timerIsRunning) geometry.timer?.let { clockRect.set(it.android()) }
        val referenceExclusions = seatFrames.values.map { it.flow() }.toMutableList()
        if (hasSideOpponents) {
            val left = tablePanel.left + 4
            val right = tablePanel.right - 4
            val availableWidth = min(centerBlocked.left - left, right - centerBlocked.right) - 6
            val chipW = min(36f, availableWidth.coerceAtLeast(1f))
            val maximumChipH = if (compact) 64f else 96f
            val chipH = min(maximumChipH, (tablePanel.height() - 12).coerceAtLeast(chipW))
            val referenceChipH = min(maximumChipH, (tableCore.height() - 12).coerceAtLeast(chipW))
            val chipTop = tablePanel.centerY() - chipH / 2
            seatAt(if (model.seats.size == 4) 3 else 2)?.let {
                seatFrames[it.player.id] = RectF(left, chipTop, left + chipW, chipTop + chipH)
                referenceExclusions += FlowRect(left, tableCore.centerY() - referenceChipH / 2,
                    left + chipW, tableCore.centerY() + referenceChipH / 2)
            }
            seatAt(1)?.let {
                seatFrames[it.player.id] = RectF(right - chipW, chipTop, right, chipTop + chipH)
                referenceExclusions += FlowRect(right - chipW, tableCore.centerY() - referenceChipH / 2,
                    right, tableCore.centerY() + referenceChipH / 2)
            }
        }
        val dealerW = if (compact) 88f else 116f
        dealerRect.set(tablePanel.centerX() - dealerW / 2, tablePanel.centerY() - dealerW * .71f,
            tablePanel.centerX() + dealerW / 2, tablePanel.centerY() + dealerW * .71f)
        layoutMeldFlow(coreZone.flow(), referencePiles.blocked, referenceExclusions)
        layoutChoices()
        if (model.result) { buttons.clear(); resultView.layout(RectF(tablePanel).apply { inset(innerPad, innerPad) }) }
        val motionIDs = model.motions.map { it.id }.toSet()
        motionOrigins.keys.retainAll(motionIDs)
        for (motion in model.motions) if (motion.id !in motionOrigins) {
            motionOrigins[motion.id] = droppedOrigins.remove(motion.card.id) ?: oldFrames[motion.card.id]?.takeIf { motion.source.kind == CardActor.PLAYER && motion.source.index == model.local || motion.source.kind == CardActor.TABLE }?.let { RectF(it) } ?: RectF(locationRect(motion.source, motion.card))
        }
    }

    private fun RectF.flow() = FlowRect(left, top, right, bottom)
    private fun FlowRect.android() = RectF(left, top, right, bottom)

    private fun layoutMeldFlow(referenceBounds: FlowRect, referenceCenter: FlowRect,
                               referenceExclusions: List<FlowRect>) {
        cells.clear(); allCells.clear()
        cardPans.keys.retainAll(model.table.map { it.id }.toSet())
        val counts = model.table.map { it.cards.size }
        meldFlow = TableLayoutGeometry.singleScreenLayout(counts, referenceBounds, referenceCenter,
            referenceExclusions, tableZone.flow(), centerBlocked.flow(), seatFrames.values.map { it.flow() })
        for (placement in meldFlow.placements) {
            val meld = model.table[placement.index]
            val rect = placement.rect.android(); val width = placement.cardWidth
            val pad = TableLayoutGeometry.cardPadding(width)
            val cardY = rect.top + pad + TableLayoutGeometry.headerHeight(width)
            val pan = (cardPans[meld.id] ?: 0f).coerceIn(0f, placement.maximumPan)
            cardPans[meld.id] = pan
            val rects = meld.cards.mapIndexed { i, _ ->
                val x = rect.left + pad + i * width * .62f - pan
                RectF(x, cardY, x + width, cardY + width * 1.42f)
            }
            val cell = TableCell(meld, rect, rects, placement.contentWidth)
            allCells[meld.id] = cell
            cells += cell
            meld.cards.forEachIndexed { i, card -> cardFrames[card.id] = visibleCardFrame(cell, i) }
        }
    }

    private fun visibleCardFrame(cell: TableCell, index: Int): RectF {
        val card = cell.cardRects[index]
        val width = min(card.width(), cell.rect.width())
        val x = card.left.coerceIn(cell.rect.left, max(cell.rect.left, cell.rect.right - width))
        return RectF(x, card.top, x + width, card.bottom)
    }

    private fun panMeld(cell: TableCell, by: Float): Boolean {
        val old = cardPans[cell.meld.id] ?: 0f
        val next = (old + by).coerceIn(0f, max(0f, cell.contentWidth - cell.rect.width()))
        if (abs(next - old) < .01f) return false
        cardPans[cell.meld.id] = next
        val shifted = cell.copy(cardRects = cell.cardRects.map { RectF(it).apply { offset(old - next, 0f) } })
        allCells[cell.meld.id] = shifted
        val index = cells.indexOfFirst { it.meld.id == cell.meld.id }
        if (index >= 0) cells[index] = shifted
        shifted.meld.cards.forEachIndexed { i, card -> cardFrames[card.id] = visibleCardFrame(shifted, i) }
        // Keep the viewport and cached rule decisions fixed while the fan slides inside it.
        sceneCache.invalidate(); invalidate()
        return true
    }

    private fun canBrowseTableAt(x: Float, y: Float) = tableZone.contains(x, y) &&
        !centerBlocked.contains(x, y) && seatFrames.values.none { it.contains(x, y) }

    private fun layoutChoices() {
        if (!model.choice) { choiceScroll = 0f; return }
        val w = viewW; val h = viewH
        val sets = model.options.isNotEmpty() && model.options.all { it.kind == MeldKind.SET }
        choicePanel.set(0f, 0f, w, h)
        choiceTitle = if (sets) "Which card is your Joker?" else "Choose your meld"
        choiceSubtitle = wrap(if (sets) "Tap the card your Joker stands for. Whoever later lays that exact card takes the Joker; any other suit completes the set, and all four cards go into the discard pile." else "Tap the way you want to lay these cards.", w - 100, 12f, 5)
        val headerH = 24 + 33 + 7 + choiceSubtitle.size * 15 + 24f
        choiceBody.set(24f, headerH + 24, w - 24, h - 24)
        val columns = if (sets) max(1, ((choiceBody.width() + 14) / 130).toInt()) else 1
        val cellW = (choiceBody.width() - (columns - 1) * 14) / columns
        val naturalH = if (sets) 46f * 1.42f + 16 else 0f
        val cellH = if (sets) 96 * 1.42f + 8 + 17 + 8 + 14 + 24 else 54 * 1.42f + 10 + 15 + 28
        val rows = ceil(model.options.size.toFloat() / columns).toInt()
        choiceMaxScroll = max(0f, naturalH + rows * (cellH + 14) - 14 - choiceBody.height())
        choiceScroll = choiceScroll.coerceIn(0f, choiceMaxScroll)
        model.options.forEachIndexed { i, _ ->
            val left = choiceBody.left + (i % columns) * (cellW + 14)
            val top = choiceBody.top + naturalH + (i / columns) * (cellH + 14) - choiceScroll
            choiceButtons += Button(RectF(left, top, left + cellW, top + cellH), "Choice $i") { controller.chooseMeld(i) }
        }
        choiceButtons += Button(RectF(w - 54, 24f, w - 24, 54f), "Close") { controller.cancelMeldChoice() }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (released || !::model.isInitialized) return
        if (cachedTheme != AndroidTheme.tableTheme) { rebuildFelt(); layoutDirty = true }
        if (layoutDirty) layoutTable()
        val now = System.nanoTime()
        // Queued cards are hidden too: a card must not appear at its destination before lift-off.
        val pending = model.motions.filter { now < it.startNano + it.durationMillis * 1_000_000 }
        val hidden = pending.mapTo(HashSet()) { it.card.id }
        if (hidden != cachedHidden) { cachedHidden = hidden; sceneCache.invalidate() }
        val arranging = dragging || now - reorderStarts < 300_000_000
        if (arranging) {
            canvas.save(); canvas.scale(density, density); drawScene(canvas, hidden, now); canvas.restore()
            sceneCache.invalidate()
        } else sceneCache.draw(canvas, width, height) { recorded ->
            recorded.save(); recorded.scale(density, density); drawScene(recorded, hidden, now); recorded.restore()
        }
        canvas.save(); canvas.scale(density, density)
        canvas.clipRect(0f,0f,viewW,viewH)
        drawZoomedMeld(canvas, hidden)
        if (arranging && settlingIDs.isNotEmpty()) drawSettling(canvas, now)
        if (model.dealing) drawDealer(canvas, now)
        pending.forEach { if (now >= it.startNano) drawFlight(canvas, it, now) }
        var glittering = false
        model.motions.filter { it.kind == MotionKind.JOKER_SWAP && it.card.isJoker }.forEach { motion ->
            val seconds = (now - motion.startNano) / 1e9f
            if (seconds in 0f..1.54f) {
                glittering = true
                val source = motionOrigins[motion.id] ?: locationRect(motion.source, motion.card)
                if (seconds <= .9f) drawSparkle(canvas, source.centerX(), source.centerY(), seconds / .85f)
                if (seconds >= .64f) drawSparkle(canvas, source.centerX(), source.centerY(), (seconds - .64f) / .85f)
            }
        }
        if (dragging) drawDrag(canvas)
        if (model.choice) drawChoice(canvas) else drawFloatingMenu(canvas)
        canvas.restore()
        if (model.dealing || pending.isNotEmpty() || arranging || glittering) postInvalidateOnAnimation()
    }
    private fun drawScene(c: Canvas, hidden: Set<Int>, now: Long) {
        backgroundBitmap?.let { bitmap -> working.set(0f, 0f, viewW, height / density); c.drawBitmap(bitmap, null, working, backgroundPaint) }
        if(bottomSafeInset > 0f && !model.result) {
            fill.color=AndroidTheme.palette.panel;c.drawRect(0f,viewH,viewW,height/density,fill)
        }
        c.save();c.clipRect(0f,0f,viewW,viewH)
        round(c, tablePanel, 24f, Color.argb(23, 0, 0, 0), AndroidTheme.alpha(gold, .17f))
        drawSeats(c)
        if (model.result) resultView.draw(c) else { drawPiles(c, hidden); drawMelds(c, hidden); if (!controller.isEliminated) drawHand(c, hidden, now) }
        c.restore()
    }

    private fun text(c: Canvas, value: String, x: Float, baseline: Float, size: Float, color: Int = cream, align: Paint.Align = Paint.Align.LEFT, bold: Boolean = false) {
        textPaint.color = color; textPaint.textSize = size; textPaint.textAlign = align
        textPaint.typeface = if (bold) boldFace else normal
        c.drawText(value, x, baseline, textPaint)
    }
    @Suppress("DEPRECATION")
    private fun announceGameError(message: String) { announceForAccessibility(message) }
    private fun serifText(c: Canvas, value: String, x: Float, baseline: Float, size: Float, color: Int = cream, align: Paint.Align = Paint.Align.LEFT) {
        textPaint.color = color; textPaint.textSize = size; textPaint.textAlign = align; textPaint.typeface = serif
        c.drawText(value, x, baseline, textPaint)
    }
    private fun tracked(c: Canvas, value: String, x: Float, baseline: Float, size: Float, spacing: Float, color: Int, face: Typeface = normal, align: Paint.Align = Paint.Align.LEFT) {
        textPaint.color = color; textPaint.textSize = size; textPaint.typeface = face; textPaint.textAlign = Paint.Align.LEFT
        var width = textPaint.measureText(value) + max(0, value.length - 1) * spacing
        var left = when (align) { Paint.Align.CENTER -> x - width / 2; Paint.Align.RIGHT -> x - width; else -> x }
        for (ch in value) { val v = ch.toString(); c.drawText(v, left, baseline, textPaint); left += textPaint.measureText(v) + spacing }
    }
    private fun round(c: Canvas, r: RectF, radius: Float, color: Int, border: Int? = null, width: Float = 1f) {
        fill.color = color; c.drawRoundRect(r, radius, radius, fill)
        if (border != null) { stroke.color = border; stroke.strokeWidth = width; c.drawRoundRect(r, radius, radius, stroke) }
    }
    private fun line(c: Canvas, x1: Float, y1: Float, x2: Float, y2: Float, color: Int, width: Float = 1f) {
        stroke.color = color; stroke.strokeWidth = width; c.drawLine(x1, y1, x2, y2, stroke)
    }
    private fun icon(c: Canvas, name: String, x: Float, y: Float, size: Float, color: Int = cream) = AndroidTheme.drawIcon(c, name, x, y, size, color)

    private fun drawFloatingMenu(c: Canvas) {
        working.set(menuRect); working.inset(if (compact) 7f else 6f, if (compact) 7f else 6f)
        round(c, working, working.width() / 2, AndroidTheme.alpha(AndroidTheme.palette.panel, .94f), AndroidTheme.alpha(gold, .4f))
        fill.color = gold
        for (dot in -1..1) c.drawCircle(menuRect.centerX() + dot * 6, menuRect.centerY(), 1.7f, fill)
    }

    private fun countFrame(id: Int): RectF {
        val r = seatFrames[id] ?: return dealerRect
        return RectF(r.centerX() - 9, r.centerY() - 12.78f, r.centerX() + 9, r.centerY() + 12.78f)
    }

    private fun drawSeats(c: Canvas) {
        for (seat in model.seats) {
            if (seat.player.id == model.local) continue
            val r = seatFrames[seat.player.id] ?: continue
            val active = model.actor == seat.player.id && model.phase != TurnPhase.FINISHED
            round(c, r, 16f, AndroidTheme.alpha(AndroidTheme.palette.panel, .74f), AndroidTheme.alpha(gold, if (active) .8f else .24f), if (active) 1.5f else 1f)
            val vertical = r.height() > r.width()
            val labelWidth = if (vertical) r.height() else r.width()
            val labelHeight = if (vertical) r.width() else r.height()
            val labelTop = r.centerY() - labelHeight / 2
            c.save()
            if (vertical) c.rotate(if (r.centerX() < tablePanel.centerX()) -90f else 90f, r.centerX(), r.centerY())
            c.clipRect(r.centerX() - labelWidth / 2, labelTop, r.centerX() + labelWidth / 2, labelTop + labelHeight)
            textPaint.textSize = 12f; textPaint.typeface = boldFace
            var name = seat.player.name
            if (textPaint.measureText(name) > labelWidth - 12) {
                while (name.isNotEmpty() && textPaint.measureText("$name…") > labelWidth - 12) name = name.dropLast(1)
                name += "…"
            }
            text(c, name, r.centerX(), labelTop + 14, 12f, cream, Paint.Align.CENTER, true)
            text(c, "${seat.count} cards", r.centerX(), labelTop + 28, 10f, if (active) gold else muted, Paint.Align.CENTER)
            c.restore()
        }
    }

    private fun dashed(c: Canvas, rect: RectF, radius: Float, color: Int, dash: FloatArray) {
        stroke.color = color; stroke.strokeWidth = 1f; stroke.pathEffect = DashPathEffect(dash, 0f)
        c.drawRoundRect(rect, radius, radius, stroke); stroke.pathEffect = null
    }
    private fun drawPiles(c: Canvas, hidden: Set<Int>) {
        if (model.dealing) return
        if (model.stock > 0) {
            c.save(); c.translate(-2f, 1f); c.rotate(-3f, stockRect.centerX(), stockRect.centerY())
            painter.draw(c, controller.state.stock.dropLast(1).lastOrNull() ?: Card.joker(105), stockRect, true); c.restore()
            painter.draw(c, controller.state.stock.lastOrNull() ?: Card.joker(104), stockRect, true)
        } else dashed(c, stockRect, 6f, Color.argb(51, 255, 255, 255), floatArrayOf(3f, 3f))
        val top = model.discard.lastOrNull { it.id !in hidden }
        if (top != null) painter.draw(c, top, discardRect) else dashed(c, discardRect, 6f, Color.argb(51, 255, 255, 255), floatArrayOf(3f, 3f))
        if (showsPileLabels) {
            tracked(c, "STOCK · ${model.stock}", stockRect.centerX(), stockRect.bottom + 11, 8f, .4f, muted, boldFace, Paint.Align.CENTER)
            tracked(c, "DISCARD", discardRect.centerX(), discardRect.bottom + 11, 8f, .4f, muted, boldFace, Paint.Align.CENTER)
        }
        if (!clockRect.isEmpty) drawClock(c)
        if (dragging && dragIDs.size == 1 && model.canAct && pileHit(discardRect,touchX,touchY)) {
            working.set(discardRect); working.inset(-3f, -3f); stroke.color = gold; stroke.strokeWidth = 2f; c.drawRoundRect(working, 9f, 9f, stroke)
        }
    }
    private fun drawClock(c: Canvas) {
        val tint = if (controller.turnTimeRemaining <= 5) Color.rgb(255, 140, 107) else gold
        round(c, clockRect, clockRect.height() / 2, AndroidTheme.alpha(tint, .09f))
        val radius = min(10f, clockRect.height() / 2 - 4)
        val cx = clockRect.left + radius + 6; val cy = clockRect.centerY()
        stroke.color = AndroidTheme.alpha(tint, .2f); stroke.strokeWidth = 2f; c.drawCircle(cx, cy, radius, stroke)
        stroke.color = tint; stroke.strokeCap = Paint.Cap.ROUND
        working.set(cx - radius, cy - radius, cx + radius, cy + radius)
        c.drawArc(working, -90f, 360f * controller.turnTimeRemaining / max(1, controller.turnDuration), false, stroke); stroke.strokeCap = Paint.Cap.BUTT
        icon(c, "timer", cx, cy, radius, tint)
        textPaint.typeface = Typeface.MONOSPACE; textPaint.color = tint; textPaint.textSize = if (clockRect.height() >= 28) 15f else 12f; textPaint.textAlign = Paint.Align.RIGHT
        c.drawText("${controller.turnTimeRemaining}s", clockRect.right - 7, cy + textPaint.textSize * .34f, textPaint)
    }
    private fun drawMelds(c: Canvas, hidden: Set<Int>) {
        for (cell in cells) {
            if (cell.meld.id == zoomedMeldID) continue
            drawMeldCell(c, cell, hidden)
        }
    }
    private fun drawMeldCell(c: Canvas, cell: TableCell, hidden: Set<Int>) {
        val cw = cell.cardRects.firstOrNull()?.width() ?: 40f
        val smallScale = min(1f, cw / 26f)
        round(c, cell.rect, 8f * smallScale, Color.argb(33, 0, 0, 0))
        c.save(); c.clipRect(cell.rect)
        val pad = TableLayoutGeometry.cardPadding(cw)
        val font = (cw * .16f).coerceIn(8f, 14f) * smallScale
        val size = (cw * .18f).coerceIn(8f, 14f) * smallScale
        val suits = if (cell.meld.kind == MeldKind.RUN) cell.meld.slots.take(1) else cell.meld.slots
        val chipGap = 2f * smallScale
        val chip = minOf(size + 6 * smallScale, TableLayoutGeometry.headerHeight(cw) - 2 * smallScale,
            (cell.rect.width() - pad * 2 - (suits.size - 1) * chipGap) / suits.size)
        val suitWidth = suits.size * chip + (suits.size - 1) * chipGap
        textPaint.textSize = font; textPaint.typeface = normal
        var owner = model.seats.getOrNull(cell.meld.ownerIndex)?.player?.name ?: "Table"
        val ownerWidth = max(0f, cell.rect.width() - pad * 2 - suitWidth - 4 * smallScale)
        while (owner.isNotEmpty() && textPaint.measureText(owner) > ownerWidth) owner = owner.dropLast(1)
        if (owner.isNotEmpty()) text(c, owner, cell.rect.left + pad, cell.rect.top + pad + font, font, muted)
        var sx = cell.rect.right - pad - suitWidth
        for (slot in suits) {
            working.set(sx, cell.rect.top + pad, sx + chip, cell.rect.top + pad + chip)
            round(c, working, 2f * smallScale, Color.WHITE, if (slot.card.isJoker) gold else null, smallScale)
            textPaint.typeface = boldFace
            textPaint.textAlign = Paint.Align.CENTER
            textPaint.textSize = size
            val symbol = slot.face.suit.symbol
            val metrics = textPaint.fontMetrics
            val innerSize = (chip - 4 * smallScale).coerceAtLeast(smallScale)
            textPaint.textSize *= min(1f, innerSize / max(textPaint.measureText(symbol), metrics.descent - metrics.ascent))
            val fitted = textPaint.fontMetrics
            textPaint.color = if (slot.face.suit.isRed) Color.rgb(204, 26, 36) else Color.rgb(20, 20, 26)
            c.drawText(symbol, working.centerX(), working.centerY() - (fitted.ascent + fitted.descent) / 2, textPaint)
            sx += chip + chipGap
        }
        cell.meld.cards.forEachIndexed { i, card -> if (card.id !in hidden && RectF.intersects(cell.cardRects[i], cell.rect)) painter.draw(c, card, cell.cardRects[i]) }
        if (cell.contentWidth > cell.rect.width() + 1) {
            val length = max(12f * smallScale, cell.rect.width() * cell.rect.width() / cell.contentWidth)
            val pan = cardPans[cell.meld.id] ?: 0f
            val x = cell.rect.left + pan / (cell.contentWidth - cell.rect.width()) * (cell.rect.width() - length)
            line(c, x + 2 * smallScale, cell.rect.bottom - 2 * smallScale,
                x + length - 2 * smallScale, cell.rect.bottom - 2 * smallScale,
                AndroidTheme.alpha(gold, .65f), 2f * smallScale)
        }
        c.restore()
    }
    private fun clearZoom(immediate: Boolean = false) {
        val old = zoomAnimator; zoomAnimator = null; old?.cancel()
        if (zoomCell == null) return
        if (immediate) {
            zoomedMeldID = null; zoomCell = null; zoomProgress = 0f; zoomHit.setEmpty()
            sceneCache.invalidate(); invalidate()
        } else animateZoom(0f)
    }
    private fun showZoom(cell: TableCell, pinned: Boolean) {
        if (zoomedMeldID == cell.meld.id) return
        clearZoom(true)
        zoomedMeldID = cell.meld.id
        val width = min(cell.contentWidth, viewW - 16)
        val rect = RectF(cell.rect.centerX() - width / 2, cell.rect.top, cell.rect.centerX() + width / 2, cell.rect.bottom)
        val cw = cell.cardRects.first().width(); val pad = TableLayoutGeometry.cardPadding(cw)
        val step = min(cw * .62f, (width - pad * 2 - cw) / max(1, cell.meld.cards.size - 1))
        val rects = cell.meld.cards.mapIndexed { i, _ -> RectF(rect.left + pad + i * step, cell.cardRects.first().top,
            rect.left + pad + i * step + cw, cell.cardRects.first().bottom) }
        zoomCell = cell.copy(rect = rect, cardRects = rects, contentWidth = width)
        zoomPinned = pinned; zoomProgress = 0f; zoomHit.set(cell.rect)
        sceneCache.invalidate(); animateZoom(1f)
    }
    private fun animateZoom(target: Float) {
        val old = zoomAnimator; zoomAnimator = null; old?.cancel()
        val animator = ValueAnimator.ofFloat(zoomProgress, target).apply {
            duration = 300; interpolator = PathInterpolator(.2f, .8f, .2f, 1f)
            addUpdateListener { zoomProgress = it.animatedValue as Float; invalidate() }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (zoomAnimator !== animation) return
                    zoomAnimator = null
                    if (target == 0f) {
                        zoomCell = null; zoomedMeldID = null; zoomHit.setEmpty(); sceneCache.invalidate()
                    }
                    invalidate()
                }
            })
        }
        zoomAnimator = animator; animator.start()
    }
    private fun drawZoomedMeld(c: Canvas, hidden: Set<Int>) {
        val cell = zoomCell ?: return
        val cardWidth = cell.cardRects.firstOrNull()?.width() ?: 60f
        val preferredScale = if (cardWidth < 26f) 72f / cardWidth else min(2.2f, max(1.2f, 120f / cardWidth))
        val maxScale = minOf(preferredScale,
            (viewW - 16) / cell.rect.width(), (contentBounds.height() - 16) / cell.rect.height()).coerceAtLeast(1f)
        val finalWidth = cell.rect.width() * maxScale; val finalHeight = cell.rect.height() * maxScale
        val endX = cell.rect.centerX().coerceIn(8 + finalWidth / 2, max(8 + finalWidth / 2, viewW - 8 - finalWidth / 2))
        val endY = cell.rect.centerY().coerceIn(contentBounds.top + 8 + finalHeight / 2,
            max(contentBounds.top + 8 + finalHeight / 2, contentBounds.bottom - 8 - finalHeight / 2))
        val scale = 1 + (maxScale - 1) * zoomProgress
        val cx = cell.rect.centerX() + (endX - cell.rect.centerX()) * zoomProgress
        val cy = cell.rect.centerY() + (endY - cell.rect.centerY()) * zoomProgress
        zoomHit.set(cx - cell.rect.width() * scale / 2, cy - cell.rect.height() * scale / 2,
            cx + cell.rect.width() * scale / 2, cy + cell.rect.height() * scale / 2)
        c.save(); c.clipRect(contentBounds)
        c.translate(cx, cy); c.scale(scale, scale); c.translate(-cell.rect.centerX(), -cell.rect.centerY())
        fill.setShadowLayer(12f, 0f, 6f, Color.argb(95, 0, 0, 0)); fill.color = Color.BLACK
        c.drawRoundRect(cell.rect, 12f, 12f, fill); fill.clearShadowLayer()
        drawMeldCell(c, cell, hidden); c.restore()
    }
    override fun onHoverEvent(event: MotionEvent): Boolean {
        if (released || !::model.isInitialized || model.selected.isNotEmpty() || dragging || model.choice || model.result) return super.onHoverEvent(event)
        val x = event.x / density; val y = event.y / density
        if (event.actionMasked == MotionEvent.ACTION_HOVER_EXIT) { if (!zoomPinned) clearZoom(); return true }
        if (event.actionMasked == MotionEvent.ACTION_HOVER_ENTER || event.actionMasked == MotionEvent.ACTION_HOVER_MOVE) {
            if (zoomCell != null && zoomHit.contains(x, y)) return true
            val cell = cells.firstOrNull { it.rect.contains(x, y) && tableZone.contains(x, y) }
            if (cell != null) showZoom(cell, false) else if (!zoomPinned) clearZoom()
            return true
        }
        return super.onHoverEvent(event)
    }
    private fun handDetails(): String = if (model.selected.isNotEmpty()) "${model.selected.size} selected · ${model.hand.filter { it.id in model.selected }.sumOf { it.penalty }} of ${model.points} pts in hand" else if (AndroidTheme.showHandPoints) "${model.hand.size} cards · ${model.points} pts · Total ${model.score} · R${model.round}/${controller.configuration.effectiveRoundCount}" else "${model.hand.size} cards · Total ${model.score} · R${model.round}/${controller.configuration.effectiveRoundCount}"

    private fun handPhaseLabel(): String? = when {
        model.dealing -> "Dealing"
        model.phase == TurnPhase.FINISHED -> null
        model.actor != model.local -> "Opponent’s turn"
        model.phase == TurnPhase.DRAW -> "Draw a card"
        model.canAct -> "Discard a card"
        else -> "Your turn"
    }

    private fun drawHand(c: Canvas, hidden: Set<Int>, now: Long) {
        working.set(handPanel.left, handPanel.top, handPanel.right, height / density)
        round(c, working, 0f, AndroidTheme.palette.panel)
        line(c, 0f, handPanel.top, viewW, handPanel.top, AndroidTheme.alpha(gold, .22f))
        val px = if (compact) 6f else 12f
        tracked(c, handTitle, px, titleY, 11f, handTitleTracking, cream, boldFace)
        handPhaseLabel()?.let { phase ->
            val phaseX = px + handPhaseOffset
            val phaseLimit = min(px + handDetailsWidth, viewW - px - 130)
            if (phaseLimit > phaseX) {
                c.save()
                c.clipRect(phaseX, titleY - 13, phaseLimit, titleY + 4)
                text(c, "· $phase", phaseX, titleY, 10f, if (model.actor == model.local && !model.dealing) gold else muted)
                c.restore()
            }
        }
        val details = handSubtitleError ?: handDetails()
        val detailsColor = when {
            handSubtitleError != null -> Color.rgb(255, 186, 166)
            model.selected.size > 1 -> gold
            else -> muted
        }
        text(c, details, px, titleY + 15, 10f, detailsColor)
        if (controller.konkanRequired) { text(c, controller.roleLabel(controller.human), viewW - px, titleY + 2, 10f, gold, Paint.Align.RIGHT) }
        else if (model.isOpen) { icon(c, "check", viewW - px - 39, titleY + 6, 12f, gold); text(c, "Open", viewW - px, titleY + 10, 11f, gold, Paint.Align.RIGHT) }
        else {
            tracked(c, "PREPARED  ${model.prepared} / 51", viewW - px, titleY + 2, 9f, 0f, gold, Typeface.MONOSPACE, Paint.Align.RIGHT)
            working.set(viewW - px - if (compact) 80 else 100, titleY + 10, viewW - px, titleY + 13)
            round(c, working, 1.5f, Color.argb(40, 255, 255, 255)); working.right = working.left + working.width() * min(model.prepared, 51) / 51f; round(c, working, 1.5f, gold)
        }
        buttons.forEach { drawButton(c, it) }
        if (!errorRect.isEmpty) {
            round(c, errorRect, 8f, Color.argb(51, 0, 0, 0))
            statusLines.forEachIndexed { i, value -> text(c, value, errorRect.left + 10, infoStartY + i * 16, 12f, Color.rgb(255, 186, 166)) }
        }
        val p = ((now - reorderStarts) / 300_000_000f).coerceIn(0f, 1f); val eased = settleCurve.getInterpolation(p)
        c.save(); c.clipRect(0f, handTop - max(16f, handWidth * .11f + 3), viewW, height / density)
        for (card in model.hand) {
            if (card.id in hidden || dragging && card.id in dragIDs || p < 1 && card.id in settlingIDs) continue
            val r = handRects[card.id] ?: continue; val old = reorderFrom[card.id]
            if (dragging) previewFrame(card.id, working, now)
            else if (p < 1 && old != null) lerp(working, old, r, eased) else working.set(r)
            painter.draw(c, card, working)
            if (card.id in model.selected) { stroke.color = Color.rgb(232, 186, 97); stroke.strokeWidth = max(1.2f, handWidth * .008f); c.drawRoundRect(working, handWidth * .065f, handWidth * .065f, stroke) }
        }
        if (!dragging) for ((i, range) in model.ranges.withIndex()) {
            if (range.any { model.hand.getOrNull(it)?.id in hidden }) continue
            val first = model.hand.getOrNull(range.first)?.let { handRects[it.id] } ?: continue
            val right = if (range.last < model.hand.lastIndex) handRects[model.hand[range.last + 1].id]!!.left - 1.5f else handRects[model.hand[range.last].id]!!.right + 2
            working.set(first.left - 2, handTop - 3, right, handTop + handHeight + 3)
            stroke.color = AndroidTheme.alpha(mint, .15f); stroke.strokeWidth = 9f; c.drawRoundRect(working, handWidth * .1f, handWidth * .1f, stroke)
            stroke.color = AndroidTheme.alpha(mint, .85f); stroke.strokeWidth = 2f; c.drawRoundRect(working, handWidth * .1f, handWidth * .1f, stroke)
            val badge = badges.getOrNull(i) ?: continue
            round(c, badge.rect, 9f, mint)
            text(c, if (badge.canMeld) "⊕ Meld · ${badge.points}" else "${badge.points} pts", badge.rect.centerX(), badge.rect.top + 12, 10f, Color.rgb(15, 43, 33), Paint.Align.CENTER, true)
        }
        c.restore()
        if (dragging && handZone.contains(touchX, touchY)) {
            val x = if (dragInsertion >= model.hand.size) handRects.values.lastOrNull()?.right ?: viewW / 2 else handRects[model.hand[dragInsertion].id]?.left ?: px
            line(c, x - 2, handTop - 4, x - 2, handTop + 70, gold, 3f)
        }
    }
    private fun buttonIcon(label: String): String? = when {
        label == "Meld" -> "meld"
        label.startsWith("Meld all") -> "cards"
        label == "Undo" || label == "Put back" -> "undo"
        label == "Group & front" -> "group"
        label == "Switch" -> "switch"
        label == "I am Konkan" -> "spade"
        else -> null
    }
    private fun buttonWidth(label: String, minimum: Float): Float {
        textPaint.textSize = if (label == "Hand") 16f else 13f
        textPaint.typeface = if (label == "Hand") serif else if (label == "Discard") boldFace else normal
        val displayed = if (label == "Undo") "" else label
        val iconWidth = if (buttonIcon(label) != null) 14f + if (displayed.isEmpty()) 0f else 6f else 0f
        return max(minimum, textPaint.measureText(displayed) + iconWidth + 20)
    }
    private val handControlWidths by lazy(LazyThreadSafetyMode.NONE) {
        HandControl.entries.associateWith { buttonWidth(it.title, it.minimumWidth) }
    }
    private val handTitle = "YOUR HAND"
    private val handTitleTracking = 2f
    private val handPhaseOffset by lazy(LazyThreadSafetyMode.NONE) {
        textPaint.typeface = boldFace
        textPaint.textSize = 11f
        textPaint.measureText(handTitle) + (handTitle.length - 1) * handTitleTracking + 6
    }
    private val handDetailsWidth by lazy(LazyThreadSafetyMode.NONE) {
        val phaseOffset = handPhaseOffset
        textPaint.typeface = normal
        textPaint.textSize = 10f
        maxOf(112f,
            phaseOffset + textPaint.measureText("· Opponent’s turn") + 1,
            textPaint.measureText("15 selected · 150 of 150 pts in hand"),
            textPaint.measureText("15 cards · 150 pts · Total 9999 · R8/8"))
    }
    private fun drawButton(c: Canvas, button: Button) {
        val r = button.rect
        val opacity = if (button.enabled) 1f else .35f
        if (button.label == "Hand") {
            round(c, r, 10f, Color.rgb(143, 219, 176))
            serifText(c, "Hand", r.centerX(), r.centerY() + 6, 16f, Color.rgb(15, 43, 33), Paint.Align.CENTER)
            return
        }
        round(c, r, 9f, AndroidTheme.alpha(if (button.primary) gold else Color.WHITE, if (button.primary) opacity else .07f * opacity), if (button.primary) null else AndroidTheme.alpha(gold, .24f * opacity))
        val color = AndroidTheme.alpha(if (button.primary) Color.rgb(26, 46, 36) else cream, opacity)
        val label = if (button.label == "Undo") "" else button.label
        val symbol = buttonIcon(button.label)
        val size = 13f
        textPaint.textSize = size; textPaint.typeface = if (button.label == "Discard") boldFace else normal
        val tw = textPaint.measureText(label)
        val iconWidth = if (symbol == null) 0f else 14f
        val gap = if (symbol != null && label.isNotEmpty()) 6f else 0f
        val start = r.centerX() - (tw + iconWidth + gap) / 2
        c.save(); c.clipRect(r.left + 8, r.top, r.right - 8, r.bottom)
        if (symbol != null) icon(c, symbol, start + iconWidth / 2, r.centerY(), iconWidth, color)
        if (label.isNotEmpty()) text(c, label, start + iconWidth + gap, r.centerY() + 4.5f, size, color, bold = button.label == "Discard")
        c.restore()
    }

    private fun locationRect(location: CardLocation, card: Card): RectF = when (location.kind) {
        CardActor.STOCK -> stockRect
        CardActor.DISCARD, CardActor.FINISHED -> discardRect
        CardActor.DEALER -> dealerRect
        CardActor.CARD -> cardFrames[location.cardID] ?: handRects[card.id] ?: dealerRect
        CardActor.TABLE -> allCells[location.meldID]?.let { cell -> cell.meld.cards.indexOfFirst { it.id == card.id }.takeIf { it >= 0 }?.let { visibleCardFrame(cell, it) } ?: cell.rect } ?: oldFrames[card.id] ?: dealerRect
        CardActor.PLAYER -> if (location.index == model.local) handRects[card.id] ?: RectF(viewW / 2 - handWidth / 2, handTop, viewW / 2 + handWidth / 2, handTop + handHeight) else if (seatFrames.containsKey(location.index)) countFrame(location.index) else dealerRect
    }

    private fun lerp(out: RectF, a: RectF, b: RectF, t: Float) {
        out.set(a.left + (b.left - a.left) * t, a.top + (b.top - a.top) * t, a.right + (b.right - a.right) * t, a.bottom + (b.bottom - a.bottom) * t)
    }

    private fun captureMeldFlightOrigins() {
        val firstMotion = model.motions.firstOrNull()
        if (firstMotion == null) { meldFlightOrigins.clear(); return }
        meldFlightOrigins.keys.removeAll { it < firstMotion.id }
        for (motion in model.motions.asReversed()) {
            if (motion.id <= lastMotionID) break
            if (motion.kind != MotionKind.COMPLETED_MELD) continue
            val inspected = zoomCell?.takeIf { it.meld.id == motion.source.meldID && zoomProgress > 0f && !zoomHit.isEmpty }
            // Only the current page has drawn a fan the player can see leave the table.
            val cell = inspected ?: cells.firstOrNull { it.meld.id == motion.source.meldID } ?: continue
            val index = cell.meld.cards.indexOfFirst { it.id == motion.card.id }
            if (index < 0) continue
            val card = RectF(cell.cardRects[index])
            val viewport = RectF(cell.rect)
            if (inspected != null) {
                val scale = zoomHit.width() / cell.rect.width()
                card.offset(-cell.rect.left, -cell.rect.top)
                card.set(zoomHit.left + card.left * scale, zoomHit.top + card.top * scale,
                    zoomHit.left + card.right * scale, zoomHit.top + card.bottom * scale)
                viewport.set(zoomHit)
                if (!viewport.intersect(contentBounds)) continue
            }
            meldFlightOrigins[motion.id] = MeldFlightOrigin(card, viewport)
        }
    }

    private fun drawCompletedMeldCard(c: Canvas, motion: CardMotion, t: Float) {
        val origin = meldFlightOrigins[motion.id] ?: return
        val lift = sin(t * Math.PI).toFloat() * 24
        // The old viewport travels and closes with the fan, so a panned card starts
        // under the same edge as before and joins the same pile as its neighbors.
        lerp(working, origin.viewport, discardRect, t)
        working.offset(0f, -lift)
        c.save(); c.clipRect(working)
        lerp(working, origin.card, discardRect, t)
        working.offset(0f, -lift)
        painter.draw(c, motion.card, working)
        c.restore()
    }

    private fun drawFlight(c: Canvas, motion: CardMotion, now: Long) {
        // SwiftUI finishes its ease-in-out travel at460ms and retains the final card until530ms.
        val elapsed = ((now - motion.startNano) / 1e6f).coerceAtLeast(0f)
        val t = motionCurve.getInterpolation((elapsed / 460f).coerceIn(0f, 1f))
        if (motion.kind == MotionKind.COMPLETED_MELD) {
            drawCompletedMeldCard(c, motion, t)
            return
        }
        val from = motionOrigins[motion.id] ?: locationRect(motion.source, motion.card)
        val to = locationRect(motion.destination, motion.card)
        val dealer = motion.source.kind == CardActor.DEALER
        val pickup = if (dealer) min(1f, t / .16f) else 0f
        val travel = if (dealer) max(0f, (t - .16f) / .84f) else t
        val lift = sin(travel * Math.PI).toFloat()
        val swap = motion.kind == MotionKind.JOKER_SWAP
        val cardWidth = from.width().coerceIn(20f, 240f) + (to.width().coerceIn(20f, 240f) - from.width().coerceIn(20f, 240f)) * travel
        val cx = from.centerX() + (to.centerX() - from.centerX()) * travel
        val cy = from.centerY() + (to.centerY() - from.centerY()) * travel - (if (dealer) 18 * pickup * (1 - travel) else 0f) - lift * if (swap) 72 else 36
        working.set(cx - cardWidth / 2, cy - cardWidth * .71f, cx + cardWidth / 2, cy + cardWidth * .71f)
        c.save()
        val spin = if (swap && motion.card.isJoker) 360 * t else lift * if (motion.destination.kind == CardActor.DISCARD) 12 else -5
        c.rotate(spin + if (dealer) -22 * (1 - travel) else 0f, cx, cy)
        val flips = motion.startsFaceDown != motion.endsFaceDown
        val flipX = if (flips) max(.015f, abs(cos(travel * Math.PI).toFloat())) else 1f
        val tiltY = if (dealer) cos(55f * (1 - travel) * Math.PI.toFloat() / 180) else 1f
        val scale = if (swap) 1 + .2f * lift else 1f
        c.scale(flipX * scale, tiltY * scale, cx, cy)
        painter.draw(c, motion.card, working, if (travel < .5f) motion.startsFaceDown else motion.endsFaceDown)
        c.restore()
    }
    private fun drawSparkle(c: Canvas, x: Float, y: Float, raw: Float) {
        val t = raw.coerceIn(0f, 1f)
        val fade = if (t < .15f) t / .15f else max(0f, 1 - (t - .15f) / .85f)
        stroke.color = AndroidTheme.alpha(gold, .9f * fade); stroke.strokeWidth = 1 + 3 * (1 - t)
        c.drawCircle(x, y, 9 + 48 * t, stroke)
        for (i in 0 until 10) {
            val angle = i / 10f * 2 * Math.PI + .3
            val distance = 12 + 60 * t * (if (i % 2 == 0) 1f else .75f)
            val cx = x + cos(angle).toFloat() * distance; val cy = y + sin(angle).toFloat() * distance
            val size = if (i % 2 == 0) 7f else 3.5f
            c.save(); c.rotate(120 * t, cx, cy)
            particlePath.reset(); particlePath.moveTo(cx, cy - size)
            particlePath.lineTo(cx + size * .22f, cy - size * .22f); particlePath.lineTo(cx + size, cy)
            particlePath.lineTo(cx + size * .22f, cy + size * .22f); particlePath.lineTo(cx, cy + size)
            particlePath.lineTo(cx - size * .22f, cy + size * .22f); particlePath.lineTo(cx - size, cy)
            particlePath.lineTo(cx - size * .22f, cy - size * .22f); particlePath.close()
            fill.color = AndroidTheme.alpha(if (i % 3 == 0) Color.WHITE else gold, fade); c.drawPath(particlePath, fill); c.restore()
        }
    }

    private fun ease(value: Float): Float {
        val t = value.coerceIn(0f, 1f)
        return t * t * (3 - 2 * t)
    }

    private fun drawDealer(c: Canvas, now: Long) {
        val stage = model.dealStage
        val elapsed = (now - controller.dealStageStartNano) / 1e9f
        val shuffle = if (stage == GameController.DealStage.SHUFFLING) (elapsed / 2.4f).coerceIn(0f, 1f) else 1f
        val collection = if (stage == GameController.DealStage.COLLECTING) ease(elapsed / .48f) else 0f
        val cx = dealerRect.centerX() + (stockRect.centerX() - dealerRect.centerX()) * collection
        val cy = dealerRect.centerY() + (stockRect.centerY() - dealerRect.centerY()) * collection
        val width = dealerRect.width() + (stockRect.width() - dealerRect.width()) * collection
        val count = ceil(model.stock / 5.3f).toInt().coerceIn(2, 20)
        val tilt = (1 - collection) * 55 * Math.PI.toFloat() / 180
        val turn = (1 - collection) * -22 * Math.PI.toFloat() / 180
        val ct = cos(tilt); val st = sin(tilt); val cr = cos(turn); val sr = sin(turn)
        val spread = if (stage == GameController.DealStage.SHUFFLING) sin(shuffle * Math.PI).toFloat() * .6f else 0f
        fill.color = Color.argb(58, 0, 0, 0)
        working.set(cx - width * (.65f + spread), cy - width * .18f,
            cx + width * (.65f + spread), cy + width * .77f)
        c.drawOval(working, fill)
        val topRed = controller.dealerTopCard?.deckColor != DeckColor.BLUE
        for (index in 0 until count) {
            val depth = (count - 1 - index).toFloat()
            val left = index % 2 == 0
            val side = if (left) -1f else 1f
            val position = index.toFloat() / max(1, count - 1)
            var px = 0f; var py = 0f; var curl = 0f; var bridge = 0f; var poseTurn = 0f
            val pz = -depth * width * .0035f
            if (shuffle < .28f) {
                val split = ease((shuffle - .07f) / .21f)
                px = side * width * .58f * split; py = -width * .02f * split
                curl = .62f * split; poseTurn = side * .10f * split
            } else if (shuffle < .61f) {
                val held = 1 - ease((shuffle - (.28f + position * .24f)) / .085f)
                px = side * width * .58f * held; py = -width * .02f * held
                curl = .62f * held; poseTurn = side * .10f * held
            } else if (shuffle < .97f) {
                bridge = ease((shuffle - .61f) / .13f) * (1 - ease((shuffle - (.79f + position * .06f)) / .10f))
            }
            if (stage != GameController.DealStage.SHUFFLING) {
                if (depth < 3) {
                    val fan = depth * (1 - collection)
                    px -= width * .075f * fan; poseTurn -= .045f * fan
                }
                val under = min(1f, depth)
                px -= 3 * under * collection; py += under * collection; poseTurn -= .087f * under * collection
            }
            val cp = cos(poseTurn); val sp = sin(poseTurn)
            for (row in 0..1) for (strip in 0..12) {
                val u = strip / 12f
                var x = (u - .5f) * width
                var y = (row - .5f) * width * 1.42f
                var z = pz
                if (curl > .001f) {
                    val distance = if (left) u else 1 - u
                    val arc = distance * curl
                    x = (if (left) -1 else 1) * width * .5f + (if (left) 1 else -1) * width * sin(arc) / curl
                    z += width * (1 - cos(arc)) / curl
                }
                z += sin(u * Math.PI).toFloat() * width * .24f * bridge
                x *= 1 - .08f * bridge
                val cardX = x * cp - y * sp
                y = x * sp + y * cp + py; x = cardX + px
                val ty = y * ct - z * st
                val perspective = width * 7 / max(width * 4, width * 7 - y * st - z * ct)
                val offset = (row * 13 + strip) * 2
                deckVertices[offset] = cx + (x * cr - ty * sr) * perspective
                deckVertices[offset + 1] = cy + (x * sr + ty * cr) * perspective
            }
            val red = if (index == count - 1) topRed else (index % 2 == 0) != topRed
            val texture = painter.backTexture(if (red) DeckColor.RED else DeckColor.BLUE)
            if (texture != null) c.drawBitmapMesh(texture, 12, 1, deckVertices, 0, null, 0, deckPaint)
            else {
                working.set(cx - width / 2, cy - width * .71f, cx + width / 2, cy + width * .71f)
                painter.draw(c, Card.joker(if (red) 104 else 105), working, true)
            }
        }
    }

    private fun previewFrame(id: Int, out: RectF, now: Long = System.nanoTime()) {
        val end = previewTo[id] ?: handRects[id] ?: return
        val start = previewFrom[id] ?: end
        val t = settleCurve.getInterpolation(((now - previewStarts) / 300_000_000f).coerceIn(0f, 1f))
        lerp(out, start, end, t)
    }
    private fun updateDragPreview() {
        val boundary = if (handZone.contains(touchX, touchY) || touchY >= handPanel.top) dragInsertion else -1
        if (boundary == previewBoundary) return
        val now = System.nanoTime()
        previewFrom = model.hand.associate { card -> val r = RectF(); previewFrame(card.id, r, now); card.id to r }
        val cards = model.hand
        val moving = dragIDs.toSet()
        val order = if (boundary < 0) cards else {
            val packet = cards.filter { it.id in moving }
            val insertion = cards.take(boundary).count { it.id !in moving }
            cards.filterNot { it.id in moving }.toMutableList().apply { addAll(insertion, packet) }
        }
        val slots = cards.mapNotNull { handRects[it.id] }
        previewTo = order.mapIndexed { i, card ->
            val y = handTop - if (card.id in model.selected) (handWidth * .11f).roundToInt().toFloat() else 0f
            card.id to RectF(slots[i].left, y, slots[i].left + handWidth, y + handHeight)
        }.toMap()
        previewStarts = now; previewBoundary = boundary
    }
    private fun releasePositions(): Map<Int, RectF> {
        val now = System.nanoTime()
        return model.hand.associate { card ->
            val r = RectF()
            if (card.id in dragIDs) { r.set(dragFrames[card.id] ?: handRects[card.id] ?: RectF()); r.offset(touchX - downX, touchY - downY) }
            else previewFrame(card.id, r, now)
            card.id to r
        }
    }
    private fun settleBack(from: Map<Int, RectF>, ids: List<Int>) {
        reorderFrom = from; settlingIDs = ids.toSet(); reorderStarts = System.nanoTime()
        releaseFrames = null; sceneCache.invalidate(); invalidate()
    }
    private fun drawSettling(c: Canvas, now: Long) {
        val t = ((now - reorderStarts) / 300_000_000f).coerceIn(0f, 1f)
        if (t >= 1) return
        val eased = settleCurve.getInterpolation(t)
        val coverage = ease(((t - .15f) / .65f).coerceIn(0f, 1f))
        for ((index, card) in model.hand.withIndex()) {
            if (card.id !in settlingIDs) continue
            val from = reorderFrom[card.id] ?: continue; val to = handRects[card.id] ?: continue
            lerp(working, from, to, eased)
            c.saveLayer(working.left - 12, working.top - 12, working.right + 12, working.bottom + 12, null)
            painter.draw(c, card, working)
            occlusionPaint.color = Color.argb((coverage * 255).toInt(), 0, 0, 0)
            for (i in index + 1 until model.hand.size) handRects[model.hand[i].id]?.let { occluder -> c.drawRoundRect(occluder, handWidth * .065f, handWidth * .065f, occlusionPaint) }
            c.restore()
        }
    }
    private fun drawDrag(c: Canvas) {
        for (id in dragIDs) {
            val card = model.hand.firstOrNull { it.id == id } ?: continue
            val frame = dragFrames[id] ?: handRects[id] ?: continue
            working.set(frame); working.offset(touchX - downX, touchY - downY)
            painter.draw(c, card, working)
            if (id in model.selected) { stroke.color = Color.rgb(232, 186, 97); stroke.strokeWidth = max(1.2f, handWidth * .008f); c.drawRoundRect(working, handWidth * .065f, handWidth * .065f, stroke) }
        }
    }

    private fun displayFace(face: CardFace, red: Boolean = false): Card = Card((if (red) 0 else 52) + face.suit.ordinal * 13 + face.rank.rawValue - 1, face.rank, face.suit)
    private fun drawChoice(c: Canvas) {
        backgroundBitmap?.let { working.set(0f, 0f, viewW, height / density); c.drawBitmap(it, null, working, backgroundPaint) }
        serifText(c, choiceTitle, 24f, 52f, 27f)
        choiceSubtitle.forEachIndexed { i, value -> text(c, value, 24f, 76 + i * 15f, 12f, muted) }
        line(c, 0f, choiceBody.top - 24, viewW, choiceBody.top - 24, AndroidTheme.alpha(gold, .2f))
        icon(c, "close", viewW - 36, 39f, 24f, muted)
        c.save(); c.clipRect(choiceBody)
        val sets = model.options.isNotEmpty() && model.options.all { it.kind == MeldKind.SET }
        if (sets) {
            val y = choiceBody.top - choiceScroll
            tracked(c, "Your set", choiceBody.left, y + 36, 11f, 1f, muted, boldFace)
            var x = choiceBody.left + 81
            model.options.firstOrNull()?.slots?.filter { !it.card.isJoker }?.forEach { slot ->
                working.set(x, y, x + 46, y + 65.32f); painter.draw(c, slot.card, working); x += 36
            }
            working.set(x, y, x + 46, y + 65.32f)
            dashed(c, working, 3f, AndroidTheme.alpha(gold, .7f), floatArrayOf(4f, 3f))
            serifText(c, "?", working.centerX(), working.centerY() + 7, 19f, gold, Paint.Align.CENTER)
        }
        model.options.forEachIndexed { index, meld ->
            val r = choiceButtons.getOrNull(index)?.rect ?: return@forEachIndexed
            if (!RectF.intersects(r, choiceBody)) return@forEachIndexed
            round(c, r, if (sets) 14f else 12f, Color.argb(15, 255, 255, 255), if (sets) AndroidTheme.alpha(gold, .3f) else null)
            val slots = if (sets) meld.slots.filter { it.card.isJoker } else meld.slots
            val cw = if (sets) 96f else 54f
            val step = if (sets) 72f else 42f
            var x = if (sets) r.centerX() - (cw + (slots.size - 1) * step) / 2 else r.left + 14
            slots.forEach { slot ->
                working.set(x, r.top + 12, x + cw, r.top + 12 + cw * 1.42f)
                painter.draw(c, displayFace(slot.face, slot.card.deckColor == DeckColor.RED), working)
                if (!sets && slot.card.isJoker) text(c, "★", working.right - 4, working.top + 12, 10f, gold, Paint.Align.RIGHT)
                x += step
            }
            if (sets) {
                serifText(c, slots.joinToString(" + ") { it.face.label }, r.centerX(), r.top + 12 + cw * 1.42f + 25, 14f, cream, Paint.Align.CENTER)
                text(c, "${meld.points} points", r.centerX(), r.bottom - 12, 11f, gold, Paint.Align.CENTER)
            } else text(c, "${meld.points} points", r.left + 14, r.bottom - 14, 12f, gold)
        }
        c.restore()
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (released) return false
        val x = event.x / density; val y = event.y / density
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = x; downY = y; touchX = x; touchY = y; dragging = false; scrollTouch = false; panningMeld = false; panTouchX = x
                panMeldID = cells.firstOrNull { it.rect.contains(x, y) && it.contentWidth > it.rect.width() + 1 }?.meld?.id
                val recentTap = android.os.SystemClock.uptimeMillis() - lastTapTime < 285 && abs(x - lastTapX) < min(8f, handStep * .30f) && abs(y - lastTapY) < 22 && model.canAct
                downCard = if (model.choice || model.result || menuRect.contains(x, y) || controller.isEliminated || (zoomCell != null && zoomHit.contains(x, y))) null else if (recentTap) model.hand.firstOrNull { it.id == lastTapID } else model.hand.asReversed().firstOrNull { handRects[it.id]?.contains(x, y) == true }
                downCard?.let { card -> handRects[card.id]?.let { dragOffsetX = x - it.left; dragOffsetY = y - it.top } }
                parent?.requestDisallowInterceptTouchEvent(true)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                touchX = x; touchY = y
                if (!model.choice && menuRect.contains(downX, downY)) return true
                if (model.result) {
                    if (tablePanel.contains(downX, downY) && hypot(x - downX, y - downY) > 4) {
                        resultView.scroll(downY - y); resultView.scrollHorizontal(downX - x)
                        downX = x; downY = y; scrollTouch = true
                    }
                    return true
                }
                if (model.choice) {
                    if (choiceBody.contains(downX, downY) && abs(y - downY) > 4 && choiceMaxScroll > 0) {
                        choiceScroll = (choiceScroll + downY - y).coerceIn(0f, choiceMaxScroll)
                        downY = y; scrollTouch = true; layoutDirty = true; invalidate()
                    }
                    return true
                }
                if (!dragging && downCard != null && model.canArrange && hypot(x - downX, y - downY) > 4) {
                    clearZoom(true)
                    dragging = true
                    val id = downCard!!.id
                    dragIDs = if (id in model.selected && model.selected.size > 1) model.hand.filter { it.id in model.selected }.map { it.id } else listOf(id)
                    dragFrames = handRects.mapValues { RectF(it.value) }; previewTo = dragFrames; previewFrom = dragFrames
                    previewBoundary = -2; previewStarts = System.nanoTime(); lastTapID = -1
                }
                if (dragging) {
                    val first = handRects.values.firstOrNull()
                    dragInsertion = if (first == null) 0 else floor((x - first.left + handStep * .5f) / max(1f, handStep)).toInt().coerceIn(0, model.hand.size)
                    updateDragPreview(); invalidate()
                } else if (downCard == null && canBrowseTableAt(downX, downY)) {
                    val cell = panMeldID?.let { allCells[it] }
                    if (cell != null && (panningMeld || abs(x - downX) > 4 && abs(x - downX) >= abs(y - downY))) {
                        if (!panningMeld) clearZoom(true)
                        panningMeld = true; scrollTouch = true
                        panMeld(cell, panTouchX - x); panTouchX = x
                    }
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                parent?.requestDisallowInterceptTouchEvent(false)
                if (dragging) {
                    touchX = x; touchY = y
                    val ids = dragIDs
                    val starts = releasePositions()
                    val over = cells.firstOrNull { it.rect.contains(x, y) && tableZone.contains(x, y) }
                    val discard = RectF(discardRect).apply { inset(-max(0f,(44-width())/2), -max(0f,(44-height())/2)) }
                    dragging = false
                    val lastID = model.motions.lastOrNull()?.id
                    var arranged = false
                    when {
                        model.canAct && discard.contains(x, y) && ids.size == 1 -> {
                            starts[ids.single()]?.let { droppedOrigins[ids.single()] = it }
                            model.hand.firstOrNull { it.id == ids.single() }?.let { controller.discardCard(it) }
                        }
                        over != null && model.canMeld -> {
                            ids.forEach { id -> starts[id]?.let { droppedOrigins[id] = it } }
                            controller.addCards(ids, over.meld)
                        }
                        handZone.contains(x, y) || y > handPanel.top -> {
                            releaseFrames = starts; settlingIDs = ids.toSet()
                            arranged = controller.moveCards(ids, dragInsertion)
                        }
                    }
                    if (!arranged && model.motions.lastOrNull()?.id == lastID) { droppedOrigins.clear(); settleBack(starts, ids) }
                    dragIDs = emptyList(); previewTo = emptyMap(); previewFrom = emptyMap(); downCard = null
                    layoutDirty = true; sceneCache.invalidate(); invalidate(); return true
                }
                if (scrollTouch) { downCard = null; return true }
                performClick()
                val card = downCard; downCard = null
                if (model.choice) { choiceButtons.firstOrNull { it.rect.contains(x, y) && (choiceBody.contains(x, y) || it === choiceButtons.lastOrNull()) }?.let { if (it.enabled) it.action() }; return true }
                if (menuRect.contains(downX, downY) && menuRect.contains(x, y)) { clearZoom(true); playSound(); onMenu?.invoke(); return true }
                if (model.dealing && tablePanel.contains(x, y)) { controller.skipDeal(); return true }
                if (model.result) { resultView.tap(x, y); return true }
                if (zoomCell != null && model.selected.isEmpty() && zoomHit.contains(x, y)) { playSound(); clearZoom(); return true }
                val tapTime = android.os.SystemClock.uptimeMillis()
                if (card != null && lastTapID == card.id && tapTime - lastTapTime < 285 && abs(x - lastTapX) < min(8f, handStep * .30f) && abs(y - lastTapY) < 22 && model.canAct) {
                    lastTapID = -1; controller.discardCard(card); return true
                }
                buttons.firstOrNull { it.rect.contains(x, y) }?.let { if (it.enabled) { it.action() }; return true }
                if (card != null) {
                    // Commit every single tap immediately, including fast taps on different
                    // cards. The remembered location keeps a double tap attached to its
                    // original card when the content-driven hand panel changes height.
                    clearZoom(true); playSound()
                    controller.select(card)
                    lastTapID = card.id; lastTapTime = tapTime; lastTapX = x; lastTapY = y
                    return true
                }
                badges.firstOrNull { it.rect.contains(x, y) }?.let { if (it.canMeld) controller.meldReady(it.index) else controller.selectReady(it.index); return true }
                if (pileHit(stockRect,x,y)) { controller.draw(DrawSource.STOCK); return true }
                if (pileHit(discardRect,x,y)) { controller.draw(DrawSource.DISCARD); return true }
                cells.firstOrNull { it.rect.contains(x, y) && tableZone.contains(x, y) }?.let {
                    if (model.selected.isNotEmpty()) { clearZoom(true); controller.addTo(it.meld) }
                    else { playSound(); showZoom(it, true) }
                    return true
                }
                if (zoomCell != null) clearZoom()
                return true
            }
            MotionEvent.ACTION_CANCEL -> { dragging = false; dragIDs = emptyList(); downCard = null; invalidate(); return true }
        }
        return true
    }
    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (cells.any { it.contentWidth > it.rect.width() + 1 }) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_LEFT)
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_RIGHT)
        }
    }
    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (action == android.R.id.accessibilityActionScrollLeft || action == android.R.id.accessibilityActionScrollRight) {
            val direction = if (action == android.R.id.accessibilityActionScrollRight) 1 else -1
            val cell = cells.firstOrNull {
                val pan = cardPans[it.meld.id] ?: 0f
                if (direction > 0) pan < it.contentWidth - it.rect.width() - .01f else pan > .01f
            }
            if (cell != null) return panMeld(cell, direction * cell.rect.width() * .7f)
        }
        return super.performAccessibilityAction(action, arguments)
    }
    override fun performClick(): Boolean { super.performClick(); return true }
    private fun pileHit(rect:RectF,x:Float,y:Float):Boolean {
        val dx=max(0f,(44-rect.width())/2);val dy=max(0f,(44-rect.height())/2)
        return x>=rect.left-dx && x<=rect.right+dx && y>=rect.top-dy && y<=rect.bottom+dy
    }
    private fun playSound(cue: String = "tap") {
        if (soundEnabled && !released) AndroidSound.play(cue)
    }
    fun release() {
        if (released) return
        released = true; ui.removeCallbacksAndMessages(null)
        clearZoom(true); AndroidSound.release(); sceneCache.dispose(); backgroundBitmap = null; painter.dispose(); controller.onChanged = {}; controller.onSound = {}
    }
}
