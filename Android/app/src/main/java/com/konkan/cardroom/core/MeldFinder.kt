package com.konkan.cardroom.core

data class MeldAnalysis(val melds: List<Meld>, val unmatched: List<Card>) { val points: Int get() = melds.sumOf { it.points } }
/** Kotlin ranges are inclusive: `first..last`, not Swift's end-exclusive ranges. */
data class AdjacentMeld(val meld: Meld, val range: IntRange)
data class AdjacentMeldAnalysis(val blocks: List<AdjacentMeld>) {
    val melds: List<Meld> get() = blocks.map { it.meld }
    val points: Int get() = blocks.sumOf { it.meld.points }
}

object MeldFinder {
    fun analyze(cards: List<Card>): MeldAnalysis {
        if (cards.size > 16 || cards.map { it.id }.distinct().size != cards.size) return MeldAnalysis(emptyList(), cards)
        val search = MeldSearch(cards)
        val packing = search.best(search.fullMask)
        return MeldAnalysis(packing.indices.map { search.candidates[it].meld }, cards.filterIndexed { index, _ -> packing.mask and (1 shl index) == 0 })
    }

    /** Reads only contiguous blocks, with ascending/descending runs held in sequence. */
    fun analyzeAdjacent(ordered: List<Card>, locked: List<IntRange> = emptyList()): AdjacentMeldAnalysis {
        if (ordered.map { it.id }.distinct().size != ordered.size) return AdjacentMeldAnalysis(emptyList())
        val heldGroups = locked.filterNot { it.isEmpty() }
        data class Best(val covered: Int = 0, val points: Int = 0, val blocks: List<AdjacentMeld> = emptyList())
        fun respects(range: IntRange): Boolean {
            var held = 0
            for (group in heldGroups) if (group.first <= range.last && range.first <= group.last) {
                if (range.first > group.first || range.last < group.last) return false
                held++
            }
            return held <= 1
        }
        val closesLeft = ordered.indices.filter { position ->
            ordered[position].isJoker && (position - 2 downTo maxOf(0, position - 13)).any { start ->
                val range = start..position
                respects(range) && heldMeld(ordered.subList(start, position + 1)) != null
            }
        }.toSet()
        val best = mutableListOf(Best())
        for (end in 1..ordered.size) {
            var choice = best[end - 1]
            for (start in end - 3 downTo maxOf(0, end - 14)) {
                val range = start until end
                if (!respects(range)) continue
                if (start in closesLeft && heldGroups.none { it.first == start && it.last < end }) continue
                val block = ordered.subList(start, end)
                if (!couldFormMeld(block)) continue
                val meld = heldMeld(block) ?: continue
                val previous = best[start]
                val covered = previous.covered + block.size
                val points = previous.points + meld.points
                val count = previous.blocks.size + 1
                if (points > choice.points || points == choice.points && (covered > choice.covered || covered == choice.covered && count < choice.blocks.size)) {
                    choice = Best(covered, points, previous.blocks + AdjacentMeld(meld, range))
                }
            }
            best += choice
        }
        return AdjacentMeldAnalysis(best.last().blocks)
    }

    internal fun heldMeld(block: List<Card>): Meld? {
        if (!couldFormMeld(block)) return null
        val readings = MeldValidator.options(block).filter { it.kind == MeldKind.SET }.toMutableList()
        runInSequence(block)?.let { readings += it }
        runInSequence(block.reversed())?.let { readings += it }
        return readings.maxByOrNull { it.points }
    }
    private fun runInSequence(cards: List<Card>): Meld? {
        if (cards.size !in 3..14 || cards.count { it.isJoker } > 2) return null
        val anchor = cards.indexOfFirst { !it.isJoker }
        if (anchor < 0) return null
        val rank = cards[anchor].rank!!; val suit = cards[anchor].suit!!
        if (cards.any { !it.isJoker && it.suit != suit }) return null
        for (value in if (rank == Rank.ACE) listOf(1, 14) else listOf(rank.rawValue)) {
            val start = value - anchor
            if (start < 1 || start + cards.size - 1 > 14) continue
            val slots = cards.mapIndexed { offset, card ->
                val r = Rank.fromValue(if (start + offset == 14) 1 else start + offset)
                if (!card.isJoker && card.rank != r) null else MeldSlot(card, CardFace(r, suit))
            }
            if (slots.any { it == null }) continue
            val meld = Meld(kind = MeldKind.RUN, slots = slots.filterNotNull(), runStart = start)
            if (runCatching { MeldValidator.validate(meld) }.isSuccess) return meld
        }
        return null
    }
    private fun couldFormMeld(cards: List<Card>): Boolean {
        if (cards.size !in 3..14) return false
        val naturals = cards.filterNot { it.isJoker }
        if (naturals.isEmpty() || cards.size - naturals.size > 2) return false
        return cards.size <= 4 && naturals.map { it.rank }.distinct().size == 1 || naturals.map { it.suit }.distinct().size == 1
    }
}

