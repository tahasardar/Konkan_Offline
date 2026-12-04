package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test
import java.util.UUID

internal fun c(rank: Rank, suit: Suit, id: Int) = Card(id, rank, suit)
internal fun face(rank: Rank, suit: Suit, blue: Boolean = false): Card =
    c(rank, suit, (if (blue) 52 else 0) + suit.ordinal * 13 + rank.rawValue - 1)
internal fun meld(cards: List<Card>, kind: MeldKind = MeldKind.RUN): Meld =
    requireNotNull(MeldValidator.options(cards).firstOrNull { it.kind == kind }) { "Fixture is not a valid $kind: $cards" }
internal fun fails(code: GameErrorCode? = null, block: () -> Unit): GameException {
    try { block() } catch (error: GameException) {
        if (code != null) assertEquals(code, error.code)
        return error
    }
    throw AssertionError("Expected a rejected rule operation")
}
internal fun position(hand: List<Card>, open: Boolean = false, laid: Boolean = open,
                      table: List<Meld> = emptyList(), stock: List<Card> = emptyList(),
                      discard: List<Card> = emptyList(), phase: TurnPhase = TurnPhase.ACTION,
                      opponent: List<Card> = listOf(c(Rank.KING, Suit.DIAMONDS, 100)), opponentOpen: Boolean = false,
                      initialDiscard: Boolean = false, archived: List<Meld> = emptyList()): Game =
    Game(GameState(players = listOf(Player(0, "You", hand, open, laid), Player(1, "Computer", opponent, opponentOpen, opponentOpen)),
        table = table, stock = stock, discard = discard, phase = phase, mustDiscardToStart = initialDiscard, finishedMelds = archived))
internal fun allCards(state: GameState): List<Card> = state.players.flatMap { it.hand } + state.stock + state.discard +
    (state.table + state.finishedMelds).flatMap { it.cards }
internal data class Opening(val hand: List<Card>, val melds: List<Meld>, val discard: Card)
internal fun opening51(): Opening {
    val first = listOf(c(Rank.SEVEN, Suit.HEARTS, 1), c(Rank.EIGHT, Suit.HEARTS, 2), c(Rank.NINE, Suit.HEARTS, 3))
    val second = listOf(c(Rank.EIGHT, Suit.CLUBS, 4), c(Rank.NINE, Suit.CLUBS, 5), c(Rank.TEN, Suit.CLUBS, 6))
    val spare = c(Rank.TWO, Suit.SPADES, 7)
    return Opening(first + second + listOf(spare, c(Rank.FOUR, Suit.DIAMONDS, 8)), listOf(meld(first), meld(second)), spare)
}
internal data class FullHand(val hand: List<Card>, val melds: List<Meld>, val discard: Card)
internal fun fullHand(): FullHand {
    val groups = listOf(
        listOf(c(Rank.THREE, Suit.HEARTS, 1), c(Rank.FOUR, Suit.HEARTS, 2), c(Rank.FIVE, Suit.HEARTS, 3), c(Rank.SIX, Suit.HEARTS, 4), c(Rank.SEVEN, Suit.HEARTS, 5)),
        listOf(c(Rank.EIGHT, Suit.CLUBS, 6), c(Rank.NINE, Suit.CLUBS, 7), c(Rank.TEN, Suit.CLUBS, 8)),
        listOf(c(Rank.JACK, Suit.SPADES, 9), c(Rank.QUEEN, Suit.SPADES, 10), c(Rank.KING, Suit.SPADES, 11)),
        listOf(c(Rank.TWO, Suit.HEARTS, 12), c(Rank.TWO, Suit.CLUBS, 13), c(Rank.TWO, Suit.DIAMONDS, 14)))
    val spare = c(Rank.FOUR, Suit.DIAMONDS, 15)
    return FullHand(groups.flatten() + spare, groups.mapIndexed { index, cards -> meld(cards, if (index == 3) MeldKind.SET else MeldKind.RUN) }, spare)
}

