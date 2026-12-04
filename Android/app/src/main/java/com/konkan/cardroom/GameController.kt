package com.konkan.cardroom

import android.os.Handler
import android.os.Looper
import com.konkan.cardroom.core.*
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.Future
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

data class MatchStanding(val id: Int, val name: String, val score: Int = 0, val eliminated: Boolean = false)
data class HandGroup(val id: UUID = UUID.randomUUID(), val cardIDs: List<Int>)
enum class CardActor { STOCK, DEALER, DISCARD, PLAYER, TABLE, FINISHED, CARD }
data class CardLocation(val kind: CardActor, val index: Int = -1, val meldID: UUID? = null, val cardID: Int? = null)
enum class MotionKind { PLAIN, JOKER_SWAP, COMPLETED_MELD }
data class CardMotion(
    val id: Long, val card: Card, val source: CardLocation, val destination: CardLocation,
    val startsFaceDown: Boolean, val endsFaceDown: Boolean, val startNano: Long,
    val durationMillis: Long = 530, val kind: MotionKind = MotionKind.PLAIN
) {
    val faceDown: Boolean get() = startsFaceDown && endsFaceDown
    val hidden: Boolean get() = faceDown
    val from: CardLocation get() = source
    val to: CardLocation get() = destination
}

/** Main-thread presentation model. The rules engine alone authorizes a complete turn.
 * Searches run on one worker; epoch/turn checks prevent cancelled or stale results applying.
 * No frame-loop computation, AndroidX, Compose, networking or coroutine dependency. */
class GameController(var onChanged: () -> Unit = {}) {
    var onSound: (String) -> Unit = {}
    private fun sound(cue: String) { if(!disposed && !paused) onSound(cue) }
    private fun cue(actions: List<TurnAction>): String = when {
        actions.any { it is TurnAction.Swap } -> "jokerSwap"
        actions.any { it is TurnAction.Add } -> "ta7shi"
        else -> "meld"
    }
    enum class DealStage { SHUFFLING, DEALING, COLLECTING }
    private data class Lingering(val meld: Meld, val index: Int)
    private data class TimerKey(val turn: Int, val player: Int, val phase: TurnPhase)
    private data class ReadyKey(val cards: List<Card>, val groups: List<UUID?>)
    private data class FinishKey(val state: GameState, val actions: List<TurnAction>, val order: List<Int>, val groups: List<HandGroup>)

    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { task -> Thread(task, "Konkan opponent").apply { isDaemon = true } }
    private var future: Future<*>? = null
    private var epoch = 0L
    private var aiToken = 0L
    private var lingerToken = 0L
    private var disposed = false
    private var paused = false
    private val deferred = mutableListOf<() -> Unit>()
    private var game = Game(playerNames = listOf("You", "Narin"))
    val state: GameState get() = game.state
    private var userActions: List<TurnAction> = emptyList()
    private var botActions: List<TurnAction> = emptyList()
    val actions: List<TurnAction> get() = userActions
    val draft: GameState get() = runCatching { game.preview(userActions + botActions) }.getOrDefault(state)
    private val picked = linkedSetOf<Int>()
    val selected: Set<Int> get() = picked.toSet()
    private var manualOrder: List<Int> = emptyList()
    private var groups: List<HandGroup> = emptyList()
    val handGroups: List<HandGroup> get() = groups.toList()
    private var groupsBeforeDraft: List<HandGroup>? = null
    private var readyKey: ReadyKey? = null
    private var readyCache = AdjacentMeldAnalysis(emptyList())
    private var finishKey: FinishKey? = null
    private var finishCache: TurnPlan? = null
    var notice = "You have 15 cards. Discard one card to begin."
        private set
    var error: String? = null
        private set
    var isThinking = false
        private set
    var isFinishing = false
        private set
    var botStep: String? = null
        private set
    var configuration: MatchConfiguration = MatchConfiguration.STANDARD
        private set
    var roundRules = MatchRound(configuration, 1, listOf(0, 0))
        private set
    var roundOutcome: MatchRoundOutcome? = null
        private set
    var playerCount = 2
        private set
    var roundNumber = 1
        private set
    var difficulty = Difficulty.HARD
        private set
    var paceFactor = 1.0
    var standings: List<MatchStanding> = listOf(MatchStanding(0, "You"), MatchStanding(1, "Narin"))
        private set
    var seatIDs: List<Int> = listOf(0, 1)
        private set
    private var lastStarterSeatID = 0
    private var lastWinnerSeatID: Int? = null
    private var scoredRound: Int? = null
    var matchWinnerName: String? = null
        private set
    val localPlayerIndex: Int? get() = seatIDs.indexOf(0).takeIf { it >= 0 }
    val humanScore: Int get() = if (configuration.teams == MatchTeams.OPPOSITE_PAIRS) sideScores[0] else standings.firstOrNull { it.id == 0 }?.score ?: 0
    val scores: List<Int> get() = seatIDs.map { id -> if(configuration.teams == MatchTeams.OPPOSITE_PAIRS)sideScores[configuration.sideID(id)] else standings.firstOrNull { it.id == id }?.score ?: 0 }
    val isEliminated: Boolean get() = false
    val human: Player get() = localPlayerIndex?.takeUnless { isEliminated }?.let { draft.players[it] } ?: Player(-1, "You", emptyList())
    val isHumanTurn: Boolean get() = !paused && !disposed && localPlayerIndex == state.currentPlayerIndex && !isEliminated && state.phase != TurnPhase.FINISHED && !isThinking && !isFinishing && !isDealing
    val canAct: Boolean get() = isHumanTurn && state.phase == TurnPhase.ACTION
    val canMeld: Boolean get() = canAct && !state.mustDiscardToStart
    val konkanRequired: Boolean get() = human.contract.requiresKonkan
    val canStageMeld: Boolean get() = canMeld && !konkanRequired
    val canMeldSelection: Boolean get() = selectedMeldChoices().isNotEmpty()
    val canDiscardSelection: Boolean get() = canAct && picked.size == 1 &&
        runCatching { game.preview(TurnPlan(userActions, picked.first())) }.isSuccess
    val canDeclareKonkan: Boolean get() = isHumanTurn && userActions.isEmpty() &&
        roundRules.canDeclareKonkan(0) && !state.currentPlayer.contract.requiresKonkan &&
        !state.currentPlayer.hasLaidCards && (state.phase == TurnPhase.DRAW || state.mustDiscardToStart)
    val roundLabel: String get() = "Round $roundNumber/${configuration.effectiveRoundCount}"
    val roundSummary: String get() = when (roundRules.kind) {
        MatchRoundKind.REGULAR -> "Points round"
        MatchRoundKind.EXTRA_KONKAN -> "Extra Konkan · declare before drawing · 3 discard pickups"
        MatchRoundKind.FINAL_KONKAN -> "Final Konkan · deal in twos · unlimited discard pickups"
        MatchRoundKind.SINGLE_KONKAN -> "One-round Konkan · everyone must finish Konkan"
    }
    fun sideName(side: Int): String = standings.filter { configuration.sideID(it.id) == side }.joinToString(" & ") { it.name }
    val sideScores: List<Int> get() = configuration.sidePenalties(standings.sortedBy { it.id }.map { it.score })
    val matchStandings: List<MatchStanding> get() = if (configuration.teams == MatchTeams.OPPOSITE_PAIRS)
        sideScores.mapIndexed { side, score -> MatchStanding(side, sideName(side), score) } else standings
    fun roleLabel(player: Player): String = when {
        player.contract.requiresKonkan -> player.contract.maxDiscardPickups?.let { "Konkan · ${player.roundProgress.discardPickups}/$it pickups" } ?: "Konkan"
        roundRules.roles.getOrNull(player.id) == MatchRole.GUARANTEED -> "Guaranteed · normal play"
        roundRules.roles.getOrNull(player.id) == MatchRole.POINTS_OPTIONAL -> "Points · gap ${roundRules.gaps[player.id]}"
        else -> if (player.isOpen) "Open" else "Not open"
    }
    fun declareKonkan() {
        if (!canDeclareKonkan) return
        attempt {
            game.declareKonkan(state.currentPlayer.id, if (roundRules.kind == MatchRoundKind.EXTRA_KONKAN) 3 else null)
            sound("tap")
            notice = "Konkan declared. Collect your complete 10 + 4 layout; one early Ta7shi changes it to 10 + 3."
        }
    }
    val canArrange: Boolean get() = !paused && !disposed && localPlayerIndex != null && !isEliminated && state.phase != TurnPhase.FINISHED && !isDealing && !isFinishing
    var options: List<Meld> = emptyList()
        private set
    var showingMeldChoice = false
        private set
    private var pendingChoices: List<List<Meld>> = emptyList()
    private var pendingMelds: List<Meld> = emptyList()
    var dealStage: DealStage? = null
        private set(value) { field = value; dealStageStartNano = System.nanoTime() }
    var dealStageStartNano: Long = System.nanoTime()
        private set
    val isDealing: Boolean get() = dealStage != null
    private var undealt: Set<Int> = emptySet()
    var dealerTopCard: Card? = null
        private set
    val stockCount: Int get() = state.stock.size + undealt.size
    private var lingering: List<Lingering> = emptyList()
    private var holdsResult = false
    val showsResult: Boolean get() = state.result != null && !holdsResult
    private var motionSerial = 0L
    private val motions = mutableListOf<CardMotion>()
    val cardMotions: List<CardMotion> get() = motions.toList()
    private var lastMotionDelay = 0
    private var timerEnabled = false
    private var resolvingTimeout = false
    private var clockKey: TimerKey? = null
    private var deadlineNano = 0L
    private var pausedRemaining = 0L
    var turnDuration = 30
        private set
    var turnTimeRemaining = 30
        private set
    var timerIsRunning = false
        private set
    /** Remaining fraction, from one at the beginning to zero on expiry. */
    val turnProgress: Float get() = if (timerIsRunning) ((deadlineNano - System.nanoTime()).toDouble() / (turnDuration * 1e9)).toFloat().coerceIn(0f, 1f) else (turnTimeRemaining.toFloat() / turnDuration).coerceIn(0f, 1f)
    private val timerTick = object : Runnable {
        override fun run() {
            if (!timerIsRunning || paused || disposed) return
            val now = System.nanoTime()
            val remaining = ceil((deadlineNano - now) / 1e9).toInt().coerceAtLeast(0)
            if (remaining != turnTimeRemaining) { turnTimeRemaining = remaining; changed() }
            if (now >= deadlineNano) onTimeout() else handler.postDelayed(this, 100)
        }
    }

