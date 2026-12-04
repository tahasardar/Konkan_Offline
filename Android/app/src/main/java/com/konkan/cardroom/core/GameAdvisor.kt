package com.konkan.cardroom.core

import java.util.UUID
import kotlin.math.abs

/** Local legal opponent. Decisions use only the active hand and public faces, never the stock order or other hands. */
object GameAdvisor {
    fun plan(game: Game, difficulty: Difficulty = Difficulty.HARD): TurnPlan? {
        if (game.state.currentPlayer.contract.requiresKonkan) return KonkanAdvisor.plan(game, difficulty)
        return when (difficulty) {
            Difficulty.EASY -> easyPlan(game)
            Difficulty.HARD -> hardPlan(game)
            Difficulty.VERY_HARD -> veryHardPlan(game)
        }
    }

    fun prefersDiscard(game: Game): Boolean = drawsDiscard(game, Difficulty.HARD)
    fun drawsDiscard(game: Game, difficulty: Difficulty = Difficulty.HARD): Boolean {
        if (game.state.currentPlayer.contract.requiresKonkan) return KonkanAdvisor.takesDiscard(game, difficulty)
        if (game.state.phase != TurnPhase.DRAW || game.state.discard.isEmpty()) return false
        val copy = game.copy()
        if (runCatching { copy.draw(DrawSource.DISCARD) }.isFailure) return false
        val picked = copy.state.drawnDiscardID ?: return false
        val candidate = plan(copy, difficulty) ?: return false
        val after = runCatching { copy.preview(candidate) }.getOrNull() ?: return false
        return when (difficulty) {
            Difficulty.HARD -> usesCard(picked, candidate, copy)
            Difficulty.EASY -> after.phase == TurnPhase.FINISHED || laysInNewMeld(picked, candidate) && Dice(copy.state, 0xD15C_A4D5L).chance(0.6)
            Difficulty.VERY_HARD -> {
                if (usesCard(picked, candidate, copy)) true else {
                    val kept = after.players[copy.state.currentPlayerIndex].hand
                    val card = kept.firstOrNull { it.id == picked }
                    val read = PublicRead(copy.state)
                    card != null && read.keepValue(card, kept.filter { it.id != picked }) >= read.expectedKeepValue(kept.filter { it.id != picked }) + 4
                }
            }
        }
    }
    fun usesCard(id: Int, plan: TurnPlan, game: Game): Boolean {
        if (plan.discardCardID == id) return false
        val result = runCatching { game.preview(plan) }.getOrNull() ?: return false
        return result.players[game.state.currentPlayerIndex].hand.none { it.id == id }
    }

    private fun hardPlan(game: Game): TurnPlan? {
        if (game.state.phase != TurnPhase.ACTION) return null
        val hand = game.state.currentPlayer.hand
        if (hand.isEmpty() || hand.size > 16) return null
        if (game.state.mustDiscardToStart) return hand.maxByOrNull { discardPriority(it, hand) }?.let { TurnPlan(discardCardID = it.id) }
        var best = searchPlan(game, emptyList())
        if (game.state.currentPlayer.isOpen) for (swap in jokerSwaps(game)) {
            val candidate = searchPlan(game, listOf(swap)) ?: continue
            if (candidate.value > (best?.value ?: Int.MIN_VALUE)) best = candidate
        }
        return best?.plan
    }
    private fun jokerSwaps(game: Game): List<TurnAction.Swap> = game.state.table.flatMap { meld ->
        meld.slots.mapNotNull { slot ->
            if (!slot.card.isJoker) null else game.state.currentPlayer.hand.firstOrNull { it.face == slot.face }?.let {
                TurnAction.Swap(it.id, meld.id, slot.card.id)
            }
        }
    }
    private data class SearchStyle(val budget: Int = 4_000, val throwsAroundPickup: Boolean = false,
        val optionalTa7shi: Boolean = true, val structure: PublicRead? = null)
    private data class Found(val plan: TurnPlan, val value: Int, val finishes: Boolean)
    private data class Extension(val meld: Meld, val cardID: Int)

