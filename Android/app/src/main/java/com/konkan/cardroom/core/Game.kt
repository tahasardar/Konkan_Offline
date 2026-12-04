package com.konkan.cardroom.core

import java.util.UUID

enum class GameErrorCode {
    INVALID_SETUP, WRONG_PHASE, EMPTY_PILE, CARD_NOT_IN_HAND, INVALID_MELD, OPENING_REQUIRED,
    DISCARD_MUST_OPEN, DISCARD_PICKUP_THROWN_BACK, LEAVE_ONE_TO_DISCARD, NO_DRAW_TO_UNDO,
    INITIAL_DISCARD_REQUIRED, INVALID_HAND_DECLARATION, INVALID_ROUND_CONTRACT, DISCARD_PICKUP_LIMIT,
    KONKAN_REQUIRES_FINISH, INVALID_KONKAN_LAYOUT, KONKAN_TA7SHI_UNAVAILABLE, INVALID_KONKAN_DECLARATION
}
class GameException(val code: GameErrorCode, message: String) : IllegalArgumentException(message)
internal fun fail(code: GameErrorCode, message: String): Nothing = throw GameException(code, message)
internal fun rule(condition: Boolean, code: GameErrorCode, message: String) { if (!condition) fail(code, message) }

data class Player(val id: Int, val name: String, val hand: List<Card>, val isOpen: Boolean = false, val hasLaidCards: Boolean = false,
                  val contract: RoundContract = RoundContract.Standard, val roundProgress: RoundProgress = RoundProgress()) {
    val penalty: Int get() = hand.sumOf { it.penalty }
}
enum class TurnPhase { DRAW, ACTION, FINISHED }
enum class DrawSource { STOCK, DISCARD }
data class RoundResult(val winnerIndex: Int, val isPerfect: Boolean, val penalties: List<Int>, val isKonkan: Boolean = false) {
    val scoreChanges: List<Int> get() = penalties
}
data class GameState(
    val players: List<Player>, val currentPlayerIndex: Int = 0, val stock: List<Card> = emptyList(),
    val discard: List<Card> = emptyList(), val table: List<Meld> = emptyList(),
    val phase: TurnPhase = TurnPhase.ACTION, val drawnDiscardID: Int? = null, val result: RoundResult? = null,
    val turnNumber: Int = 1, val mustDiscardToStart: Boolean = false, val finishedMelds: List<Meld> = emptyList()
) {
    val currentPlayer: Player get() = players[currentPlayerIndex]
    internal fun frozen() = copy(players = immutable(players.map { it.copy(hand = immutable(it.hand)) }),
        stock = immutable(stock), discard = immutable(discard), table = immutable(table.map { it.frozen() }),
        finishedMelds = immutable(finishedMelds.map { it.frozen() }), result = result?.copy(penalties = immutable(result.penalties)))
}
sealed interface TurnAction {
    data class Meld(val meld: com.konkan.cardroom.core.Meld) : TurnAction
    data class Add(val cardIDs: List<Int>, val to: UUID) : TurnAction
    data class Swap(val cardID: Int, val meldID: UUID, val jokerID: Int) : TurnAction
}
data class TurnPlan(val actions: List<TurnAction> = emptyList(), val discardCardID: Int, val declaresHand: Boolean = false)

/** Independent copy-on-write snapshots. Failed preview/submit never changes the live game. */
class Game {
    private var current: GameState
    private var beforeDraw: GameState? = null
    private var hasDrawnThisTurn = false
    val state: GameState get() = current