    val hand: List<Card> get() {
        val held = human.hand.filterNot { it.id in undealt }
        val sorted = held.sortedWith(compareBy<Card> { suitOrder(it) }.thenBy { it.rank?.rawValue ?: 15 }.thenBy { it.id })
        if (manualOrder.isEmpty()) return sorted
        val positions = manualOrder.withIndex().associate { it.value to it.index }
        val fallback = sorted.withIndex().associate { it.value.id to it.index + manualOrder.size }
        return sorted.sortedBy { positions[it.id] ?: fallback.getValue(it.id) }
    }
    val selectedCards: List<Card> get() = hand.filter { it.id in picked }
    val handPoints: Int get() = hand.sumOf { it.penalty }
    val selectedPoints: Int get() = selectedCards.sumOf { it.penalty }
    fun heldCount(player: Player): Int = player.hand.count { it.id !in undealt }
    val visibleTable: List<Meld> get() = tableWithLingering(draft)
    private fun tableWithLingering(current: GameState): List<Meld> {
        val table = current.table.toMutableList()
        activeLingering(current).forEach { table.add(it.index.coerceIn(0, table.size), it.meld) }
        return table
    }
    val visibleFinishedMelds: List<Meld> get() = draft.finishedMelds
    val visibleDiscard: List<Card> get() {
        val current = draft
        val waiting = activeLingering(current).flatMap { it.meld.cards }.map { it.id }.toSet()
        return current.discard.filterNot { it.id in waiting }
    }
    fun isLingering(id: UUID): Boolean = lingering.any { it.meld.id == id }
    private fun activeLingering(current: GameState): List<Lingering> {
        val pile = current.discard.map { it.id }.toSet()
        return lingering.filter { item -> item.meld.cards.all { it.id in pile } }
    }
    private fun analysis(): AdjacentMeldAnalysis {
        val cards = if (canArrange) hand else emptyList()
        val groupIDs = cards.map { card -> groups.firstOrNull { card.id in it.cardIDs }?.id }
        val key = ReadyKey(cards, groupIDs)
        if (key != readyKey) {
            val locked = groups.mapNotNull { group ->
                val positions = cards.indices.filter { groupIDs[it] == group.id }
                if (positions.size >= 3 && positions.last() - positions.first() + 1 == positions.size && MeldValidator.options(positions.map { cards[it] }).isNotEmpty()) positions.first()..positions.last() else null
            }
            readyCache = MeldFinder.analyzeAdjacent(cards, locked)
            readyKey = key
        }
        return readyCache
    }
    val readyMelds: List<Meld> get() = analysis().melds
    val readyRanges: List<IntRange> get() = analysis().blocks.map { it.range }
    fun readyMeldIndex(card: Card): Int? = readyMelds.indexOfFirst { meld -> meld.cards.any { it.id == card.id } }.takeIf { it >= 0 }
    val openingPoints: Int get() {
        val current = draft
        val newIDs = mutableSetOf<UUID>()
        var total = 0
        userActions.forEach { action -> when (action) {
            is TurnAction.Meld -> { newIDs += action.meld.id; total += action.meld.points }
            is TurnAction.Add -> if (action.to in newIDs) total += action.cardIDs.sumOf { id -> current.table.firstOrNull { it.id == action.to }?.slots?.firstOrNull { it.card.id == id }?.face?.rank?.points ?: state.currentPlayer.hand.firstOrNull { it.id == id }?.rank?.points ?: 0 }
            is TurnAction.Swap -> Unit
        } }
        return total
    }
    val preparedPoints: Int get() = openingPoints + analysis().points
    val canMeldReady: Boolean get() = canStageBatch(readyMelds)
    fun canMeldReady(index: Int): Boolean = readyMelds.getOrNull(index)?.let { meld ->
        readings(meld).any { canStageBatch(listOf(it)) }
    } ?: false
    val canMeldAll: Boolean get() = canMeldReady && readyRanges.sumOf { it.count() } < hand.size
    val handPlan: TurnPlan? get() {
        if (!canMeld || userActions.any { it !is TurnAction.Add } ||
            (!konkanRequired && (userActions.isNotEmpty() || human.hasLaidCards || hand.size != 15))) return null
        val key = FinishKey(state, userActions, hand.map { it.id }, groups)
        if (key != finishKey) {
            finishKey = key
            val melds = if (konkanRequired) konkanReadyLayout() else readyMelds
            val newActions = userActions + melds.map { TurnAction.Meld(it) }
            finishCache = runCatching {
                val pending = game.preview(newActions).currentPlayer.hand
                if (pending.size != 1) null else TurnPlan(newActions, pending.single().id, true).takeIf {
                    game.preview(it).result?.let { result -> if (konkanRequired) result.isKonkan else result.isPerfect } == true
                }
            }.getOrNull()
        }
        return finishCache
    }
    private fun konkanReadyLayout(): List<Meld> {
        val melds = readyMelds
        val used = human.roundProgress.usedPreOpeningTa7shi
        if (KonkanLayout.isValid(melds, used)) return melds
        val anchor = if (used == 0) 4 else 3
        for ((index, meld) in melds.withIndex()) {
            if (meld.kind != MeldKind.RUN || meld.cards.size < anchor + 3) continue
            for (cut in listOf(anchor, meld.cards.size - anchor).distinct()) {
                val first = MeldValidator.options(meld.cards.take(cut)).firstOrNull { it.kind == MeldKind.RUN } ?: continue
                val last = MeldValidator.options(meld.cards.drop(cut)).firstOrNull { it.kind == MeldKind.RUN } ?: continue
                val split = melds.take(index) + listOf(first, last) + melds.drop(index + 1)
                if (KonkanLayout.isValid(split, used)) return split
            }
        }
        return emptyList()
    }
    val canFinishHand: Boolean get() = canMeld && handPlan != null
    val phaseLabel: String get() = when {
        matchWinnerName != null -> "$matchWinnerName wins the match"
        state.phase == TurnPhase.FINISHED -> "Round complete"
        dealStage == DealStage.SHUFFLING -> "Shuffling the cards…"
        dealStage == DealStage.DEALING -> "Dealing the cards…"
        dealStage == DealStage.COLLECTING -> "Placing the remaining deck…"
        isEliminated -> "You are out · ${botStep ?: "Watching ${state.currentPlayer.name}"}"
        isThinking -> botStep ?: "Computer is thinking…"
        isFinishing -> "Laying the cards…"
        !isHumanTurn -> "${state.currentPlayer.name}’s turn"
        state.mustDiscardToStart -> "Your first move · Discard one card"
        state.phase == TurnPhase.DRAW -> "Your turn · Draw one card · ${roleLabel(state.currentPlayer)}"
        konkanRequired -> "Your turn · Collect Konkan, or use your one Ta7shi, then discard"
        else -> "Your turn · Meld, then discard"
    }

