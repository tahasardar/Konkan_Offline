package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class HandJokerTest {
    private fun runWithJoker(): Meld = Meld(kind = MeldKind.RUN, slots = listOf(
        MeldSlot(c(Rank.FIVE, Suit.HEARTS, 1), CardFace(Rank.FIVE, Suit.HEARTS)),
        MeldSlot(Card.joker(104), CardFace(Rank.SIX, Suit.HEARTS)),
        MeldSlot(c(Rank.SEVEN, Suit.HEARTS, 3), CardFace(Rank.SEVEN, Suit.HEARTS))), ownerIndex = 1)
    private fun setWithJoker(): Meld = Meld(kind = MeldKind.SET, slots = listOf(
        MeldSlot(c(Rank.NINE, Suit.HEARTS, 1), CardFace(Rank.NINE, Suit.HEARTS)),
        MeldSlot(Card.joker(104), CardFace(Rank.NINE, Suit.CLUBS)),
        MeldSlot(c(Rank.NINE, Suit.SPADES, 2), CardFace(Rank.NINE, Suit.SPADES))), ownerIndex = 1)
    @Test fun runJokerMayBeKeptAfterExactReplacement() {
        val table = runWithJoker()
        val game = position(listOf(c(Rank.SIX, Suit.HEARTS, 4), c(Rank.TWO, Suit.DIAMONDS, 5), c(Rank.KING, Suit.CLUBS, 6)), open = true, table = listOf(table))
        game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104)), 5))
        assertEquals(setOf(6, 104), game.state.players[0].hand.map { it.id }.toSet())
        assertEquals(4, game.state.table.first().slots[1].card.id)
    }
    @Test fun setJokerMayBeKeptAfterExactReplacement() {
        val table = setWithJoker()
        val game = position(listOf(c(Rank.NINE, Suit.CLUBS, 4), c(Rank.TWO, Suit.DIAMONDS, 5), c(Rank.KING, Suit.CLUBS, 6)), open = true, table = listOf(table))
        game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104)), 5))
        assertTrue(game.state.players[0].hand.any { it.id == 104 }); assertEquals(3, game.state.table.first().cards.size)
        assertEquals(listOf(5), game.state.discard.map { it.id })
    }
    @Test fun closedPlayerCannotTakeTableJoker() {
        val table = runWithJoker(); val game = position(listOf(c(Rank.SIX, Suit.HEARTS, 4), c(Rank.TWO, Suit.CLUBS, 5)), table = listOf(table))
        fails(GameErrorCode.OPENING_REQUIRED) { game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104)), 5)) }
    }
    @Test fun wrongRankOrSuitCannotReplaceJoker() {
        val table = runWithJoker()
        for (wrong in listOf(c(Rank.SIX, Suit.CLUBS, 4), c(Rank.EIGHT, Suit.HEARTS, 4))) {
            val game = position(listOf(wrong, c(Rank.TWO, Suit.DIAMONDS, 5)), open = true, table = listOf(table)); val before = game.state
            fails(GameErrorCode.INVALID_MELD) { game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104)), 5)) }; assertEquals(before, game.state)
        }
    }
    @Test fun discardPickupCanBeUsedToTakeAJokerAndKeepIt() {
        val table = runWithJoker(); val replacement = c(Rank.SIX, Suit.HEARTS, 4)
        val game = position(listOf(c(Rank.TWO, Suit.DIAMONDS, 5), c(Rank.KING, Suit.CLUBS, 6)), open = true, table = listOf(table), discard = listOf(replacement), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD); game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104)), 5))
        assertTrue(game.state.players[0].hand.any { it.id == 104 })
    }
    @Test fun retrievedJokerCanExtendExistingMeldWithoutANewMeld() {
        val table = runWithJoker(); val other = meld(listOf(c(Rank.NINE, Suit.CLUBS, 10), c(Rank.TEN, Suit.CLUBS, 11), c(Rank.JACK, Suit.CLUBS, 12)))
        val game = position(listOf(c(Rank.SIX, Suit.HEARTS, 4), c(Rank.TWO, Suit.DIAMONDS, 5), c(Rank.THREE, Suit.SPADES, 6)), open = true, table = listOf(table, other))
        game.submit(TurnPlan(listOf(TurnAction.Swap(4, table.id, 104), TurnAction.Add(listOf(104), other.id)), 5))
        assertEquals(4, game.state.table.first { it.id == other.id }.cards.size)
    }
    @Test fun fourthDifferentSuitCompletesSetIncludingItsJoker() {
        val table = setWithJoker(); val game = position(listOf(c(Rank.NINE, Suit.DIAMONDS, 4), c(Rank.TWO, Suit.SPADES, 5)), open = true, table = listOf(table))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(4), table.id)), 5))
        assertTrue(game.state.table.isEmpty()); assertEquals(setOf(1, 2, 4, 104), game.state.discard.dropLast(1).map { it.id }.toSet())
        assertEquals(5, game.state.discard.last().id)
    }
    @Test fun directFourCardSetGoesToDiscardBelowFinalThrow() {
        val queens = Suit.entries.mapIndexed { i, suit -> c(Rank.QUEEN, suit, i) }
        val game = position(queens + listOf(c(Rank.TWO, Suit.HEARTS, 5), c(Rank.THREE, Suit.SPADES, 6)), open = true)
        game.submit(TurnPlan(listOf(TurnAction.Meld(meld(queens, MeldKind.SET))), 5))
        assertTrue(game.state.table.isEmpty()); assertTrue(game.state.finishedMelds.isEmpty())
        assertEquals(queens.map { it.id }.toSet(), game.state.discard.dropLast(1).map { it.id }.toSet()); assertEquals(5, game.state.discard.last().id)
    }
    @Test fun addingFourthCardDiscardsSetButLongRunsStayActive() {
        val queens = Suit.entries.mapIndexed { i, suit -> c(Rank.QUEEN, suit, i) }
        val set = meld(queens.take(3), MeldKind.SET)
        val game = position(listOf(queens[3], c(Rank.TWO, Suit.HEARTS, 5), c(Rank.THREE, Suit.SPADES, 6)), open = true, table = listOf(set))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(queens[3].id), set.id)), 5)); assertTrue(game.state.table.isEmpty())
        val run = meld((5..8).map { c(Rank.fromValue(it), Suit.HEARTS, it) })
        val extending = position(listOf(c(Rank.NINE, Suit.HEARTS, 9), c(Rank.TWO, Suit.CLUBS, 10), c(Rank.THREE, Suit.SPADES, 11)), open = true, table = listOf(run))
        extending.submit(TurnPlan(listOf(TurnAction.Add(listOf(9), run.id)), 10)); assertEquals(5, extending.state.table.first().cards.size)
    }
    @Test fun completedSetJokerIsDeadAndCannotBeReplaced() {
        val active = setWithJoker(); val complete = Meld(id = active.id, kind = MeldKind.SET, slots = active.slots + MeldSlot(c(Rank.NINE, Suit.DIAMONDS, 4), CardFace(Rank.NINE, Suit.DIAMONDS)))
        val game = position(listOf(c(Rank.NINE, Suit.CLUBS, 5), c(Rank.TWO, Suit.DIAMONDS, 6)), open = true, archived = listOf(complete))
        fails(GameErrorCode.INVALID_MELD) { game.submit(TurnPlan(listOf(TurnAction.Swap(5, complete.id, 104)), 6)) }
        fails(GameErrorCode.INVALID_MELD) { game.submit(TurnPlan(listOf(TurnAction.Add(listOf(5), complete.id)), 6)) }
    }
    @Test fun aceToAceRunAlsoGoesToDiscardBecauseItCannotGrow() {
        val deck = Deck.standard(); val cards = deck.filter { it.suit == Suit.HEARTS && (it.deckColor == DeckColor.RED || it.rank == Rank.ACE) }
        val spare = deck.first { it.rank == Rank.TWO && it.suit == Suit.DIAMONDS }
        val game = position(cards + spare)
        game.submit(TurnPlan(listOf(TurnAction.Meld(meld(cards))), spare.id, true))
        assertTrue(game.state.table.isEmpty()); assertEquals(15, game.state.discard.size); assertEquals(spare, game.state.discard.last())
        assertEquals(listOf(0, 200), game.state.result!!.scoreChanges)
    }
    @Test fun completingSetFromDiscardPickupIsLegal() {
        val cards = Suit.entries.mapIndexed { i, suit -> c(Rank.QUEEN, suit, i) }; val spare = c(Rank.TWO, Suit.CLUBS, 5)
        val game = position(cards.take(3) + spare, open = true, discard = listOf(cards[3]), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD); game.submit(TurnPlan(listOf(TurnAction.Meld(meld(cards, MeldKind.SET))), spare.id))
        assertTrue(game.state.table.isEmpty()); assertTrue(game.state.discard.contains(cards[3])); assertEquals(TurnPhase.FINISHED, game.state.phase)
    }
    @Test fun completedMeldDiscardConservesAll106Cards() {
        val deck = Deck.standard(); val queens = deck.filter { it.rank == Rank.QUEEN && it.deckColor == DeckColor.RED }; val rest = deck.filterNot { it in queens }
        val hand = queens + rest.take(2)
        val game = Game(GameState(listOf(Player(0, "You", hand, true, true), Player(1, "AI", rest.drop(2).take(14))), stock = rest.drop(16)))
        game.submit(TurnPlan(listOf(TurnAction.Meld(meld(queens, MeldKind.SET))), hand[4].id))
        assertEquals(106, allCards(game.state).size); assertEquals(106, allCards(game.state).map { it.id }.toSet().size)
    }
    @Test fun trueHandDoublesOnlyUnopenedOpponents() {
        val full = fullHand(); val game = Game(GameState(listOf(Player(0, "Winner", full.hand), Player(1, "Closed", listOf(c(Rank.TWO, Suit.SPADES, 30))), Player(2, "Open", listOf(c(Rank.EIGHT, Suit.DIAMONDS, 31), c(Rank.KING, Suit.CLUBS, 32)), true, true))))
        game.submit(TurnPlan(full.melds.map { TurnAction.Meld(it) }, full.discard.id, true))
        assertTrue(game.state.result!!.isPerfect); assertEquals(listOf(0, 200, 18), game.state.result!!.scoreChanges)
    }
    @Test fun same14CardsWithoutWholeHandDeclarationAreAnOrdinaryWin() {
        val full = fullHand(); val game = position(full.hand)
        game.submit(TurnPlan(full.melds.map { TurnAction.Meld(it) }, full.discard.id))
        assertFalse(game.state.result!!.isPerfect); assertEquals(listOf(0, 100), game.state.result!!.scoreChanges)
    }
    @Test fun previousOpeningPreventsBonusEvenWithDeclared14CardFinish() {
        val full = fullHand(); val game = position(full.hand, open = true)
        game.submit(TurnPlan(full.melds.map { TurnAction.Meld(it) }, full.discard.id, true))
        assertFalse(game.state.result!!.isPerfect); assertEquals(listOf(0, 100), game.state.result!!.scoreChanges)
    }
    @Test fun declaredHandCannotFinishEarlyOrBypassOpening51() {
        val full = fullHand(); val game = position(full.hand); val before = game.state
        fails(GameErrorCode.INVALID_HAND_DECLARATION) { game.submit(TurnPlan(full.melds.take(2).map { TurnAction.Meld(it) }, full.discard.id, true)) }
        assertEquals(before, game.state)
        val cards = listOf(c(Rank.TWO, Suit.HEARTS, 1), c(Rank.THREE, Suit.HEARTS, 2), c(Rank.FOUR, Suit.HEARTS, 3), c(Rank.KING, Suit.CLUBS, 4))
        fails(GameErrorCode.OPENING_REQUIRED) { position(cards).submit(TurnPlan(listOf(TurnAction.Meld(meld(cards.take(3)))), 4, true)) }
    }
    @Test fun ta7shiInFinishingTurnMakesAWinNotAHand() {
        val hearts = listOf(c(Rank.SEVEN, Suit.HEARTS, 1), c(Rank.EIGHT, Suit.HEARTS, 2), c(Rank.NINE, Suit.HEARTS, 3))
        val clubs = listOf(c(Rank.EIGHT, Suit.CLUBS, 4), c(Rank.NINE, Suit.CLUBS, 5), c(Rank.TEN, Suit.CLUBS, 6))
        val kings = listOf(c(Rank.KING, Suit.SPADES, 7), c(Rank.KING, Suit.HEARTS, 8), c(Rank.KING, Suit.CLUBS, 9))
        val diamonds = listOf(c(Rank.TWO, Suit.DIAMONDS, 10), c(Rank.THREE, Suit.DIAMONDS, 11), c(Rank.FOUR, Suit.DIAMONDS, 12))
        val ten = c(Rank.TEN, Suit.HEARTS, 13); val five = c(Rank.FIVE, Suit.DIAMONDS, 14); val last = c(Rank.QUEEN, Suit.SPADES, 15)
        val heartRun = meld(hearts); val diamondRun = meld(diamonds)
        val game = position(hearts + clubs + kings + diamonds + listOf(ten, five, last))
        val actions = listOf(TurnAction.Meld(heartRun), TurnAction.Meld(meld(clubs)), TurnAction.Meld(meld(kings, MeldKind.SET)), TurnAction.Meld(diamondRun), TurnAction.Add(listOf(13), heartRun.id), TurnAction.Add(listOf(14), diamondRun.id))
        game.submit(TurnPlan(actions, last.id, true)); assertFalse(game.state.result!!.isPerfect); assertEquals(listOf(0, 100), game.state.result!!.scoreChanges)
    }
    @Test fun exactPlannerFindsFull14ButDoesNotMutateLiveState() {
        val full = fullHand(); val game = position(full.hand); val before = game.state
        val plan = requireNotNull(GameAdvisor.handPlan(game))
        assertTrue(plan.declaresHand); assertEquals(TurnPhase.FINISHED, game.preview(plan).phase); assertEquals(before, game.state)
    }
    @Test fun exactPlannerPreservesPriorStagedNewMelds() {
        val full = fullHand(); val game = position(full.hand); val first = TurnAction.Meld(full.melds[0])
        val plan = requireNotNull(GameAdvisor.handPlan(game, listOf(first)))
        assertEquals(first, plan.actions.first()); assertEquals(TurnPhase.FINISHED, game.preview(plan).phase)
    }
    @Test fun exactPlannerKeepsStagedAdditionsAsANormalWin() {
        val table = meld(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3)))
        val game = position(listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.EIGHT, Suit.CLUBS, 5), c(Rank.NINE, Suit.CLUBS, 6), c(Rank.TEN, Suit.CLUBS, 7), c(Rank.TWO, Suit.DIAMONDS, 8)), open = true, table = listOf(table))
        val add = TurnAction.Add(listOf(4), table.id); val plan = requireNotNull(GameAdvisor.handPlan(game, listOf(add)))
        assertEquals(add, plan.actions.first()); val result = game.preview(plan); assertEquals(TurnPhase.FINISHED, result.phase); assertFalse(result.result!!.isPerfect)
    }
    @Test fun exactPlannerCanReuseAnAlreadyTakenJokerWithoutAnObligation() {
        val table = runWithJoker(); val game = position(listOf(c(Rank.SIX, Suit.HEARTS, 4), c(Rank.NINE, Suit.CLUBS, 5), c(Rank.TEN, Suit.CLUBS, 6), c(Rank.TWO, Suit.DIAMONDS, 7)), open = true, table = listOf(table))
        val swap = TurnAction.Swap(4, table.id, 104); val plan = requireNotNull(GameAdvisor.handPlan(game, listOf(swap)))
        assertEquals(swap, plan.actions.first()); assertEquals(TurnPhase.FINISHED, game.preview(plan).phase)
    }
    @Test fun coveringAll15InTriplesCannotBeMisreportedAsCovering14() {
        val cards = listOf(Rank.THREE, Rank.FIVE, Rank.SEVEN, Rank.NINE, Rank.JACK).flatMapIndexed { i, rank -> listOf(Suit.HEARTS, Suit.CLUBS, Suit.SPADES).mapIndexed { j, suit -> c(rank, suit, i * 3 + j) } }
        assertEquals(0, MeldFinder.analyze(cards).unmatched.size); assertNull(GameAdvisor.handPlan(position(cards)))
    }
    @Test fun handPlannerRejectsWrongPhaseInitialDiscardAndOversizedHands() {
        val full = fullHand()
        assertNull(GameAdvisor.handPlan(position(full.hand, phase = TurnPhase.DRAW)))
        assertNull(GameAdvisor.handPlan(position(full.hand, initialDiscard = true)))
        assertNull(GameAdvisor.handPlan(position(Deck.standard().take(17))))
    }
}