    private fun searchPlan(game: Game, prefix: List<TurnAction>, style: SearchStyle = SearchStyle(), known: List<MeldCandidate>? = null): Found? {
        val hand = game.state.currentPlayer.hand
        val start = runCatching { game.preview(prefix) }.getOrNull() ?: return null
        val working = start.currentPlayer.hand
        if (working.isEmpty() || working.size > 16) return null
        val all = if (prefix.isEmpty()) known ?: MeldSearch.enumerate(working) else MeldSearch.enumerate(working)
        val candidates = all.filter { Integer.bitCount(it.mask) < working.size }
        val shape = style.structure?.let { HandShape(working, it) }
        val handPenalty = hand.sumOf { it.penalty }
        var best: Found? = null
        val visited = mutableMapOf<Int, Int>()
        var visits = 0
        val extensions = mutableMapOf<Extension, Meld?>()
        fun extended(meld: Meld, card: Card): Meld? {
            val key = Extension(meld, card.id)
            if (extensions.containsKey(key)) return extensions[key]
            val result = runCatching { MeldValidator.extending(meld, listOf(card)) }.getOrNull()
            extensions[key] = result
            return result
        }
        fun consider(melds: List<TurnAction>) {
            val actions = prefix + melds
            val draft = runCatching { game.preview(actions) }.getOrNull() ?: return
            var augmented = actions
            var held = draft.currentPlayer.hand.toMutableList()
            val table = draft.table.toMutableList()
            if (draft.currentPlayer.isOpen) {
                val before = held.toList()
                var progressed = true
                while (progressed && held.size > 1) {
                    progressed = false
                    val sorted = held.sortedWith(compareByDescending<Card> { it.id == draft.drawnDiscardID }.thenByDescending { it.penalty })
                    loop@ for (card in sorted) if (!card.isJoker) for ((index, meld) in table.withIndex()) {
                        if (!mayExtend(meld, card)) continue
                        val next = extended(meld, card) ?: continue
                        if (next.isComplete) table.removeAt(index) else table[index] = next
                        held.removeAll { it.id == card.id }
                        augmented += TurnAction.Add(listOf(card.id), meld.id)
                        progressed = true
                        break@loop
                    }
                }
                if (!style.optionalTa7shi && held.size > 1) { held = before.toMutableList(); augmented = actions }
            }
            val throwable = if (style.throwsAroundPickup) held.filter { it.id != draft.drawnDiscardID } else held
            val discard = throwable.maxByOrNull { discardPriority(it, held) } ?: return
            if (discard.id == draft.drawnDiscardID) return
            val left = held.filter { it.id != discard.id }
            val finishes = left.isEmpty()
            var value = (if (finishes) 1_000_000 else 0) + (hand.size - left.size) * 1_000 + handPenalty - left.sumOf { it.penalty }
            if (shape != null) value = value * 8 + shape.score(left)
            if (value <= (best?.value ?: Int.MIN_VALUE)) return
            val proposal = TurnPlan(augmented, discard.id)
            if (runCatching { game.preview(proposal) }.isSuccess) best = Found(proposal, value, finishes)
        }
        consider(emptyList())
        fun search(startIndex: Int, used: Int, points: Int, actions: List<TurnAction>) {
            if (visits >= style.budget || Thread.currentThread().isInterrupted) return
            visits++
            if (game.state.currentPlayer.isOpen || points >= 51) consider(actions)
            for (index in startIndex until candidates.size) {
                val c = candidates[index]
                if (used and c.mask != 0) continue
                val next = used or c.mask
                if (Integer.bitCount(next) >= working.size) continue
                val nextPoints = points + c.meld.points
                if ((visited[next] ?: -1) >= nextPoints) continue
                visited[next] = nextPoints
                search(index + 1, next, nextPoints, actions + TurnAction.Meld(c.meld))
                if (best?.finishes == true) return
            }
        }
        search(0, 0, 0, emptyList())
        return best
    }