    fun select(card: Card) {
        if (!canArrange || card !in human.hand) return
        if (!picked.add(card.id)) picked.remove(card.id)
        changed()
    }
    fun selectReady(index: Int) {
        val meld = readyMelds.getOrNull(index) ?: return
        picked.clear(); hand.filter { card -> meld.cards.any { it.id == card.id } }.forEach { picked += it.id }; changed()
    }
    fun clearSelection() { picked.clear(); changed() }
    fun switchSelected() {
        if (!canArrange) return
        val current = hand
        val positions = current.indices.filter { current[it].id in picked }
        if (picked.size != 2 || positions.size != 2) return invalid("Select exactly two cards to switch.")
        val order = current.map { it.id }.toMutableList()
        val card = order[positions[0]]; order[positions[0]] = order[positions[1]]; order[positions[1]] = card
        manualOrder = order; picked.clear(); error = null; sound("arrange"); changed()
    }
    fun groupSelectedAtFront() {
        if (!canArrange || picked.size < 2) return
        val current = hand; val owned = current.map { it.id }.toSet(); val chosen = picked.filter { it in owned }
        if (chosen.size < 2) return
        manualOrder = chosen + current.filterNot { it.id in chosen }.map { it.id }
        val group = HandGroup(cardIDs = chosen)
        groups = groups.filter { item -> item.cardIDs.none { it in chosen } } + group
        groupsBeforeDraft = groupsBeforeDraft?.filter { item -> item.cardIDs.none { it in chosen } }?.plus(group)
        picked.clear(); error = null; sound("arrange"); changed()
    }
    fun moveCard(id: Int, to: Int): Boolean = moveCards(listOf(id), to)
    fun moveCards(ids: List<Int>, to: Int): Boolean {
        if (!canArrange) return false
        val current = hand; val owned = current.map { it.id }.toSet()
        if (to !in 0..current.size || ids.isEmpty() || ids.distinct().size != ids.size || !owned.containsAll(ids)) return false
        val packet = current.filter { it.id in ids }.map { it.id }
        val insertion = current.take(to).count { it.id !in ids }
        val order = current.filterNot { it.id in ids }.map { it.id }.toMutableList()
        order.addAll(insertion, packet); manualOrder = order; picked.clear(); error = null; sound("arrange"); changed(); return true
    }
    private fun trimGroups() {
        val owned = human.hand.map { it.id }.toSet()
        groups = groups.mapNotNull { it.copy(cardIDs = it.cardIDs.filter { id -> id in owned }).takeIf { group -> group.cardIDs.size >= 2 } }
        picked.retainAll(owned)
    }
    private fun restoreGroups() { groupsBeforeDraft?.let { groups = it }; groupsBeforeDraft = null; trimGroups() }
    private fun placeAtRightEnd(id: Int) { manualOrder = hand.map { it.id }.filterNot { it == id } + id }
    fun draw(source: DrawSource) {
        if (!isHumanTurn) return
        attempt {
            game.draw(source); picked.clear(); clearMeldChoices()
            val index = localPlayerIndex ?: return@attempt
            val card = state.players[index].hand.last(); placeAtRightEnd(card.id)
            emit(card, location(if (source == DrawSource.STOCK) CardActor.STOCK else CardActor.DISCARD), player(index), source == DrawSource.STOCK, false)
            sound(if(source == DrawSource.STOCK) "draw" else "takeDiscard")
            notice = if (konkanRequired) "Collect your Konkan layout, then discard another card." else if (source == DrawSource.DISCARD && !human.isOpen) "Open with 51 this turn, or Put back and draw from stock." else "Meld or keep the card, then discard another."
        }
    }
    fun undoDraw() {
        if (!isHumanTurn || state.drawnDiscardID == null) return
        val index = localPlayerIndex ?: return
        attempt {
            withMotion(index) { game.undoDraw(); userActions = emptyList(); picked.clear(); restoreGroups(); clearMeldChoices() }
            sound("putBack")
            notice = "The card is back. You draw from stock."
            isFinishing = true; synchronizeClock(); changed()
            later(landing() + 80) { isFinishing = false; synchronizeClock(); draw(DrawSource.STOCK) }
        }
    }
    fun meldSelected() {
        if (!canStageMeld) return
        val choices = selectedMeldChoices()
        if (choices.isEmpty()) { error = null; changed(); return }
        beginMeldBatch(listOf(choices))
    }
    fun stage(meld: Meld) {
        if (!canStageMeld) return
        if (showingMeldChoice) {
            val chosen = options.firstOrNull { it == meld } ?: return
            pendingMelds = pendingMelds + chosen
            pendingChoices = pendingChoices.drop(1)
            if (pendingChoices.isEmpty()) {
                val batch = pendingMelds
                clearMeldChoices()
                append(batch.map { TurnAction.Meld(it) })
            } else presentMeldChoice()
        } else {
            if (!canStageBatch(listOf(meld))) { error = null; changed(); return }
            append(listOf(TurnAction.Meld(meld)))
        }
        changed()
    }
    fun chooseMeld(index: Int) { options.getOrNull(index)?.let { stage(it) } }
    fun cancelMeldChoice() { clearMeldChoices(); changed() }
    fun meldAll() { if (canMeldAll) stageReady(readyMelds) }
    fun meldReady(index: Int) { if (canMeldReady(index)) readyMelds.getOrNull(index)?.let { stageReady(listOf(it)) } }
    private fun stageReady(melds: List<Meld>) {
        if (!canStageMeld || melds.isEmpty()) return
        beginMeldBatch(melds.map(::readings))
    }
    private fun selectedMeldChoices(): List<Meld> {
        if (!canStageMeld || selectedCards.size < 3) return emptyList()
        return MeldValidator.options(selectedCards).filter { canStageBatch(listOf(it)) }
    }
    private fun readings(meld: Meld): List<Meld> {
        if (meld.kind != MeldKind.SET || meld.cards.none { it.isJoker }) return listOf(meld)
        return MeldValidator.options(meld.cards).filter { it.kind == MeldKind.SET }
    }
    private fun canStageBatch(melds: List<Meld>): Boolean {
        if (!canStageMeld || melds.isEmpty()) return false
        return runCatching {
            openingSatisfied(game.preview(userActions + melds.map { TurnAction.Meld(it) }))
        }.getOrDefault(false)
    }
    private fun openingSatisfied(candidate: GameState): Boolean =
        state.currentPlayer.contract.requiresKonkan || candidate.currentPlayer.isOpen