    constructor(playerNames: List<String> = listOf("You", "Computer"), seed: Long? = null, startingPlayer: Int = 0,
                roundContracts: List<RoundContract>? = null) {
        rule(playerNames.size in 2..4 && startingPlayer in playerNames.indices, GameErrorCode.INVALID_SETUP, "Konkan requires two to four players and a valid starter.")
        val contracts = roundContracts ?: List(playerNames.size) { RoundContract.Standard }
        rule(contracts.size == playerNames.size, GameErrorCode.INVALID_ROUND_CONTRACT, "Provide one round contract for each player.")
        contracts.forEach { it.validate() }
        val deck = Deck.shuffled(seed).toMutableList()
        val hands = playerNames.map { mutableListOf<Card>() }
        repeat(14) { for (hand in hands) hand += deck.removeAt(deck.lastIndex) }
        hands[startingPlayer] += deck.removeAt(deck.lastIndex)
        current = GameState(players = playerNames.indices.map { Player(it, playerNames[it], hands[it], contract = contracts[it]) },
            currentPlayerIndex = startingPlayer, stock = deck, mustDiscardToStart = true).frozen()
    }
    /** Trusted fixtures/restoration only: remote input needs a separate validation boundary. */
    constructor(state: GameState) { current = state.frozen() }
    fun copy(): Game = Game(current).also { it.beforeDraw = beforeDraw; it.hasDrawnThisTurn = hasDrawnThisTurn }

    /** Match roles decide eligibility; this engine enforces declaration timing and binding. */
    fun declareKonkan(playerID: Int, maxDiscardPickups: Int? = null) {
        val contract = RoundContract.Konkan(maxDiscardPickups)
        val player = current.currentPlayer
        rule(player.id == playerID && (current.phase == TurnPhase.DRAW ||
            current.phase == TurnPhase.ACTION && current.mustDiscardToStart) && beforeDraw == null && !hasDrawnThisTurn &&
            current.drawnDiscardID == null && !player.hasLaidCards && !player.isOpen &&
            player.roundProgress.usedPreOpeningTa7shi == 0 && !player.contract.requiresKonkan,
            GameErrorCode.INVALID_KONKAN_DECLARATION,
            "Declare Konkan once, at the beginning of your own turn before drawing or placing cards.")
        player.roundProgress.validate(contract)
        val players = current.players.toMutableList()
        players[current.currentPlayerIndex] = player.copy(contract = contract)
        current = current.copy(players = players).frozen()
    }

    fun draw(source: DrawSource) {
        rule(current.phase == TurnPhase.DRAW, GameErrorCode.WRONG_PHASE, "Draw is not available in this phase.")
        current.currentPlayer.roundProgress.validate(current.currentPlayer.contract)
        val limit = current.currentPlayer.contract.maxDiscardPickups
        rule(source != DrawSource.DISCARD || limit == null || current.currentPlayer.roundProgress.discardPickups < limit,
            GameErrorCode.DISCARD_PICKUP_LIMIT, "You have used every discard pickup allowed by your Konkan contract.")
        var next = current
        if (source == DrawSource.STOCK && next.stock.isEmpty() && next.discard.size > 1) {
            next = next.copy(stock = next.discard.dropLast(1).shuffled(), discard = listOf(next.discard.last()))
        }
        val pile = if (source == DrawSource.STOCK) next.stock else next.discard
        rule(pile.isNotEmpty(), GameErrorCode.EMPTY_PILE, "No card is available; recycling requires cards beneath the top discard.")
        val card = pile.last()
        val players = next.players.toMutableList()
        var progress = next.currentPlayer.roundProgress
        if (source == DrawSource.DISCARD) {
            rule(progress.discardPickups < Int.MAX_VALUE, GameErrorCode.INVALID_ROUND_CONTRACT,
                "The discard pickup counter exceeds its supported range.")
            progress = progress.copy(discardPickups = progress.discardPickups + 1)
        }
        players[next.currentPlayerIndex] = next.currentPlayer.copy(hand = next.currentPlayer.hand + card, roundProgress = progress)
        next = if (source == DrawSource.STOCK) next.copy(stock = pile.dropLast(1)) else next.copy(discard = pile.dropLast(1))
        beforeDraw = current
        current = next.copy(players = players, drawnDiscardID = if (source == DrawSource.DISCARD) card.id else null, phase = TurnPhase.ACTION).frozen()
        hasDrawnThisTurn = true
    }
    fun undoDraw() {
        rule(current.drawnDiscardID != null && beforeDraw != null && current.phase == TurnPhase.ACTION,
            GameErrorCode.NO_DRAW_TO_UNDO, "Only an uncommitted public discard draw can be undone.")
        current = beforeDraw!!; beforeDraw = null
    }
    fun preview(actions: List<TurnAction>): GameState = apply(actions, null, false)
    fun preview(plan: TurnPlan): GameState = apply(plan.actions, plan.discardCardID, plan.declaresHand)
    fun submit(plan: TurnPlan) { val next = preview(plan); current = next; beforeDraw = null; hasDrawnThisTurn = false }