    /** Exact cover of the draft hand minus one discard. Every returned plan passes the engine validator. */
    fun handPlan(game: Game, actions: List<TurnAction> = emptyList()): TurnPlan? {
        if (game.state.currentPlayer.contract.requiresKonkan) return KonkanAdvisor.handPlan(game, actions)
        if (game.state.phase != TurnPhase.ACTION || game.state.mustDiscardToStart) return null
        val draft = runCatching { game.preview(actions) }.getOrNull() ?: return null
        val cards = draft.currentPlayer.hand
        if (cards.isEmpty() || cards.size > 16 || cards.map { it.id }.distinct().size != cards.size) return null
        return exactFinish(game, actions, cards, MeldSearch(cards))
    }
    private fun exactFinish(game: Game, actions: List<TurnAction>, cards: List<Card>, search: MeldSearch): TurnPlan? {
        for (discardIndex in cards.indices) {
            val rest = search.fullMask xor (1 shl discardIndex)
            val packing = search.best(rest)
            if (packing.mask != rest) continue
            val newActions = packing.indices.map { TurnAction.Meld(search.candidates[it].meld) }
            val proposal = TurnPlan(actions + newActions, cards[discardIndex].id, true)
            if (runCatching { game.preview(proposal) }.isSuccess) return proposal
        }
        return null
    }
    private fun mayExtend(meld: Meld, card: Card): Boolean {
        val rank = card.rank ?: return true
        val suit = card.suit ?: return true
        return when (meld.kind) {
            MeldKind.SET -> meld.slots.size < 4 && meld.slots.all { it.face.rank == rank && it.face.suit != suit }
            MeldKind.RUN -> {
                val start = meld.runStart ?: MeldValidator.resolvedRunStart(meld) ?: return false
                if (meld.slots.firstOrNull()?.face?.suit != suit) false else {
                    val ends = listOf(start - 1, start + meld.slots.size)
                    if (rank == Rank.ACE) 1 in ends || 14 in ends else rank.rawValue in ends
                }
            }
        }
    }
    private fun discardPriority(card: Card, hand: List<Card>): Int = if (card.isJoker) -100 else card.penalty * 3 - connections(card, hand)
    private fun connections(card: Card, hand: List<Card>): Int {
        val rank = card.rank ?: return 0
        var total = 0
        for (other in hand) if (other.id != card.id && !other.isJoker) {
            if (card.rank == other.rank && card.suit != other.suit) total += 14
            if (card.suit == other.suit) {
                val a = rank.rawValue; val b = other.rank!!.rawValue
                val gap = minOf(abs(a - b), abs((if (a == 1) 14 else a) - (if (b == 1) 14 else b)))
                if (gap == 1) total += 12 else if (gap == 2) total += 5
            }
        }
        return total
    }

    private fun easyPlan(game: Game): TurnPlan? {
        val state = game.state
        if (state.phase != TurnPhase.ACTION || state.currentPlayer.hand.isEmpty() || state.currentPlayer.hand.size > 16) return null
        val hand = state.currentPlayer.hand
        val dice = Dice(state)
        if (state.mustDiscardToStart) return carelessThrow(hand, null, dice)?.let { TurnPlan(discardCardID = it.id) }
        val relaxed = SearchStyle(300, true, dice.chance(0.45))
        val melds = MeldSearch.enumerate(hand)
        val found = searchPlan(game, emptyList(), relaxed, melds) ?: searchPlan(game, emptyList(), SearchStyle(throwsAroundPickup = true), melds) ?: return null
        if (found.finishes) return found.plan
        if (!state.currentPlayer.isOpen && state.drawnDiscardID == null && found.plan.actions.isNotEmpty() && dice.chance(0.35)) {
            val card = carelessThrow(hand, null, dice)
            if (card != null) {
                val wait = TurnPlan(discardCardID = card.id)
                if (runCatching { game.preview(wait) }.isSuccess) return wait
            }
        }
        val draft = runCatching { game.preview(found.plan.actions) }.getOrNull() ?: return found.plan
        val card = carelessThrow(draft.currentPlayer.hand, draft.drawnDiscardID, dice) ?: return found.plan
        val careless = TurnPlan(found.plan.actions, card.id)
        return if (runCatching { game.preview(careless) }.isSuccess) careless else found.plan
    }
    private fun carelessThrow(cards: List<Card>, pickup: Int?, dice: Dice): Card? {
        val throwable = cards.filter { it.id != pickup }
        val naturals = throwable.filterNot { it.isJoker }
        val ranked = (naturals.ifEmpty { throwable }).sortedWith(compareByDescending<Card> { discardPriority(it, cards) }.thenBy { it.id })
        if (ranked.isEmpty()) return null
        if (ranked.size > 3 && dice.chance(0.25)) {
            val end = maxOf(4, ranked.size * 2 / 3)
            return ranked[3 + dice.index(end - 3)]
        }
        return ranked[dice.index(minOf(3, ranked.size))]
    }
    private fun laysInNewMeld(id: Int, plan: TurnPlan): Boolean {
        val laid = mutableSetOf<UUID>()
        for (action in plan.actions) when (action) {
            is TurnAction.Meld -> { laid += action.meld.id; if (action.meld.cards.any { it.id == id }) return true }
            is TurnAction.Add -> if (id in action.cardIDs && action.to in laid) return true
            is TurnAction.Swap -> Unit
        }
        return false
    }
    private class Dice(state: GameState, salt: Long = 0) {
        private var seed: Long
        init {
            var hash = 0xCBF29CE484222325UL.toLong()
            fun mix(value: Int) { hash = (hash xor value.toLong()) * 0x00000100000001B3L }
            mix(state.turnNumber); mix(state.currentPlayerIndex)
            state.currentPlayer.hand.map { it.id }.sorted().forEach { mix(it) }
            mix(state.drawnDiscardID ?: -1)
            seed = hash xor salt
        }
        private fun next(): Long {
            seed += 0x9E3779B97F4A7C15UL.toLong()
            var z = seed
            z = (z xor (z ushr 30)) * 0xBF58476D1CE4E5B9UL.toLong()
            z = (z xor (z ushr 27)) * 0x94D049BB133111EBUL.toLong()
            return z xor (z ushr 31)
        }
        fun chance(probability: Double): Boolean = (next() ushr 11).toDouble() / 9007199254740992.0 < probability
        fun index(count: Int): Int = java.lang.Long.remainderUnsigned(next(), count.coerceAtLeast(1).toLong()).toInt()
    }