    private fun beginMeldBatch(readings: List<List<Meld>>) {
        if (readings.isEmpty() || readings.any { it.isEmpty() }) return
        val strongest = readings.map { it.maxBy { meld -> meld.points } }
        if (!canStageBatch(strongest)) { error = null; changed(); return }
        clearMeldChoices()
        pendingMelds = readings.filter { it.size == 1 }.map { it.single() }
        pendingChoices = readings.filter { it.size > 1 }
        if (pendingChoices.isEmpty()) {
            val batch = pendingMelds
            clearMeldChoices()
            append(batch.map { TurnAction.Meld(it) })
        } else presentMeldChoice()
        changed()
    }
    private fun presentMeldChoice() {
        val remaining = pendingChoices.drop(1).map { it.maxBy { meld -> meld.points } }
        options = pendingChoices.first().filter { choice ->
            canStageBatch(pendingMelds + choice + remaining)
        }
        if (options.isEmpty()) clearMeldChoices() else showingMeldChoice = true
    }
    private fun clearMeldChoices() {
        showingMeldChoice = false
        options = emptyList()
        pendingChoices = emptyList()
        pendingMelds = emptyList()
    }
    fun canAdd(meld: Meld): Boolean = canMeld && !isLingering(meld.id) &&
        (human.isOpen || userActions.any { it is TurnAction.Meld && it.meld.id == meld.id } ||
            (konkanRequired && human.roundProgress.usedPreOpeningTa7shi < human.contract.ta7shiAllowance))
    private fun placements(ids: List<Int>, meld: Meld): List<TurnAction> {
        val live = visibleTable.firstOrNull { it.id == meld.id } ?: meld
        val remaining = ids.toMutableList(); val result = mutableListOf<TurnAction>()
        for (slot in live.slots.filter { it.card.isJoker && !konkanRequired }) {
            val index = remaining.indexOfFirst { id -> human.hand.firstOrNull { it.id == id }?.face == slot.face }
            if (index >= 0) result += TurnAction.Swap(remaining.removeAt(index), live.id, slot.card.id)
        }
        if (remaining.isNotEmpty()) result += TurnAction.Add(remaining, live.id)
        return result
    }
    fun accepts(meld: Meld): Boolean = canAdd(meld) && picked.isNotEmpty() && runCatching { game.preview(userActions + placements(picked.toList(), meld)) }.isSuccess
    fun addTo(meld: Meld) { if (canAdd(meld) && picked.isNotEmpty()) append(placements(picked.toList(), meld)) }
    fun addCards(ids: List<Int>, meld: Meld): Boolean = canAdd(meld) && append(placements(ids, meld))
    fun swap(meld: Meld, joker: Card) {
        if (!canMeld) return
        if (picked.size != 1) return invalid("Select the exact natural card represented by this Joker.")
        append(listOf(TurnAction.Swap(picked.first(), meld.id, joker.id)))
    }
    private fun append(newActions: List<TurnAction>): Boolean {
        if (!canMeld || newActions.isEmpty()) return false
        val candidate = try { game.preview(userActions + newActions) } catch (failure: Exception) {
            invalid(failure.message ?: "That move is not legal.")
            return false
        }
        if (!openingSatisfied(candidate)) { error = null; changed(); return false }
        return attempt {
            withMotion(localPlayerIndex!!) {
                if (groupsBeforeDraft == null) groupsBeforeDraft = groups
                userActions = userActions + newActions; picked.clear(); trimGroups()
                clearMeldChoices()
            }
            scheduleLinger(localPlayerIndex!!)
            sound(cue(newActions))
            notice = if (human.isOpen) "Laid on the table. Add more, or discard to finish." else "Laid on the table. Reach 51 this turn, then discard."
        }
    }
    fun clearDraft() {
        if (!isHumanTurn) return
        withMotion(localPlayerIndex!!) { userActions = emptyList(); picked.clear(); restoreGroups(); clearMeldChoices() }
        error = null; notice = "Your staged moves returned to your hand."; changed()
    }
    fun discardCard(card: Card) { if (canAct && card in human.hand) { picked.clear(); picked += card.id; discard() } }
    fun discard() {
        if (!canAct) return
        if (picked.size != 1) return invalid("Select exactly one card to discard.")
        submitHuman(TurnPlan(userActions, picked.first()))
    }
    private fun submitHuman(plan: TurnPlan) {
        if (!canAct) return
        val index = localPlayerIndex ?: return
        attempt {
            game.preview(plan)
            if (lingering.isNotEmpty()) {
                isFinishing = true; synchronizeClock()
                settleThen(index) { isFinishing = false; synchronizeClock(); submitHuman(plan) }
                return@attempt
            }
            val card = human.hand.first { it.id == plan.discardCardID }
            game.submit(plan); userActions = emptyList(); picked.clear(); groupsBeforeDraft = null; trimGroups(); clearMeldChoices()
            emit(card, player(index), location(CardActor.DISCARD), false, false)
            sound("discard")
            afterCommit()
        }
    }
    fun finishHand() {
        val plan = handPlan ?: return invalid(if (konkanRequired) "Konkan needs 10 cards in melds + a separate four-card meld (three after one Ta7shi), and a final discard." else "Hand requires all 14 cards in adjacent new melds and one final discard, before any earlier drop.")
        if (!canMeld) return
        isFinishing = true; synchronizeClock(); error = null
        playHumanSteps(steps(plan.actions.drop(userActions.size)), 0, plan)
    }
    private fun playHumanSteps(steps: List<List<TurnAction>>, position: Int, plan: TurnPlan) {
        if (position == steps.size) { isFinishing = false; synchronizeClock(); submitHuman(plan.copy(actions = userActions)); return }
        val step = steps[position]
        try {
            game.preview(userActions + step)
            withMotion(localPlayerIndex!!) { userActions = userActions + step; picked.clear(); trimGroups() }
            sound(cue(step))
            changed()
            later(landing() + 150) { settleThen(localPlayerIndex!!) { playHumanSteps(steps, position + 1, plan) } }
        } catch (failure: Exception) { isFinishing = false; invalid(failure.message ?: "The finish is no longer legal."); synchronizeClock() }
    }

