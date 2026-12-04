package com.konkan.cardroom.core

import kotlin.math.abs

/** A contract branch cannot fall back to the ordinary partial-opening search. */
internal object KonkanAdvisor {
    fun handPlan(game: Game, actions: List<TurnAction>): TurnPlan? = solver(game)?.finish(actions)

    fun plan(game: Game, difficulty: Difficulty): TurnPlan? {
        if (game.state.phase != TurnPhase.ACTION) return null
        if (game.state.mustDiscardToStart) return discardPlan(game, emptyList(), difficulty)
        val search = solver(game) ?: return null
        search.finish(emptyList())?.let { return it }
        val additions = earlyAdditions(game)
        // Subsets and packing memo are shared across every possible one-card addition.
        for (addition in additions) search.finish(listOf(addition))?.let { return it }
        var best = discardPlan(game, emptyList(), difficulty)
        var value = best?.let { runCatching { score(game.preview(it).players[game.state.currentPlayerIndex].hand) }.getOrNull() } ?: Int.MIN_VALUE
        for (addition in additions) {
            val candidate = discardPlan(game, listOf(addition), difficulty) ?: continue
            val remaining = runCatching { game.preview(candidate).players[game.state.currentPlayerIndex].hand }.getOrNull() ?: continue
            val candidateValue = score(remaining)
            if (candidateValue > value) { best = candidate; value = candidateValue }
        }
        return best
    }

    fun takesDiscard(game: Game, difficulty: Difficulty): Boolean {
        if (game.state.phase != TurnPhase.DRAW || game.state.discard.isEmpty()) return false
        val copy = game.copy()
        if (runCatching { copy.draw(DrawSource.DISCARD) }.isFailure) return false
        val candidate = plan(copy, difficulty) ?: return false
        val result = runCatching { copy.preview(candidate) }.getOrNull() ?: return false
        if (result.phase == TurnPhase.FINISHED) return true
        val before = MeldFinder.analyze(game.state.currentPlayer.hand)
        val after = MeldFinder.analyze(copy.state.currentPlayer.hand)
        val oldCoverage = before.melds.sumOf { it.cards.size }
        val newCoverage = after.melds.sumOf { it.cards.size }
        return newCoverage > oldCoverage || newCoverage == oldCoverage && after.points > before.points
    }

    private fun score(hand: List<Card>) = -hand.size * 1_000 - hand.sumOf { it.penalty }

    private fun earlyAdditions(game: Game): List<TurnAction.Add> {
        val player = game.state.currentPlayer
        if (player.isOpen || player.roundProgress.usedPreOpeningTa7shi >= player.contract.ta7shiAllowance) return emptyList()
        return player.hand.mapNotNull { card ->
            game.state.table.firstNotNullOfOrNull { meld ->
                val action = TurnAction.Add(listOf(card.id), meld.id)
                if (runCatching { game.preview(listOf(action)) }.isSuccess) action else null
            }
        }
    }

    private fun discardPlan(game: Game, actions: List<TurnAction>, difficulty: Difficulty): TurnPlan? {
        val draft = runCatching { game.preview(actions) }.getOrNull() ?: return null
        val throwable = draft.currentPlayer.hand.filter { it.id != draft.drawnDiscardID }
        val values = throwable.associate { it.id to discardValue(it, draft.currentPlayer.hand, draft.table, difficulty) }
        val ordered = throwable.sortedByDescending { values.getValue(it.id) }
        for (card in ordered) {
            val proposal = TurnPlan(actions, card.id)
            if (runCatching { game.preview(proposal) }.isSuccess) return proposal
        }
        return null
    }

    private fun discardValue(card: Card, hand: List<Card>, table: List<Meld>, difficulty: Difficulty): Int {
        if (card.isJoker) return -100_000
        if (difficulty == Difficulty.EASY) return card.penalty * 3
        var value = card.penalty * 3
        for (other in hand) if (other.id != card.id && !other.isJoker) {
            if (card.rank == other.rank && card.suit != other.suit) value -= 14
            if (card.suit == other.suit) {
                val a = card.rank!!.rawValue; val b = other.rank!!.rawValue
                val distance = minOf(abs(a - b), abs((if (a == 1) 14 else a) - (if (b == 1) 14 else b)))
                if (distance == 1) value -= 12 else if (distance == 2) value -= 5
            }
        }
        if (difficulty == Difficulty.VERY_HARD && table.any { meld ->
            runCatching { MeldValidator.extending(meld, listOf(card)) }.isSuccess ||
                meld.slots.any { it.card.isJoker && it.face == card.face }
        }) value -= 1_000
        return value
    }

    private fun solver(game: Game): FinishSearch? {
        val cards = game.state.currentPlayer.hand
        if (game.state.phase != TurnPhase.ACTION || game.state.mustDiscardToStart || cards.isEmpty() ||
            cards.size > 16 || cards.map { it.id }.distinct().size != cards.size) return null
        return FinishSearch(game, cards)
    }

    private class FinishSearch(val game: Game, cards: List<Card>) {
        val indices = cards.mapIndexed { index, card -> card.id to index }.toMap()
        val search = MeldSearch(cards)

        fun finish(actions: List<TurnAction>): TurnPlan? {
            val draft = runCatching { game.preview(actions) }.getOrNull() ?: return null
            val laid = actions.filterIsInstance<TurnAction.Meld>().map { it.meld }
            val laidCount = laid.sumOf { it.cards.size }
            val size = if (draft.currentPlayer.roundProgress.usedPreOpeningTa7shi == 0) 4 else 3
            if (draft.currentPlayer.hand.size + laidCount != 11 + size) return null
            var heldMask = 0
            for (card in draft.currentPlayer.hand) {
                val index = indices[card.id] ?: return null
                heldMask = heldMask or (1 shl index)
            }
            for (discard in draft.currentPlayer.hand) if (discard.id != draft.drawnDiscardID) {
                val rest = heldMask xor (1 shl indices.getValue(discard.id))
                if (laid.any { it.cards.size == size }) {
                    val packing = search.best(rest)
                    if (packing.mask == rest) proposal(actions, packing.indices, discard.id)?.let { return it }
                } else for ((index, terminal) in search.candidates.withIndex()) {
                    if (terminal.meld.cards.size != size || terminal.mask and rest != terminal.mask) continue
                    val body = rest xor terminal.mask
                    if (Integer.bitCount(body) + laidCount != 10) continue
                    val packing = search.best(body)
                    if (packing.mask == body) proposal(actions, packing.indices + index, discard.id)?.let { return it }
                }
            }
            return null
        }

        private fun proposal(prefix: List<TurnAction>, meldIndices: List<Int>, discardID: Int): TurnPlan? {
            val plan = TurnPlan(prefix + meldIndices.map { TurnAction.Meld(search.candidates[it].meld) }, discardID, true)
            return if (runCatching { game.preview(plan) }.isSuccess) plan else null
        }
    }
}
