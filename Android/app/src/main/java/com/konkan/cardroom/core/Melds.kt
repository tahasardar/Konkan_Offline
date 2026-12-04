package com.konkan.cardroom.core

import java.util.UUID

enum class MeldKind { RUN, SET }
data class MeldSlot(val card: Card, val face: CardFace)
data class Meld(
    val id: UUID = UUID.randomUUID(), val kind: MeldKind, val slots: List<MeldSlot>,
    val ownerIndex: Int = 0, val runStart: Int? = null
) {
    val cards: List<Card> get() = slots.map { it.card }
    val isComplete: Boolean get() = slots.size >= if (kind == MeldKind.SET) 4 else 14
    val points: Int get() {
        if (kind == MeldKind.SET) return slots.sumOf { it.face.points }
        val start = MeldValidator.resolvedRunStart(this) ?: return 0
        return (start until start + slots.size).sumOf { if (it == 1 || it == 14) 10 else it.coerceAtMost(10) }
    }
    internal fun frozen() = copy(slots = immutable(slots))
}

object MeldValidator {
    fun validate(meld: Meld) {
        rule(meld.slots.size in 3..14, GameErrorCode.INVALID_MELD, "A meld needs 3–14 cards.")
        rule(meld.cards.map { it.id }.distinct().size == meld.slots.size, GameErrorCode.INVALID_MELD, "A physical card cannot appear twice.")
        rule(meld.slots.all { it.card.isJoker || it.card.face == it.face }, GameErrorCode.INVALID_MELD, "Natural cards cannot change rank or suit.")
        val faces = meld.slots.map { it.face }
        when (meld.kind) {
            MeldKind.SET -> rule(faces.size <= 4 && faces.map { it.rank }.distinct().size == 1 && faces.map { it.suit }.distinct().size == faces.size,
                GameErrorCode.INVALID_MELD, "A set needs three or four equal ranks in different suits.")
            MeldKind.RUN -> rule(resolvedRunStart(meld) != null, GameErrorCode.INVALID_MELD,
                "A run needs one suit in sequence. Aces belong only at the ends.")
        }
    }

    internal fun resolvedRunStart(meld: Meld): Int? {
        if (meld.slots.size !in 3..14 || meld.slots.map { it.face.suit }.distinct().size != 1) return null
        val ranks = meld.slots.map { it.face.rank }
        fun expected(start: Int): List<Rank>? = if (start !in 1..14 || ranks.size > 15 - start) null
            else (start until start + ranks.size).map { Rank.fromValue(if (it == 14) 1 else it) }
        meld.runStart?.let { return if (expected(it) == ranks) it else null }
        val starts = 1..(15 - ranks.size)
        starts.firstOrNull { expected(it) == ranks }?.let { return it }
        val counts = ranks.groupingBy { it }.eachCount()
        return starts.firstOrNull { expected(it)?.groupingBy { rank -> rank }?.eachCount() == counts }
    }

    fun normalized(meld: Meld): Meld {
        validate(meld)
        if (meld.kind != MeldKind.RUN) return meld.frozen()
        val start = resolvedRunStart(meld)!!
        val remaining = meld.slots.toMutableList()
        val slots = (start until start + meld.slots.size).map { value ->
            val rank = Rank.fromValue(if (value == 14) 1 else value)
            remaining.removeAt(remaining.indexOfFirst { it.face.rank == rank })
        }
        return meld.copy(slots = immutable(slots), runStart = start)
    }

    fun options(cards: List<Card>): List<Meld> {
        if (cards.size !in 3..14 || cards.map { it.id }.distinct().size != cards.size) return emptyList()
        val naturals = cards.filterNot { it.isJoker }
        val jokers = cards.filter { it.isJoker }.sortedBy { it.id }
        if (naturals.isEmpty() || jokers.size > 2) return emptyList()
        val results = mutableListOf<Meld>()
        val rank = naturals.first().rank!!
        if (cards.size <= 4 && naturals.all { it.rank == rank } && naturals.map { it.suit }.distinct().size == naturals.size) {
            val missing = Suit.entries.filter { suit -> naturals.none { it.suit == suit } }
            for (suits in combinations(missing, jokers.size)) for (wilds in permutations(jokers)) {
                val slots = (naturals.map { MeldSlot(it, it.face!!) } + wilds.zip(suits).map { (card, suit) -> MeldSlot(card, CardFace(rank, suit)) }).sortedBy { it.face.suit.ordinal }
                results += Meld(kind = MeldKind.SET, slots = immutable(slots))
            }
        }
        val suit = naturals.first().suit!!
        if (naturals.all { it.suit == suit }) {
            val naturalCounts = naturals.groupingBy { it.rank!! }.eachCount()
            for (start in 1..(15 - cards.size)) {
                val ranks = (start until start + cards.size).map { Rank.fromValue(if (it == 14) 1 else it) }
                val needed = ranks.groupingBy { it }.eachCount()
                if (naturalCounts.any { (r, count) -> count > (needed[r] ?: 0) }) continue
                fun assign(position: Int, remaining: List<Card>, slots: List<MeldSlot>) {
                    if (position == ranks.size) {
                        if (remaining.isEmpty()) results += Meld(kind = MeldKind.RUN, slots = immutable(slots), runStart = start)
                        return
                    }
                    val r = ranks[position]
                    for ((index, card) in remaining.withIndex()) if (card.isJoker || card.rank == r) {
                        val rest = remaining.toMutableList().apply { removeAt(index) }
                        assign(position + 1, rest, slots + MeldSlot(card, CardFace(r, suit)))
                    }
                }
                assign(0, cards, emptyList())
            }
        }
        return results.distinctBy { m -> "${m.kind}:${m.runStart}:" + m.slots.joinToString { "${it.card.id}:${it.face.rank}:${it.face.suit}" } }.sortedByDescending { it.points }
    }

    fun extending(meld: Meld, cards: List<Card>): Meld {
        val base = normalized(meld)
        rule(cards.isNotEmpty(), GameErrorCode.INVALID_MELD, "Choose at least one card to add.")
        val found = options(base.cards + cards).firstOrNull { candidate ->
            candidate.kind == base.kind && base.slots.withIndex().all { (oldIndex, old) ->
                val newIndex = candidate.slots.indexOfFirst { it.card.id == old.card.id && it.face == old.face }
                newIndex >= 0 && (base.kind != MeldKind.RUN || base.runStart!! + oldIndex == candidate.runStart!! + newIndex)
            }
        } ?: fail(GameErrorCode.INVALID_MELD, "These cards cannot extend this meld without changing its existing positions.")
        return found.copy(id = base.id, ownerIndex = base.ownerIndex).frozen()
    }

    private fun <T> combinations(values: List<T>, count: Int): List<List<T>> {
        if (count == 0) return listOf(emptyList())
        if (values.size < count) return emptyList()
        if (values.size == count) return listOf(values)
        return combinations(values.drop(1), count - 1).map { listOf(values.first()) + it } + combinations(values.drop(1), count)
    }
    private fun <T> permutations(values: List<T>): List<List<T>> = if (values.isEmpty()) listOf(emptyList()) else values.indices.flatMap { index ->
        val rest = values.toMutableList().apply { removeAt(index) }
        permutations(rest).map { listOf(values[index]) + it }
    }
}