    fun newGame(playerCount: Int? = null, difficulty: Difficulty? = null, turnDuration: Int? = null, keepScores: Boolean = false, animateDeal: Boolean = true, configuration: MatchConfiguration? = null) {
        val count = playerCount ?: this.playerCount
        val nextConfiguration = configuration ?: this.configuration
        try { nextConfiguration.validatePlayerCount(count) } catch (error: Exception) { return invalid(error.message ?: "Invalid match setup.") }
        val changedConfiguration = nextConfiguration != this.configuration
        if (count !in 2..4) return invalid("Choose two to four players.")
        if (turnDuration != null && turnDuration !in listOf(15, 30, 60)) return invalid("Choose a 15, 30 or 60 second timer.")
        if (disposed) return
        epoch++; aiToken++; future?.cancel(true); handler.removeCallbacksAndMessages(null); deferred.clear(); stopClock(); pausedRemaining = 0
        isThinking = false; isFinishing = false; resolvingTimeout = false; botActions = emptyList(); botStep = null
        dealStage = null; undealt = emptySet(); dealerTopCard = null; lingering = emptyList(); holdsResult = false
        if (keepScores && !changedConfiguration && count == this.playerCount && matchWinnerName == null && roundNumber < nextConfiguration.effectiveRoundCount) {
            roundNumber++
            lastStarterSeatID = lastWinnerSeatID ?: ((lastStarterSeatID + 1) % count)
        } else {
            this.playerCount = count; roundNumber = 1
            standings = listOf("You", "Narin", "Dara", "Roj").take(count).mapIndexed { index, name -> MatchStanding(index, name) }
            seatIDs = standings.map { it.id }; lastStarterSeatID = 0; lastWinnerSeatID = null; matchWinnerName = null
        }
        this.configuration = nextConfiguration
        roundRules = MatchRound(nextConfiguration, roundNumber, standings.sortedBy { it.id }.map { it.score })
        roundOutcome = null
        this.difficulty = difficulty ?: this.difficulty
        this.turnDuration = turnDuration ?: this.turnDuration; turnTimeRemaining = this.turnDuration; timerEnabled = true
        game = Game(seatIDs.map { id -> standings.first { it.id == id }.name }, startingPlayer = seatIDs.indexOf(lastStarterSeatID).coerceAtLeast(0), roundContracts = roundRules.initialContracts)
        scoredRound = null; userActions = emptyList(); picked.clear(); manualOrder = emptyList(); groups = emptyList(); groupsBeforeDraft = null
        clearMeldChoices(); motions.clear(); readyKey = null; finishKey = null; error = null
        notice = "$roundSummary. The starter has 15 cards and discards first."
        if (animateDeal) startDeal() else { sound("deal"); synchronizeClock(); runComputers() }
        changed()
    }
    private fun startDeal() {
        val players = state.players; val starter = state.currentPlayerIndex
        val seats = players.indices.map { (starter + it) % players.size }
        val dealt = IntArray(players.size); val chunks = mutableListOf<List<Pair<Card, Int>>>()
        while (seats.any { dealt[it] < 14 }) for (seat in seats) if (dealt[seat] < 14) {
            val count = min(roundRules.dealBatchSize, 14 - dealt[seat]); chunks += players[seat].hand.subList(dealt[seat], dealt[seat] + count).map { it to seat }; dealt[seat] += count
        }
        seats.forEach { seat -> if (players[seat].hand.size > dealt[seat]) chunks += players[seat].hand.drop(dealt[seat]).map { it to seat } }
        undealt = players.flatMap { it.hand }.map { it.id }.toSet(); dealerTopCard = chunks.firstOrNull()?.firstOrNull()?.first
        dealStage = DealStage.SHUFFLING; synchronizeClock()
        later(0) { if(dealStage == DealStage.SHUFFLING)sound("shuffleBend") }
        later(650) { if(dealStage == DealStage.SHUFFLING)sound("shuffleRiffle") }
        later(1500) { if(dealStage == DealStage.SHUFFLING)sound("shuffleBridge") }
        later(2250) { if(dealStage == DealStage.SHUFFLING)sound("deckSquare") }
        later(2400) { dealStage = DealStage.DEALING; dealChunk(chunks, 0) }
    }
    private fun dealChunk(chunks: List<List<Pair<Card, Int>>>, position: Int) {
        if (position == chunks.size) {
            later(450) { dealStage = DealStage.COLLECTING; changed(); later(550) { finishDeal() } }; return
        }
        chunks[position].forEachIndexed { offset, (card, seat) ->
            undealt = undealt - card.id
            if (seat == localPlayerIndex) manualOrder = manualOrder + card.id
            emit(card, location(CardActor.DEALER), player(seat), true, seat != localPlayerIndex, delay = offset * 35L)
        }
        dealerTopCard = chunks.getOrNull(position + 1)?.firstOrNull()?.first ?: state.stock.lastOrNull()
        sound("draw")
        changed(); later(300) { dealChunk(chunks, position + 1) }
    }
    fun skipDeal() { if (isDealing) { epoch++; handler.removeCallbacksAndMessages(null); deferred.clear(); finishDeal() } }
    private fun finishDeal() {
        val index = localPlayerIndex
        if (index != null) manualOrder = manualOrder + state.players[index].hand.map { it.id }.filterNot { it in manualOrder }
        undealt = emptySet(); dealerTopCard = null; dealStage = null; synchronizeClock(); if(state.currentPlayerIndex == localPlayerIndex)sound("yourTurn"); runComputers(); changed()
    }
    private fun afterCommit() {
        synchronizeClock()
        if (state.phase == TurnPhase.FINISHED) {
            holdsResult = true; isThinking = false; botStep = null; stopClock()
            later(750) { holdsResult = false; finishRound(); changed() }
        } else { if(state.currentPlayerIndex == localPlayerIndex)sound("yourTurn"); runComputers() }
    }
    private fun finishRound() {
        val result = state.result ?: return
        if (scoredRound == roundNumber) return
        val outcome = roundRules.resolve(result, state.players)
        roundOutcome = outcome
        standings = standings.map { standing ->
            val seat = seatIDs.indexOf(standing.id)
            val score = standing.score + if (seat >= 0) outcome.penalties[seat] else 0
            standing.copy(score = score, eliminated = false)
        }
        scoredRound = roundNumber; lastWinnerSeatID = seatIDs[result.winnerIndex]
        matchWinnerName = outcome.winnerSide?.let { sideName(it) }
        val winningSide=outcome.winnerSide ?: configuration.sideID(result.winnerIndex)
        sound(if(winningSide == configuration.sideID(localPlayerIndex ?: 0)) "win" else "lose")
        notice = when {
            outcome.pointsChallengeSucceeded == false -> "$matchWinnerName wins the match. The points challenger did not cover the gap."
            matchWinnerName != null -> "$matchWinnerName wins the match."
            result.isKonkan -> "Konkan! Round complete."
            result.isPerfect -> "Konkan! Unopened opponents receive 200; opened players count their cards."
            else -> "Round complete. Penalty points carry into the next round."
        }
    }