    private fun veryHardPlan(game: Game): TurnPlan? {
        val state = game.state
        if (state.phase != TurnPhase.ACTION) return null
        val hand = state.currentPlayer.hand
        if (hand.isEmpty() || hand.size > 16) return null
        val read = PublicRead(state)
        if (state.mustDiscardToStart) return safestThrow(hand, state.table, null, state.currentPlayer.isOpen, read)?.let { TurnPlan(discardCardID = it.id) }
        val cover = MeldSearch(hand)
        val sharp = SearchStyle(throwsAroundPickup = true, structure = read)
        var best = searchPlan(game, emptyList(), sharp, cover.candidates)
        if (state.currentPlayer.isOpen) for (swap in jokerSwaps(game)) {
            val candidate = searchPlan(game, listOf(swap), sharp) ?: continue
            if (candidate.value > (best?.value ?: Int.MIN_VALUE)) best = candidate
        }
        val handPossible = !state.currentPlayer.hasLaidCards && hand.size == 15
        best?.let { found -> if (found.finishes) {
            if (!handPossible) return found.plan
            if (found.plan.actions.all { it is TurnAction.Meld }) {
                val declared = found.plan.copy(declaresHand = true)
                return if (runCatching { game.preview(declared) }.isSuccess) declared else found.plan
            }
        } }
        val union = cover.candidates.fold(0) { mask, candidate -> mask or candidate.mask }
        if (Integer.bitCount(union) >= hand.size - 1) coveringFinish(game, hand, cover)?.let { return it }
        val found = best ?: return null
        if (found.finishes) return found.plan
        val draft = runCatching { game.preview(found.plan.actions) }.getOrNull() ?: return found.plan
        val card = safestThrow(draft.currentPlayer.hand, draft.table, draft.drawnDiscardID, draft.currentPlayer.isOpen, read) ?: return found.plan
        if (card.id == found.plan.discardCardID) return found.plan
        val safe = found.plan.copy(discardCardID = card.id)
        return if (runCatching { game.preview(safe) }.isSuccess) safe else found.plan
    }
    private fun coveringFinish(game: Game, cards: List<Card>, search: MeldSearch): TurnPlan? {
        val whole = search.best(search.fullMask)
        val covered = Integer.bitCount(whole.mask)
        if (covered < cards.size - 1) return null
        if (covered == cards.size - 1) {
            val left = Integer.numberOfTrailingZeros(search.fullMask xor whole.mask)
            val finish = TurnPlan(whole.indices.map { TurnAction.Meld(search.candidates[it].meld) }, cards[left].id, true)
            if (runCatching { game.preview(finish) }.isSuccess) return finish
        }
        return exactFinish(game, emptyList(), cards, search)
    }
    private fun safestThrow(cards: List<Card>, table: List<Meld>, pickup: Int?, isOpen: Boolean, read: PublicRead): Card? {
        data class Rated(val card: Card, val risk: Int, val priority: Int)
        fun feeds(card: Card): Boolean = card.face != null && table.any { meld ->
            meld.slots.any { it.card.isJoker && it.face == card.face } || mayExtend(meld, card) && runCatching { MeldValidator.extending(meld, listOf(card)) }.isSuccess
        }
        return cards.filter { it.id != pickup }.map { card ->
            val hold = connections(card, cards) - read.deadConnections(card, cards)
            val priority = (if (isOpen) 3 * card.penalty else -card.penalty) - hold - 2 * read.interest(card, table)
            Rated(card, if (card.isJoker) 2 else if (feeds(card)) 1 else 0, if (card.isJoker) 0 else priority)
        }.minWithOrNull(compareBy<Rated> { it.risk }.thenByDescending { it.priority }.thenBy { it.card.id })?.card
    }

