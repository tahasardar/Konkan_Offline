package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class AdjacentReadyTest {
    private val red = Card.joker(104)
    private val blue = Card.joker(105)
    @Test fun scatteredSetDoesNotCountButAdjacentSetDoes() {
        val threes = listOf(face(Rank.THREE, Suit.CLUBS), face(Rank.THREE, Suit.DIAMONDS), face(Rank.THREE, Suit.SPADES))
        val scattered = listOf(threes[0], face(Rank.SEVEN, Suit.HEARTS), threes[1], face(Rank.NINE, Suit.SPADES), threes[2])
        assertEquals(0, MeldFinder.analyzeAdjacent(scattered).points)
        val together = listOf(face(Rank.SEVEN, Suit.HEARTS)) + threes + face(Rank.NINE, Suit.SPADES)
        val analysis = MeldFinder.analyzeAdjacent(together)
        assertEquals(9, analysis.points); assertEquals(listOf(1..3), analysis.blocks.map { it.range })
    }
    @Test fun screenshotOneCountsOnlyArrangedQueenKingJoker() {
        val hand = listOf(face(Rank.QUEEN, Suit.HEARTS), face(Rank.KING, Suit.HEARTS), red, face(Rank.TWO, Suit.CLUBS), face(Rank.SEVEN, Suit.CLUBS),
            face(Rank.NINE, Suit.CLUBS), face(Rank.QUEEN, Suit.SPADES), face(Rank.SIX, Suit.DIAMONDS), face(Rank.EIGHT, Suit.DIAMONDS),
            face(Rank.NINE, Suit.SPADES), face(Rank.ACE, Suit.HEARTS), face(Rank.THREE, Suit.SPADES), face(Rank.FIVE, Suit.HEARTS), blue)
        assertEquals(78, MeldFinder.analyze(hand).points)
        val analysis = MeldFinder.analyzeAdjacent(hand)
        assertEquals(listOf(0..2), analysis.blocks.map { it.range }); assertEquals(30, analysis.points)
    }
    @Test fun screenshotTwoScatteredThreesNeverCount() {
        val hand = listOf(face(Rank.ACE, Suit.CLUBS), face(Rank.THREE, Suit.CLUBS), face(Rank.TEN, Suit.CLUBS), face(Rank.KING, Suit.CLUBS), face(Rank.THREE, Suit.DIAMONDS),
            face(Rank.FOUR, Suit.DIAMONDS), face(Rank.SIX, Suit.DIAMONDS), face(Rank.THREE, Suit.SPADES), face(Rank.ACE, Suit.HEARTS), face(Rank.TWO, Suit.HEARTS),
            face(Rank.EIGHT, Suit.HEARTS), face(Rank.QUEEN, Suit.HEARTS), face(Rank.KING, Suit.HEARTS), red)
        val analysis = MeldFinder.analyzeAdjacent(hand)
        assertEquals(listOf(11..13), analysis.blocks.map { it.range }); assertEquals(30, analysis.points)
    }
    @Test fun runsCountOnlyInAscendingOrDescendingHeldOrder() {
        fun points(vararg ranks: Rank) = MeldFinder.analyzeAdjacent(ranks.map { face(it, Suit.CLUBS) }).points
        assertEquals(0, points(Rank.TWO, Rank.ACE, Rank.THREE))
        assertEquals(15, points(Rank.ACE, Rank.TWO, Rank.THREE)); assertEquals(15, points(Rank.THREE, Rank.TWO, Rank.ACE))
        assertEquals(0, points(Rank.KING, Rank.ACE, Rank.QUEEN)); assertEquals(30, points(Rank.QUEEN, Rank.KING, Rank.ACE))
        assertEquals(0, points(Rank.KING, Rank.ACE, Rank.TWO))
    }
    @Test fun jokerRepresentsItsHeldPositionRatherThanChoosingArbitraryAceEnd() {
        val two = face(Rank.TWO, Suit.HEARTS); val three = face(Rank.THREE, Suit.HEARTS); val four = face(Rank.FOUR, Suit.HEARTS)
        assertEquals(9, MeldFinder.analyzeAdjacent(listOf(two, three, red)).points)
        assertEquals(9, MeldFinder.analyzeAdjacent(listOf(two, red, four)).points)
        assertEquals(15, MeldFinder.analyzeAdjacent(listOf(red, two, three)).points)
        assertEquals(0, MeldFinder.analyzeAdjacent(listOf(two, face(Rank.FIVE, Suit.CLUBS), red, three)).points)
        assertEquals(30, MeldFinder.analyzeAdjacent(listOf(face(Rank.QUEEN, Suit.CLUBS), face(Rank.QUEEN, Suit.HEARTS), face(Rank.QUEEN, Suit.SPADES))).points)
    }
    @Test fun jokerBetweenTwoGroupsCompletesGroupBeforeIt() {
        val middle = listOf(face(Rank.EIGHT, Suit.DIAMONDS), face(Rank.EIGHT, Suit.SPADES), red, face(Rank.NINE, Suit.CLUBS), face(Rank.NINE, Suit.HEARTS))
        val analysis = MeldFinder.analyzeAdjacent(middle)
        assertEquals(listOf(0..2), analysis.blocks.map { it.range }); assertEquals(24, analysis.points)
        assertEquals(listOf(2..4), MeldFinder.analyzeAdjacent(listOf(middle[0], middle[1], middle[3], middle[4], red)).blocks.map { it.range })
        assertEquals(listOf(1..3), MeldFinder.analyzeAdjacent(listOf(face(Rank.TWO, Suit.CLUBS), red, middle[3], middle[4])).blocks.map { it.range })
        assertEquals(listOf(2..4), MeldFinder.analyzeAdjacent(middle, listOf(2..4)).blocks.map { it.range })
    }
    @Test fun oneLongRunWithMiddleJokerStaysWhole() {
        val cards = listOf(face(Rank.FIVE, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS), red, face(Rank.EIGHT, Suit.HEARTS), face(Rank.NINE, Suit.HEARTS))
        assertEquals(listOf(0..4), MeldFinder.analyzeAdjacent(cards).blocks.map { it.range })
    }
    @Test fun bestAdjacentSplitMaximizesOpeningPointsWithoutDoubleCounting() {
        val hand = listOf(face(Rank.FIVE, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS), face(Rank.SEVEN, Suit.HEARTS), face(Rank.EIGHT, Suit.HEARTS), face(Rank.EIGHT, Suit.CLUBS), face(Rank.EIGHT, Suit.SPADES))
        val analysis = MeldFinder.analyzeAdjacent(hand)
        assertEquals(listOf(0..2, 3..5), analysis.blocks.map { it.range }); assertEquals(42, analysis.points)
        val overlap = listOf(face(Rank.SEVEN, Suit.HEARTS), face(Rank.EIGHT, Suit.HEARTS), face(Rank.NINE, Suit.HEARTS), face(Rank.NINE, Suit.CLUBS), face(Rank.NINE, Suit.SPADES))
        assertEquals(27, MeldFinder.analyzeAdjacent(overlap).points)
        val ace = listOf(face(Rank.QUEEN, Suit.HEARTS), face(Rank.KING, Suit.HEARTS), face(Rank.ACE, Suit.HEARTS), face(Rank.TWO, Suit.HEARTS), face(Rank.THREE, Suit.HEARTS), face(Rank.FOUR, Suit.HEARTS))
        assertEquals(39, MeldFinder.analyzeAdjacent(ace).points)
    }
    @Test fun legalLockedGroupIsNeverCutOrJoinedWithAnotherGroup() {
        val hand = listOf(face(Rank.SEVEN, Suit.HEARTS), face(Rank.EIGHT, Suit.HEARTS), face(Rank.NINE, Suit.HEARTS), face(Rank.NINE, Suit.CLUBS), face(Rank.NINE, Suit.SPADES))
        assertEquals(listOf(0..2), MeldFinder.analyzeAdjacent(hand, listOf(0..2)).blocks.map { it.range })
        val six = (5..10).map { face(Rank.fromValue(it), Suit.HEARTS) }
        assertEquals(listOf(0..5), MeldFinder.analyzeAdjacent(six, listOf(0..5)).blocks.map { it.range })
        assertEquals(listOf(0..2, 3..5), MeldFinder.analyzeAdjacent(six, listOf(0..2, 3..5)).blocks.map { it.range })
    }
    @Test fun legalGroupedRunCanGrowAtBothEnds() {
        val hand = listOf(face(Rank.SEVEN, Suit.SPADES), face(Rank.EIGHT, Suit.SPADES), face(Rank.NINE, Suit.SPADES), face(Rank.TEN, Suit.SPADES), face(Rank.JACK, Suit.SPADES), red, face(Rank.KING, Suit.DIAMONDS), face(Rank.KING, Suit.CLUBS))
        val analysis = MeldFinder.analyzeAdjacent(hand, listOf(0..3, 5..7))
        assertEquals(listOf(0..4, 5..7), analysis.blocks.map { it.range }); assertEquals(74, analysis.points)
        val six = (5..10).map { face(Rank.fromValue(it), Suit.HEARTS) }
        assertEquals(listOf(0..5), MeldFinder.analyzeAdjacent(six, listOf(1..3)).blocks.map { it.range })
    }
    @Test fun partialManualPairDoesNotPreventThreeAdjacentJacks() {
        val hand = listOf(face(Rank.JACK, Suit.DIAMONDS), face(Rank.JACK, Suit.CLUBS), face(Rank.JACK, Suit.HEARTS), face(Rank.TEN, Suit.CLUBS), face(Rank.FIVE, Suit.DIAMONDS), face(Rank.SIX, Suit.DIAMONDS), face(Rank.SEVEN, Suit.DIAMONDS))
        val analysis = MeldFinder.analyzeAdjacent(hand)
        assertEquals(listOf(0..2, 4..6), analysis.blocks.map { it.range }); assertEquals(48, analysis.points)
    }
    @Test fun adjacentBlocksLongRunsEmptyAndDuplicateInputsAreSafe() {
        val hand = listOf(face(Rank.QUEEN, Suit.HEARTS), face(Rank.KING, Suit.HEARTS), face(Rank.ACE, Suit.HEARTS), face(Rank.NINE, Suit.CLUBS), face(Rank.NINE, Suit.SPADES), face(Rank.NINE, Suit.DIAMONDS))
        assertEquals(57, MeldFinder.analyzeAdjacent(hand).points)
        assertEquals(listOf(0..12), MeldFinder.analyzeAdjacent(Rank.entries.map { face(it, Suit.SPADES) }).blocks.map { it.range })
        assertEquals(0, MeldFinder.analyzeAdjacent(emptyList()).points)
        assertTrue(MeldFinder.analyzeAdjacent(listOf(hand[0], hand[0], hand[1])).blocks.isEmpty())
    }
}