    private fun runComputers() {
        if (paused || disposed || isDealing || isFinishing || state.phase == TurnPhase.FINISHED || state.currentPlayerIndex == localPlayerIndex) { changed(); return }
        if (isThinking) return
        isThinking = true; val token = ++aiToken
        botStep = "${state.currentPlayer.name} is thinking…"; changed()
        later(paced(650)) { if (token == aiToken) beginBot(token) }
    }
    private fun beginBot(token: Long) {
        if (token != aiToken || state.phase == TurnPhase.FINISHED) return
        val index = state.currentPlayerIndex; val turn = state.turnNumber; val snapshot = game.copy(); val level = difficulty; val generation = epoch; val rules = roundRules
        future = worker.submit {
            val chosen = runCatching {
                val player = snapshot.state.currentPlayer
                if (rules.canDeclareKonkan(index) && !player.contract.requiresKonkan && !player.hasLaidCards && !player.isOpen &&
                    (snapshot.state.phase == TurnPhase.DRAW || snapshot.state.mustDiscardToStart)) {
                    val coverage = MeldFinder.analyze(player.hand).melds.sumOf { it.cards.size }
                    if (coverage >= 10 && (rules.kind == MatchRoundKind.EXTRA_KONKAN || rules.gaps[index] >= 60)) {
                        snapshot.declareKonkan(player.id, if (rules.kind == MatchRoundKind.EXTRA_KONKAN) 3 else null)
                    }
                }
                if (snapshot.state.phase == TurnPhase.DRAW) {
                    if (GameAdvisor.drawsDiscard(snapshot, level)) snapshot.draw(DrawSource.DISCARD) else snapshot.draw(DrawSource.STOCK)
                }
                snapshot to GameAdvisor.plan(snapshot, level)
            }
            handler.post {
                deliver(generation) {
                    if (token != aiToken || state.turnNumber != turn || state.currentPlayerIndex != index) return@deliver
                    chosen.fold(onSuccess = { (drawn, plan) ->
                        val hadDraw = state.phase == TurnPhase.DRAW
                        game = drawn
                        if (hadDraw) {
                            val discard = drawn.state.drawnDiscardID != null
                            val card = state.players[index].hand.last()
                            emit(card, location(if (discard) CardActor.DISCARD else CardActor.STOCK), player(index), !discard, true)
                            sound(if(discard) "takeDiscard" else "draw")
                            botStep = if (discard) "${state.players[index].name} takes ${card.label}" else "${state.players[index].name} draws"
                            notice = botStep!!; synchronizeClock(); changed()
                        }
                        if (plan == null) { isThinking = false; invalid("No complete legal computer turn is available.") }
                        else later(if (hadDraw) paced(1050) else 0) { playBotSteps(token, index, steps(plan.actions), 0, plan) }
                    }, onFailure = { isThinking = false; invalid(it.message ?: "The computer cannot draw a card.") })
                }
            }
        }
    }
    private fun playBotSteps(token: Long, index: Int, steps: List<List<TurnAction>>, position: Int, plan: TurnPlan) {
        if (token != aiToken || state.currentPlayerIndex != index || state.phase == TurnPhase.FINISHED) return
        if (position == steps.size) {
            val succeeded = attempt {
                val card = game.preview(plan.actions).players[index].hand.first { it.id == plan.discardCardID }
                val goesOut = game.preview(plan.actions).players[index].hand.size == 1
                game.submit(plan.copy(declaresHand = goesOut)); botActions = emptyList()
                emit(card, player(index), location(CardActor.DISCARD), true, false)
                sound("discard")
                notice = "${state.players[index].name} throws ${card.label}"; botStep = notice; isThinking = false
                afterCommit()
            }
            if (!succeeded) { isThinking = false; botStep = null; changed() }
            return
        }
        val step = steps[position]
        val succeeded = attempt {
            game.preview(botActions + step)
            withMotion(index) { botActions = botActions + step }
            sound(cue(step))
            val name = state.players[index].name
            botStep = when (step.first()) { is TurnAction.Swap -> "$name takes a Joker"; is TurnAction.Meld -> "$name melds"; is TurnAction.Add -> "$name adds (Ta7shi)" }
            notice = botStep!!; changed()
            later(paced(max(1050, landing() + 350))) { settleThen(index) { playBotSteps(token, index, steps, position + 1, plan) } }
        }
        if (!succeeded) { isThinking = false; botStep = null; changed() }
    }
    private fun steps(actions: List<TurnAction>): List<List<TurnAction>> {
        val result = mutableListOf<MutableList<TurnAction>>()
        actions.forEach { action ->
            val last = result.lastOrNull()?.lastOrNull()
            if (action !is TurnAction.Add && last != null && last.javaClass == action.javaClass) result.last() += action else result += mutableListOf(action)
        }
        return result
    }
    private fun settleThen(index: Int, next: () -> Unit) {
        if (lingering.isEmpty()) { next(); return }
        val release = {
            if (lingering.isEmpty()) next() else {
                withMotion(index, releaseLingering = true) {}
                changed()
                later(landing() + 150, next)
            }
        }
        val wait = lingeringArrivalDelay()
        if (wait > 0) { changed(); later(wait, release) } else release()
    }