internal data class MeldCandidate(val mask: Int, val meld: Meld, val priority: Int)
internal data class MeldPacking(val indices: List<Int> = emptyList(), val mask: Int = 0, val points: Int = 0)

/** Exact memoized disjoint packing shared by readiness, Hand planning and every difficulty. */
internal class MeldSearch(val cards: List<Card>) {
    val candidates = enumerate(cards)
    private val byIndex = Array(cards.size) { mutableListOf<Int>() }
    private val memo = mutableMapOf<Int, MeldPacking>()
    val fullMask: Int get() = (1 shl cards.size) - 1
    init { candidates.forEachIndexed { index, c -> for (i in cards.indices) if (c.mask and (1 shl i) != 0) byIndex[i] += index } }
    fun best(mask: Int): MeldPacking {
        if (mask == 0) return MeldPacking()
        memo[mask]?.let { return it }
        val first = Integer.numberOfTrailingZeros(mask)
        var result = best(mask and (1 shl first).inv())
        for (index in byIndex[first]) {
            val c = candidates[index]
            if (c.mask and mask != c.mask) continue
            val child = best(mask xor c.mask)
            val option = MeldPacking(child.indices + index, child.mask or c.mask, child.points + c.meld.points)
            if (Integer.bitCount(option.mask) > Integer.bitCount(result.mask) || Integer.bitCount(option.mask) == Integer.bitCount(result.mask) && option.points > result.points) result = option
        }
        memo[mask] = result
        return result
    }

    companion object {
        fun enumerate(cards: List<Card>): List<MeldCandidate> {
            if (cards.isEmpty() || cards.size > 16 || cards.map { it.id }.distinct().size != cards.size) return emptyList()
            val rankBits = cards.map { it.rank?.let { r -> 1 shl (r.rawValue - 1) } ?: 0 }
            val suitBits = cards.map { it.suit?.let { s -> 1 shl s.ordinal } ?: 0 }
            val intervals = Array(15) { mutableListOf<Int>() }
            for (size in 3..14) for (start in 1..(15 - size)) {
                var pattern = 0
                for (p in start until start + size) pattern = pattern or (1 shl ((if (p == 14) 1 else p) - 1))
                if (pattern !in intervals[size]) intervals[size] += pattern
            }
            val results = mutableListOf<MeldCandidate>()
            for (mask in 1 until (1 shl cards.size)) {
                val size = Integer.bitCount(mask)
                if (size !in 3..14) continue
                var remaining = mask; var ranks = 0; var suits = 0; var duplicateRanks = 0; var jokers = 0; var aces = 0
                var repeatsSuit = false; var priority = size * 100
                while (remaining != 0) {
                    val index = Integer.numberOfTrailingZeros(remaining); remaining = remaining and (remaining - 1)
                    priority += cards[index].penalty
                    val rank = rankBits[index]; val suit = suitBits[index]
                    if (rank == 0) { jokers++; continue }
                    duplicateRanks = duplicateRanks or (ranks and rank)
                    repeatsSuit = repeatsSuit || suits and suit != 0
                    ranks = ranks or rank; suits = suits or suit
                    if (rank == 1) aces++
                }
                if (jokers > 2) continue
                val set = size <= 4 && ranks != 0 && ranks and (ranks - 1) == 0 && !repeatsSuit
                val run = suits != 0 && suits and (suits - 1) == 0 && duplicateRanks and 1.inv() == 0 &&
                    (aces <= 1 || size == 14 && aces == 2) && intervals[size].any { ranks and it.inv() == 0 }
                if (!set && !run) continue
                val subset = cards.filterIndexed { index, _ -> mask and (1 shl index) != 0 }
                val meld = MeldValidator.options(subset).firstOrNull() ?: continue
                results += MeldCandidate(mask, meld, priority)
            }
            return results.sortedByDescending { it.priority }
        }
    }
}