    /** Counts only visible cards; unseen copies are treated uniformly, never by stock order. */
    private class PublicRead(state: GameState) {
        private val nextPlayer = (state.currentPlayerIndex + 1) % state.players.size
        private val unseen = IntArray(52) { 2 }
        private var jokers = 2
        init {
            val visible = state.currentPlayer.hand + state.discard + (state.table + state.finishedMelds).flatMap { it.cards }
            for (card in visible) {
                val face = card.face
                if (face != null) unseen[slot(face)] = (unseen[slot(face)] - 1).coerceAtLeast(0) else jokers = (jokers - 1).coerceAtLeast(0)
            }
        }
        private fun slot(face: CardFace) = face.suit.ordinal * 13 + face.rank.rawValue - 1
        private fun live(rank: Rank, suit: Suit) = unseen[slot(CardFace(rank, suit))]
        private fun live(position: Int, suit: Suit) = if (position in 1..14) live(Rank.fromValue(if (position == 14) 1 else position), suit) else 0
        fun link(a: CardFace, b: CardFace): Int {
            if (a.rank == b.rank) return if (a.suit == b.suit) 0 else 2 + 2 * Suit.entries.filter { it != a.suit && it != b.suit }.sumOf { live(a.rank, it) }
            if (a.suit != b.suit) return 0
            val span = span(a.rank, b.rank) ?: return 0
            return if (span.second == 1) 2 + 2 * (live(span.first - 1, a.suit) + live(span.first + 2, a.suit)) else 1 + 2 * live(span.first + 1, a.suit)
        }
        fun keepValue(card: Card, cards: List<Card>): Int {
            val face = card.face ?: return 24
            return cards.filter { it.id != card.id }.sumOf { other -> other.face?.let { link(face, it) } ?: 0 }
        }
        fun expectedKeepValue(cards: List<Card>): Int {
            var total = jokers * 24; var count = jokers
            for (suit in Suit.entries) for (rank in Rank.entries) {
                val copies = live(rank, suit)
                if (copies == 0) continue
                val face = CardFace(rank, suit)
                total += copies * cards.sumOf { other -> other.face?.let { link(face, it) } ?: 0 }; count += copies
            }
            return if (count == 0) 0 else total / count
        }
        fun deadConnections(card: Card, cards: List<Card>): Int {
            val face = card.face ?: return 0
            var dead = 0
            for (other in cards) if (other.id != card.id) {
                val otherFace = other.face ?: continue
                if (face.rank == otherFace.rank) {
                    val completers = Suit.entries.filter { it != face.suit && it != otherFace.suit }.sumOf { live(face.rank, it) }
                    if (face.suit != otherFace.suit && completers == 0) dead += 10
                } else if (face.suit == otherFace.suit) {
                    val span = span(face.rank, otherFace.rank) ?: continue
                    if (span.second == 1 && live(span.first - 1, face.suit) + live(span.first + 2, face.suit) == 0) dead += 8
                    if (span.second == 2 && live(span.first + 1, face.suit) == 0) dead += 4
                }
            }
            return dead
        }
        fun interest(card: Card, table: List<Meld>): Int {
            val face = card.face ?: return 0
            return table.filter { it.ownerIndex == nextPlayer }.flatMap { it.slots }.count {
                it.face.rank == face.rank || it.face.suit == face.suit && span(it.face.rank, face.rank)?.second == 1
            }.coerceAtMost(2)
        }
        private fun span(a: Rank, b: Rank): Pair<Int, Int>? {
            var best: Pair<Int, Int>? = null
            for (x in if (a == Rank.ACE) listOf(1, 14) else listOf(a.rawValue))
                for (y in if (b == Rank.ACE) listOf(1, 14) else listOf(b.rawValue)) {
                    val gap = abs(x - y)
                    if (gap in 1..2 && gap < (best?.second ?: 3)) best = minOf(x, y) to gap
                }
            return best
        }
    }
    private class HandShape(cards: List<Card>, read: PublicRead) {
        private val spots = cards.mapIndexed { index, card -> card.id to index }.toMap()
        private val links = cards.map { a -> cards.map { b -> if (a.id != b.id && a.face != null && b.face != null) read.link(a.face!!, b.face!!) else 0 } }
        fun score(kept: List<Card>): Int {
            val indices = kept.mapNotNull { spots[it.id] }
            var total = kept.count { it.isJoker } * 8
            for (i in indices.indices) for (j in i + 1 until indices.size) total += links[indices[i]][indices[j]]
            return total
        }
    }
}