    private fun apply(actions: List<TurnAction>, finalDiscard: Int?, declaresHand: Boolean): GameState {
        rule(current.phase == TurnPhase.ACTION, GameErrorCode.WRONG_PHASE, "This move requires the action phase.")
        rule(!current.mustDiscardToStart || actions.isEmpty(), GameErrorCode.INITIAL_DISCARD_REQUIRED, "The starter must discard immediately before drawing or melding.")
        val index = current.currentPlayerIndex
        val original = current.currentPlayer
        original.roundProgress.validate(original.contract)
        val requiresKonkan = original.contract.requiresKonkan
        val existingMeldIDs = current.table.map { it.id }.toSet()
        val newMelds = mutableListOf<Meld>()
        var progress = original.roundProgress
        val hand = original.hand.toMutableList()
        val table = current.table.toMutableList()
        val discard = current.discard.toMutableList()
        val players = current.players.toMutableList()
        var isOpen = original.isOpen
        var openingPoints = 0
        var placed = false
        var madeTa7shi = false
        val newlyMelded = mutableSetOf<Int>()
        val newMeldIDs = mutableSetOf<UUID>()
        fun handCards(ids: List<Int>): List<Card> {
            rule(ids.isNotEmpty() && ids.distinct().size == ids.size, GameErrorCode.CARD_NOT_IN_HAND, "Select distinct cards from your hand.")
            return ids.map { id -> hand.firstOrNull { it.id == id } ?: fail(GameErrorCode.CARD_NOT_IN_HAND, "That card is not in your hand.") }
        }
        for (action in actions) when (action) {
            is TurnAction.Meld -> {
                val meld = MeldValidator.normalized(action.meld).copy(ownerIndex = index)
                rule((table + current.finishedMelds).none { it.id == meld.id }, GameErrorCode.INVALID_MELD, "Each meld needs a unique identifier.")
                val owned = handCards(meld.cards.map { it.id })
                rule(owned.toSet() == meld.cards.toSet(), GameErrorCode.CARD_NOT_IN_HAND, "A card cannot change its physical face.")
                val ids = owned.map { it.id }.toSet()
                hand.removeAll { it.id in ids }; newlyMelded += ids; newMeldIDs += meld.id
                newMelds += meld
                openingPoints += meld.points
                if (openingPoints >= 51) isOpen = true
                if (meld.isComplete && !requiresKonkan) discard += meld.cards else table += meld
                placed = true
            }
            is TurnAction.Add -> {
                if (requiresKonkan) rule(!original.isOpen && action.cardIDs.size == 1 && action.to in existingMeldIDs &&
                    progress.usedPreOpeningTa7shi < original.contract.ta7shiAllowance, GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE,
                    "Konkan permits only its unused one-card Ta7shi into an existing table meld; a Joker swap does not count.")
                rule(requiresKonkan || isOpen || action.to in newMeldIDs, GameErrorCode.OPENING_REQUIRED, "Open with 51 before adding to earlier table melds.")
                val owned = handCards(action.cardIDs)
                val m = table.indexOfFirst { it.id == action.to }
                rule(m >= 0, GameErrorCode.INVALID_MELD, "That active table meld no longer exists.")
                val before = table[m].points
                val extended = MeldValidator.extending(table[m], owned)
                if (action.to in newMeldIDs) {
                    openingPoints += extended.points - before
                    if (openingPoints >= 51) isOpen = true
                    newlyMelded += action.cardIDs
                }
                if (extended.isComplete) { table.removeAt(m); discard += extended.cards } else table[m] = extended
                val ids = action.cardIDs.toSet(); hand.removeAll { it.id in ids }
                if (requiresKonkan) progress = progress.copy(usedPreOpeningTa7shi = progress.usedPreOpeningTa7shi + 1)
                placed = true; madeTa7shi = true
            }
            is TurnAction.Swap -> {
                rule(!requiresKonkan, GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE,
                    "Konkan permits a one-card table addition, not a Joker swap.")
                rule(isOpen, GameErrorCode.OPENING_REQUIRED, "Open with 51 before taking a table Joker.")
                val actual = handCards(listOf(action.cardID)).first()
                val m = table.indexOfFirst { it.id == action.meldID }
                rule(!actual.isJoker && m >= 0, GameErrorCode.INVALID_MELD, "That active table meld no longer exists.")
                val slot = table[m].slots.indexOfFirst { it.card.id == action.jokerID && it.card.isJoker }
                rule(slot >= 0 && actual.face == table[m].slots[slot].face, GameErrorCode.INVALID_MELD, "Use the exact rank and suit represented by this Joker.")
                val joker = table[m].slots[slot].card
                val slots = table[m].slots.toMutableList()
                slots[slot] = MeldSlot(actual, slots[slot].face)
                table[m] = table[m].copy(slots = immutable(slots))
                hand.removeAll { it.id == actual.id }; hand += joker; newlyMelded -= joker.id
                placed = true; madeTa7shi = true
            }
        }
        rule(hand.isNotEmpty(), GameErrorCode.LEAVE_ONE_TO_DISCARD, "Keep one final card to discard.")
        var player = original.copy(hand = hand, isOpen = isOpen, hasLaidCards = original.hasLaidCards || placed, roundProgress = progress)
        players[index] = player
        var draft = current.copy(players = players, table = table, discard = discard)
        if (finalDiscard == null) return draft.frozen()
        rule(!requiresKonkan || newMelds.isEmpty() || hand.size == 1, GameErrorCode.KONKAN_REQUIRES_FINISH,
            "A Konkan player can lay new melds only as a complete Konkan finish.")
        rule(!placed || isOpen || requiresKonkan && newMelds.isEmpty(), GameErrorCode.OPENING_REQUIRED, "The first drop must reach 51 in this turn.")
        current.drawnDiscardID?.let { picked ->
            rule(finalDiscard != picked, GameErrorCode.DISCARD_PICKUP_THROWN_BACK, "You cannot throw the picked-up card straight back. Use Put back instead.")
            rule(isOpen || requiresKonkan, GameErrorCode.DISCARD_MUST_OPEN, "An unopened player who takes the discard must open with 51 this turn.")
        }
        val discardIndex = hand.indexOfFirst { it.id == finalDiscard }
        rule(discardIndex >= 0, GameErrorCode.CARD_NOT_IN_HAND, "Select one card still in your hand to discard.")
        val thrown = hand.removeAt(discardIndex)
        if (requiresKonkan && hand.isEmpty()) {
            rule(KonkanLayout.isValid(newMelds, progress.usedPreOpeningTa7shi), GameErrorCode.INVALID_KONKAN_LAYOUT,
                "Konkan requires ten cards in valid new melds and a separate four-card meld, or a three-card meld after one pre-opening Ta7shi.")
            rule(openingPoints >= 51, GameErrorCode.OPENING_REQUIRED, "The first drop must reach 51 in this turn.")
        }
        rule(!declaresHand || hand.isEmpty(), GameErrorCode.INVALID_HAND_DECLARATION, "Hand requires a complete legal finish and a final discard.")
        discard += thrown
        player = player.copy(hand = hand); players[index] = player
        draft = draft.copy(players = players, discard = discard, drawnDiscardID = null, mustDiscardToStart = false)
        if (hand.isEmpty()) {
            val laidOriginals = original.hand.filter { it.id != finalDiscard }.map { it.id }.toSet()
            val perfect = declaresHand && !original.hasLaidCards && original.hand.size == 15 && newlyMelded.containsAll(laidOriginals) && !madeTa7shi
            val penalties = players.indices.map { p -> if (p == index) 0 else if (players[p].isOpen) players[p].penalty else if (perfect) 200 else 100 }
            draft = draft.copy(result = RoundResult(index, perfect, penalties, isKonkan = requiresKonkan), phase = TurnPhase.FINISHED)
        } else draft = draft.copy(currentPlayerIndex = (index + 1) % players.size, phase = TurnPhase.DRAW, turnNumber = current.turnNumber + 1)
        return draft.frozen()
    }
}