class CardMeldTest {
    @Test fun deckContains106DistinctPhysicalCards() {
        val cards = Deck.standard()
        assertEquals(106, cards.size); assertEquals(106, cards.map { it.id }.toSet().size)
        assertEquals(2, cards.count { it.isJoker })
    }
    @Test fun eachFaceHasOneRedAndOneBlueCopy() {
        val cards = Deck.standard()
        for (suit in Suit.entries) for (rank in Rank.entries) {
            val pair = cards.filter { it.rank == rank && it.suit == suit }
            assertEquals(2, pair.size); assertEquals(setOf(DeckColor.RED, DeckColor.BLUE), pair.map { it.deckColor }.toSet())
            assertNotEquals(pair[0], pair[1]); assertEquals(pair[0].face, pair[1].face)
        }
    }
    @Test fun eachColorHas52NaturalsAndOneJoker() {
        for (color in DeckColor.entries) {
            val pack = Deck.standard().filter { it.deckColor == color }
            assertEquals(53, pack.size); assertEquals(1, pack.count { it.isJoker })
            for (suit in Suit.entries) assertEquals(Rank.entries.toSet(), pack.filter { it.suit == suit }.map { it.rank }.toSet())
        }
        assertEquals(DeckColor.RED, Card.joker(104).deckColor); assertEquals(DeckColor.BLUE, Card.joker(105).deckColor)
    }
    @Test fun deckColorIsIndependentOfSuitInk() {
        assertFalse(face(Rank.ACE, Suit.SPADES).suit!!.isRed)
        assertEquals(DeckColor.RED, face(Rank.ACE, Suit.SPADES).deckColor)
        assertTrue(face(Rank.ACE, Suit.HEARTS, true).suit!!.isRed)
        assertEquals(DeckColor.BLUE, face(Rank.ACE, Suit.HEARTS, true).deckColor)
    }
    @Test fun aceAlwaysCounts10AndJokerLeftInHandCounts2() {
        assertEquals(10, Rank.ACE.points); assertEquals(10, face(Rank.ACE, Suit.HEARTS).penalty)
        assertEquals(2, Card.joker(104).penalty)
        assertEquals(756, Deck.standard().sumOf { it.penalty })
    }
    @Test fun seededShuffleIsRepeatableAndConservesCatalog() {
        assertEquals(Deck.shuffled(42), Deck.shuffled(42)); assertNotEquals(Deck.shuffled(42), Deck.shuffled(43))
        assertEquals(Deck.standard().toSet(), Deck.shuffled(42).toSet())
    }
    @Test fun naturalCardRequiresBothRankAndSuit() {
        assertThrows(IllegalArgumentException::class.java) { Card(1, Rank.ACE, null) }
        assertThrows(IllegalArgumentException::class.java) { Card(1, null, Suit.HEARTS) }
    }
    @Test fun threeAndFourCardSetsRequireDifferentSuits() {
        val cards = Suit.entries.mapIndexed { i, suit -> c(Rank.SEVEN, suit, i) }
        assertEquals(21, meld(cards.take(3), MeldKind.SET).points)
        assertEquals(28, meld(cards, MeldKind.SET).points)
        assertTrue(MeldValidator.options(cards.take(2)).isEmpty())
    }
    @Test fun setsRejectDuplicateSuitsEvenAcrossDeckColors() {
        val cards = listOf(face(Rank.SEVEN, Suit.HEARTS), face(Rank.SEVEN, Suit.HEARTS, true), face(Rank.SEVEN, Suit.CLUBS))
        assertTrue(MeldValidator.options(cards).isEmpty())
        assertTrue(MeldValidator.options(Suit.entries.map { face(Rank.SEVEN, it) } + face(Rank.SEVEN, Suit.HEARTS, true)).isEmpty())
    }
    @Test fun runsRequireOneSuitAndConsecutiveRanks() {
        val good = listOf(face(Rank.FIVE, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS), face(Rank.SEVEN, Suit.HEARTS))
        assertEquals(18, meld(good).points)
        assertTrue(MeldValidator.options(good.take(2) + face(Rank.SEVEN, Suit.CLUBS)).isEmpty())
        assertTrue(MeldValidator.options(good.take(2) + face(Rank.EIGHT, Suit.HEARTS)).isEmpty())
    }
    @Test fun duplicateRanksCannotOccurInsideARun() {
        assertTrue(MeldValidator.options(listOf(face(Rank.FIVE, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS, true))).isEmpty())
    }
    @Test fun aceCanBeLowOrHighButNeverWraps() {
        assertEquals(15, meld(listOf(face(Rank.ACE, Suit.HEARTS), face(Rank.TWO, Suit.HEARTS), face(Rank.THREE, Suit.HEARTS))).points)
        assertEquals(30, meld(listOf(face(Rank.QUEEN, Suit.HEARTS), face(Rank.KING, Suit.HEARTS), face(Rank.ACE, Suit.HEARTS))).points)
        assertTrue(MeldValidator.options(listOf(face(Rank.KING, Suit.HEARTS), face(Rank.ACE, Suit.HEARTS), face(Rank.TWO, Suit.HEARTS))).isEmpty())
    }
    @Test fun aceSetCounts30() { assertEquals(30, meld(listOf(face(Rank.ACE, Suit.HEARTS), face(Rank.ACE, Suit.CLUBS), face(Rank.ACE, Suit.SPADES)), MeldKind.SET).points) }
    @Test fun jokersHaveExplicitRepresentedFacesAndValues() {
        val joker = Card.joker(104)
        val options = MeldValidator.options(listOf(face(Rank.TWO, Suit.HEARTS), face(Rank.THREE, Suit.HEARTS), joker))
        assertTrue(options.any { it.points == 15 && it.slots.any { s -> s.card == joker && s.face.rank == Rank.ACE } })
        assertTrue(options.any { it.points == 9 && it.slots.any { s -> s.card == joker && s.face.rank == Rank.FOUR } })
    }
    @Test fun jokersCannotForgeANaturalCardsFace() {
        val cards = listOf(face(Rank.TWO, Suit.HEARTS), face(Rank.THREE, Suit.CLUBS), Card.joker(104))
        val forged = Meld(kind = MeldKind.RUN, slots = listOf(MeldSlot(cards[0], CardFace(Rank.TWO, Suit.HEARTS)), MeldSlot(cards[1], CardFace(Rank.THREE, Suit.HEARTS)), MeldSlot(cards[2], CardFace(Rank.FOUR, Suit.HEARTS))))
        fails(GameErrorCode.INVALID_MELD) { MeldValidator.validate(forged) }
    }
    @Test fun samePhysicalCardCannotAppearTwice() {
        val card = face(Rank.SEVEN, Suit.HEARTS)
        assertTrue(MeldValidator.options(listOf(card, card, Card.joker(104))).isEmpty())
    }
    @Test fun allJokerOrThreeJokerMeldsAreRejected() {
        assertTrue(MeldValidator.options(listOf(Card.joker(104), Card.joker(105), Card.joker(106))).isEmpty())
        assertTrue(MeldValidator.options(listOf(face(Rank.KING, Suit.HEARTS), Card.joker(104), Card.joker(105), Card.joker(106))).isEmpty())
    }
    @Test fun thirteenCardRunKeepsBothAceOrientations() {
        val options = MeldValidator.options(Rank.entries.map { face(it, Suit.HEARTS) }).filter { it.kind == MeldKind.RUN }
        assertEquals(setOf(1, 2), options.map { it.runStart }.toSet())
        assertTrue(options.all { it.points == 94 })
        options.forEach { MeldValidator.validate(it) }
    }
    @Test fun fourteenCardRunHasDistinctPhysicalAcesAtTheEnds() {
        val cards = Deck.standard().filter { it.suit == Suit.HEARTS && (it.deckColor == DeckColor.RED || it.rank == Rank.ACE) }
        val options = MeldValidator.options(cards)
        assertFalse(options.isEmpty())
        for (run in options) { assertEquals(104, run.points); assertEquals(Rank.ACE, run.slots.first().face.rank); assertEquals(Rank.ACE, run.slots.last().face.rank); assertNotEquals(run.cards.first().id, run.cards.last().id); MeldValidator.validate(run) }
    }
    @Test fun duplicateNonAceInFourteenCardRunIsInvalid() {
        assertTrue(MeldValidator.options(Rank.entries.map { face(it, Suit.HEARTS) } + face(Rank.TWO, Suit.HEARTS, true)).isEmpty())
    }
    @Test fun invalidOrientationMetadataDoesNotOverflowOrInflatePoints() {
        val cards = listOf(face(Rank.ACE, Suit.HEARTS), face(Rank.TWO, Suit.HEARTS), face(Rank.THREE, Suit.HEARTS))
        for (start in listOf(12, 0, -1, Int.MIN_VALUE, Int.MAX_VALUE)) {
            val forged = Meld(kind = MeldKind.RUN, slots = cards.map { MeldSlot(it, it.face!!) }, runStart = start)
            fails(GameErrorCode.INVALID_MELD) { MeldValidator.validate(forged) }; assertEquals(0, forged.points)
        }
    }
    @Test fun addingCannotMoveAJokerToADifferentPosition() {
        val joker = Card.joker(104)
        val run = Meld(kind = MeldKind.RUN, slots = listOf(MeldSlot(face(Rank.FIVE, Suit.HEARTS), CardFace(Rank.FIVE, Suit.HEARTS)), MeldSlot(joker, CardFace(Rank.SIX, Suit.HEARTS)), MeldSlot(face(Rank.SEVEN, Suit.HEARTS), CardFace(Rank.SEVEN, Suit.HEARTS))))
        fails { MeldValidator.extending(run, listOf(face(Rank.SIX, Suit.HEARTS))) }
        val extended = MeldValidator.extending(run, listOf(face(Rank.EIGHT, Suit.HEARTS)))
        assertEquals(Rank.SIX, extended.slots.first { it.card == joker }.face.rank)
    }
    @Test fun extendingPreservesIdentityAndOwner() {
        val run = meld(listOf(face(Rank.FIVE, Suit.HEARTS), face(Rank.SIX, Suit.HEARTS), face(Rank.SEVEN, Suit.HEARTS))).copy(ownerIndex = 1)
        val extended = MeldValidator.extending(run, listOf(face(Rank.FOUR, Suit.HEARTS), face(Rank.EIGHT, Suit.HEARTS)))
        assertEquals(run.id, extended.id); assertEquals(1, extended.ownerIndex); assertEquals(5, extended.cards.size)
    }
}