    private fun places(index: Int): Map<Int, Pair<Card, CardLocation>> {
        val current = draft
        if (index !in current.players.indices) return emptyMap()
        val held = if (index == localPlayerIndex) hand else current.players[index].hand
        val entries = held.map { it to player(index) } + visibleTable.flatMap { meld -> meld.cards.map { it to CardLocation(CardActor.TABLE, meldID = meld.id) } } + visibleFinishedMelds.flatMap { it.cards }.map { it to location(CardActor.FINISHED) } + visibleDiscard.map { it to location(CardActor.DISCARD) }
        return entries.associateBy { it.first.id }
    }
    private fun withMotion(index: Int, releaseLingering: Boolean = false, change: () -> Unit) {
        val before = places(index)
        val previous = draft
        change()
        val current = draft
        lingerToken++
        lingering = if (releaseLingering) emptyList() else {
            (activeLingering(current) + completed(previous, current, index, userActions + botActions)).sortedBy { it.index }
        }
        val after = places(index)
        val moves = after.values.mapNotNull { (card, place) -> before[card.id]?.second?.takeIf { it != place }?.let { Triple(card, it, place) } }
        val jokerTables = moves.filter { it.first.isJoker && it.second.kind == CardActor.TABLE && it.third == player(index) }.mapNotNull { it.second.meldID }.toSet()
        val batchStart = System.nanoTime()
        var stagger = 0
        lastMotionDelay = 0
        var completedMeld = false
        for ((card, from, to) in moves) {
            val swap = (card.isJoker && from.meldID in jokerTables) || (!card.isJoker && to.meldID in jokerTables && from == player(index))
            val toDiscard = releaseLingering && from.kind == CardActor.TABLE && to.kind == CardActor.DISCARD
            val kind = when {
                toDiscard -> MotionKind.COMPLETED_MELD
                swap -> MotionKind.JOKER_SWAP
                else -> MotionKind.PLAIN
            }
            // The fan leaves together so the queued cards never vanish from its empty table slot.
            val delay = if (toDiscard) 0 else min(stagger++, 8) * 35
            lastMotionDelay = max(lastMotionDelay, delay)
            completedMeld = completedMeld || toDiscard
            emit(card, from, to, index != localPlayerIndex && from == player(index),
                index != localPlayerIndex && to == player(index), kind, delay.toLong(), batchStart)
        }
        if (completedMeld) sound("setComplete")
    }
    private fun completed(previous: GameState, current: GameState, player: Int, actions: List<TurnAction>): List<Lingering> {
        if (current.discard.size <= previous.discard.size || current.discard.take(previous.discard.size) != previous.discard) return emptyList()
        val discarded = current.discard.drop(previous.discard.size)
        val tableIDs = current.table.map { it.id }.toSet()
        val additions = actions.filterIsInstance<TurnAction.Add>().groupBy { it.to }
            .mapValues { (_, moves) -> moves.flatMap { it.cardIDs }.toSet() }
        val swaps = actions.filterIsInstance<TurnAction.Swap>().groupBy { it.meldID }
        val removed = previous.table.filter { it.id !in tableIDs && it.id in additions }
        val laid = actions.filterIsInstance<TurnAction.Meld>().map { it.meld }
            .filter { it.isComplete }.mapNotNull { runCatching { MeldValidator.normalized(it) }.getOrNull() }
        val previousSlots = tableWithLingering(previous).mapIndexed { index, meld -> meld.id to index }.toMap()
        val restored = mutableListOf<Lingering>()
        val appended = mutableListOf<Meld>()
        var start = 0
        while (start < discarded.size) {
            val remaining = discarded.subList(start, discarded.size)
            val whole = removed.firstNotNullOfOrNull { old ->
                val count = if (old.kind == MeldKind.SET) 4 else 14
                if (remaining.size < count) null else
                    completedAddition(old, remaining.subList(0, count), additions.getValue(old.id), swaps[old.id].orEmpty())
            }
            if (whole != null) {
                restored += Lingering(whole, previousSlots.getValue(whole.id))
                start += whole.slots.size
                continue
            }
            val newMeld = laid.firstOrNull { remaining.take(it.slots.size) == it.cards }
            if (newMeld != null) {
                appended += newMeld.copy(ownerIndex = player)
                start += newMeld.slots.size
            } else start++
        }
        val appendAt = current.table.size + activeLingering(current).size + restored.size
        return restored + appended.mapIndexed { index, meld -> Lingering(meld, appendAt + index) }
    }

    private fun completedAddition(old: Meld, cards: List<Card>, additions: Set<Int>, swaps: List<TurnAction.Swap>): Meld? {
        val packet = cards.associateBy { it.id }
        // A completing card can sort first. Match the whole engine packet, including an
        // exact replacement for a Joker if the same move swapped it before adding a card.
        val slots = old.slots.map { slot ->
            if (slot.card.id in packet) slot else {
                val replacement = swaps.firstNotNullOfOrNull { swap ->
                    packet[swap.cardID]?.takeIf { swap.jokerID == slot.card.id && it.face == slot.face }
                } ?: return null
                MeldSlot(replacement, slot.face)
            }
        }
        val retained = slots.map { it.card.id }.toSet()
        val extra = cards.filter { it.id !in retained }
        if (extra.isEmpty() || extra.any { it.id !in additions }) return null
        return runCatching { MeldValidator.extending(old.copy(slots = slots), extra) }.getOrNull()
            ?.takeIf { it.isComplete && it.cards == cards }
    }
    private fun scheduleLinger(index: Int) {
        if (lingering.isEmpty()) return
        val token = lingerToken
        later(max(landing(), lingeringArrivalDelay()) + 450) {
            if (token == lingerToken && lingering.isNotEmpty()) {
                withMotion(index, releaseLingering = true) {}
                changed()
            }
        }
    }
    private fun lingeringArrivalDelay(): Int {
        val lastArrival = motions.asSequence().filter { motion ->
            motion.destination.kind == CardActor.TABLE && lingering.any { it.meld.id == motion.destination.meldID }
        }.maxOfOrNull { it.startNano + it.durationMillis * 1_000_000 } ?: return 0
        val remaining = (lastArrival - System.nanoTime()).coerceAtLeast(0)
        return ((remaining + 999_999) / 1_000_000).toInt()
    }
    private fun emit(card: Card, source: CardLocation, destination: CardLocation, starts: Boolean, ends: Boolean, kind: MotionKind = MotionKind.PLAIN, delay: Long = 0, batchStart: Long = System.nanoTime()) {
        motions += CardMotion(++motionSerial, card, source, destination, starts, ends, batchStart + delay * 1_000_000, kind = kind)
        if (motions.size > 256) motions.subList(0, motions.size - 256).clear()
    }
    private fun location(actor: CardActor) = CardLocation(actor)
    private fun player(index: Int) = CardLocation(CardActor.PLAYER, index)
    private fun landing(): Int = 530 + lastMotionDelay

    fun configureTurnTimer(seconds: Int) {
        if (seconds !in listOf(15, 30, 60)) return
        turnDuration = seconds; timerEnabled = true; stopClock(); synchronizeClock(); changed()
    }
    private fun stopClock() { handler.removeCallbacks(timerTick); timerIsRunning = false; clockKey = null; deadlineNano = 0 }
    private fun synchronizeClock() {
        if (!timerEnabled || disposed || paused || resolvingTimeout || isDealing || isFinishing || state.phase == TurnPhase.FINISHED) { stopClock(); return }
        val key = TimerKey(state.turnNumber, state.currentPlayerIndex, state.phase)
        if (key == clockKey && timerIsRunning) return
        stopClock(); clockKey = key; turnTimeRemaining = turnDuration; deadlineNano = System.nanoTime() + turnDuration * 1_000_000_000L; timerIsRunning = true; handler.postDelayed(timerTick, 100)
    }
    private fun timeoutPlan(staged: List<TurnAction>): TurnPlan? {
        val held = runCatching { game.preview(staged).currentPlayer.hand }.getOrNull() ?: return null
        val preferred = picked.singleOrNull()
        return (listOfNotNull(preferred) + held.asReversed().map { it.id }).distinct().map { TurnPlan(staged, it) }.firstOrNull { runCatching { game.preview(it) }.isSuccess }
    }
    private fun onTimeout() {
        if (resolvingTimeout || isDealing || isFinishing || state.phase == TurnPhase.FINISHED) return
        resolvingTimeout = true; stopClock(); aiToken++; future?.cancel(true); isThinking = false; botStep = null; cancelMeldChoice()
        val index = state.currentPlayerIndex
        if (state.phase == TurnPhase.DRAW) { drawAfterTimeout(index); return }
        var plan = timeoutPlan(userActions + botActions)
        if (plan == null) { withMotion(index) { userActions = emptyList(); botActions = emptyList(); picked.clear(); restoreGroups() }; plan = timeoutPlan(emptyList()) }
        if (plan == null) {
            if (state.drawnDiscardID != null) {
                try { withMotion(index) { game.undoDraw() }; isFinishing = true; changed(); later(landing() + 80) { isFinishing = false; drawAfterTimeout(index) } }
                catch (failure: Exception) { resolvingTimeout = false; invalid(failure.message ?: "Cannot return the pickup.") }
            } else { resolvingTimeout = false; invalid("No legal automatic discard is available.") }
            return
        }
        val committed = plan
        isFinishing = true
        settleThen(index) {
            isFinishing = false
            attempt {
                withMotion(index) { game.submit(committed); userActions = emptyList(); botActions = emptyList(); picked.clear(); groupsBeforeDraft = null; trimGroups() }
                sound("discard")
                resolvingTimeout = false; notice = "Time is up. One legal card was discarded."; afterCommit()
            }
        }
    }
    private fun drawAfterTimeout(index: Int) {
        attempt {
            game.draw(DrawSource.STOCK); picked.clear()
            val card = state.players[index].hand.last(); if (index == localPlayerIndex) placeAtRightEnd(card.id)
            emit(card, location(CardActor.STOCK), player(index), true, index != localPlayerIndex)
            sound("draw")
            resolvingTimeout = false; notice = "Time is up. Drew from stock; a fresh discard timer starts."; synchronizeClock(); runComputers()
        }
        resolvingTimeout = false
    }

    /** The activity suspends the phase clock while backgrounded; deferred work never mutates a hidden table. */
    fun pause() {
        if (paused || disposed) return
        pausedRemaining = if (timerIsRunning) (deadlineNano - System.nanoTime()).coerceAtLeast(0) else 0
        handler.removeCallbacks(timerTick); timerIsRunning = false; paused = true
    }
    fun resume() {
        if (disposed) return
        val wasPaused = paused; paused = false
        if (wasPaused && clockKey != null && pausedRemaining > 0 && !isDealing && !isFinishing && state.phase != TurnPhase.FINISHED) {
            deadlineNano = System.nanoTime() + pausedRemaining; timerIsRunning = true; handler.postDelayed(timerTick, 100)
        } else synchronizeClock()
        val waiting = deferred.toList(); deferred.clear(); waiting.forEach { it() }
        if (!isThinking) runComputers()
        changed()
    }
    fun dispose() {
        if (disposed) return
        disposed = true; epoch++; aiToken++; handler.removeCallbacksAndMessages(null); future?.cancel(true); worker.shutdownNow(); deferred.clear(); timerIsRunning = false; onChanged = {}; onSound = {}
    }
    private fun later(milliseconds: Int, block: () -> Unit) {
        val generation = epoch
        handler.postDelayed({ deliver(generation, block) }, milliseconds.toLong().coerceAtLeast(0))
    }
    private fun deliver(generation: Long, block: () -> Unit) {
        if (disposed || generation != epoch) return
        if (paused) deferred += { if (!disposed && generation == epoch) block() } else block()
    }
    private fun changed() { if (!disposed && !paused) onChanged() }
    private fun invalid(message: String) { error = message; sound("invalid"); changed() }
    private fun attempt(block: () -> Unit): Boolean = try { block(); error = null; synchronizeClock(); changed(); true } catch (failure: Exception) { invalid(failure.message ?: "That move is not legal."); false }
    private fun paced(milliseconds: Int) = (milliseconds * paceFactor.coerceIn(0.3, 3.0)).toInt()
    private fun suitOrder(card: Card): Int = when (card.suit) { Suit.CLUBS -> 0; Suit.DIAMONDS -> 1; Suit.SPADES -> 2; Suit.HEARTS -> 3; null -> 5 }
}
