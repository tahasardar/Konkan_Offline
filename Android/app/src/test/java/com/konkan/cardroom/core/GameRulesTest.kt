package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class GameRulesTest {
    @Test fun defaultDealIsTwoPlayersWithStarter15AndEmptyDiscard() {
        val game = Game(seed = 51)
        assertEquals(listOf(15, 14), game.state.players.map { it.hand.size })
        assertEquals(77, game.state.stock.size); assertTrue(game.state.discard.isEmpty())
        assertTrue(game.state.mustDiscardToStart); assertEquals(TurnPhase.ACTION, game.state.phase)
    }
    @Test fun dealsSupportEveryValidPlayerCountAndStarter() {
        for (count in 2..4) for (starter in 0 until count) {
            val game = Game(List(count) { "P$it" }, 7, starter)
            assertEquals(starter, game.state.currentPlayerIndex)
            assertEquals(List(count) { if (it == starter) 15 else 14 }, game.state.players.map { it.hand.size })
            assertEquals(106 - count * 14 - 1, game.state.stock.size)
            assertEquals(106, allCards(game.state).map { it.id }.toSet().size)
        }
    }
    @Test fun invalidSetupIsRejected() {
        fails(GameErrorCode.INVALID_SETUP) { Game(listOf("Only one")) }
        fails(GameErrorCode.INVALID_SETUP) { Game(List(5) { "$it" }) }
        fails(GameErrorCode.INVALID_SETUP) { Game(startingPlayer = 2) }
    }
    @Test fun seedReproducesWholeDeal() {
        assertEquals(Game(seed = 51).state, Game(seed = 51).state)
        assertNotEquals(Game(seed = 51).state.stock, Game(seed = 52).state.stock)
    }
    @Test fun starterMustDiscardBeforeAnyDrawOrMeld() {
        val opening = opening51(); val game = position(opening.hand, initialDiscard = true)
        fails(GameErrorCode.WRONG_PHASE) { game.draw(DrawSource.STOCK) }
        fails(GameErrorCode.INITIAL_DISCARD_REQUIRED) { game.submit(TurnPlan(opening.melds.map { TurnAction.Meld(it) }, opening.discard.id)) }
        game.submit(TurnPlan(discardCardID = opening.discard.id))
        assertFalse(game.state.mustDiscardToStart); assertEquals(1, game.state.currentPlayerIndex); assertEquals(TurnPhase.DRAW, game.state.phase)
    }
    @Test fun eachTurnRequiresExactlyOneDrawAndFinalDiscard() {
        val game = Game(seed = 1)
        game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.first().id))
        fails(GameErrorCode.WRONG_PHASE) { game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.first().id)) }
        game.draw(DrawSource.STOCK)
        assertEquals(15, game.state.currentPlayer.hand.size)
        fails(GameErrorCode.WRONG_PHASE) { game.draw(DrawSource.STOCK) }
        game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.first().id))
        assertEquals(0, game.state.currentPlayerIndex); assertEquals(TurnPhase.DRAW, game.state.phase)
    }
    @Test fun publicDiscardDrawCanBeUndoneExactly() {
        val game = position(listOf(c(Rank.TWO, Suit.HEARTS, 1)), discard = listOf(c(Rank.THREE, Suit.HEARTS, 2)), phase = TurnPhase.DRAW)
        val before = game.state; game.draw(DrawSource.DISCARD)
        assertEquals(2, game.state.drawnDiscardID); game.undoDraw(); assertEquals(before, game.state)
        fails(GameErrorCode.NO_DRAW_TO_UNDO) { game.undoDraw() }
    }
    @Test fun stockDrawCannotBeUndoneToPeek() {
        val game = position(listOf(c(Rank.TWO, Suit.HEARTS, 1)), stock = listOf(c(Rank.THREE, Suit.HEARTS, 2)), phase = TurnPhase.DRAW)
        game.draw(DrawSource.STOCK); fails(GameErrorCode.NO_DRAW_TO_UNDO) { game.undoDraw() }
        assertEquals(2, game.state.currentPlayer.hand.size); assertTrue(game.state.stock.isEmpty())
    }
    @Test fun stockRecyclingPreservesVisibleTopAndAllCards() {
        val top = c(Rank.KING, Suit.CLUBS, 4)
        val game = position(listOf(c(Rank.TWO, Suit.HEARTS, 1)), discard = listOf(c(Rank.FIVE, Suit.CLUBS, 2), c(Rank.SIX, Suit.DIAMONDS, 3), top), phase = TurnPhase.DRAW)
        val beforeIDs = allCards(game.state).map { it.id }.toSet(); game.draw(DrawSource.STOCK)
        assertEquals(listOf(top), game.state.discard); assertEquals(1, game.state.stock.size)
        assertEquals(beforeIDs, allCards(game.state).map { it.id }.toSet()); assertFalse(game.state.currentPlayer.hand.contains(top))
    }
    @Test fun lastVisibleDiscardCannotBeRecycledByItself() {
        val game = position(listOf(c(Rank.TWO, Suit.HEARTS, 1)), discard = listOf(c(Rank.FIVE, Suit.CLUBS, 2)), phase = TurnPhase.DRAW)
        val before = game.state; fails(GameErrorCode.EMPTY_PILE) { game.draw(DrawSource.STOCK) }; assertEquals(before, game.state)
    }
    @Test fun repeatedRecyclingConserves106CardsAcross250Turns() {
        val game = Game(seed = 77)
        repeat(250) {
            if (game.state.phase == TurnPhase.DRAW) game.draw(DrawSource.STOCK)
            game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.first().id))
            val all = allCards(game.state); assertEquals(106, all.size); assertEquals(106, all.map { it.id }.toSet().size)
        }
    }
    @Test fun combinedMeldsCanOpenAtExactly51() {
        val opening = opening51(); val game = position(opening.hand)
        assertEquals(51, opening.melds.sumOf { it.points })
        game.submit(TurnPlan(opening.melds.map { TurnAction.Meld(it) }, opening.discard.id))
        assertTrue(game.state.players[0].isOpen); assertTrue(game.state.players[0].hasLaidCards); assertEquals(2, game.state.table.size)
    }
    @Test fun under51OpeningFailsAtomicallyButPreviewCanPrepareIt() {
        val cards = listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3), c(Rank.TWO, Suit.CLUBS, 4))
        val game = position(cards); val before = game.state; val action = TurnAction.Meld(meld(cards.take(3)))
        assertEquals(1, game.preview(listOf(action)).table.size)
        fails(GameErrorCode.OPENING_REQUIRED) { game.submit(TurnPlan(listOf(action), 4)) }; assertEquals(before, game.state)
    }
    @Test fun openPlayerMayLaySmallMeld() {
        val cards = listOf(c(Rank.TWO, Suit.HEARTS, 1), c(Rank.THREE, Suit.HEARTS, 2), c(Rank.FOUR, Suit.HEARTS, 3), c(Rank.KING, Suit.SPADES, 4), c(Rank.FIVE, Suit.CLUBS, 5))
        val game = position(cards, open = true); game.submit(TurnPlan(listOf(TurnAction.Meld(meld(cards.take(3)))), 4))
        assertEquals(1, game.state.table.size); assertEquals(listOf(5), game.state.players[0].hand.map { it.id })
    }
    @Test fun closedPlayerCannotAddToExistingOpponentMeld() {
        val run = meld(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3))).copy(ownerIndex = 1)
        val game = position(listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.TWO, Suit.CLUBS, 5)), table = listOf(run))
        fails(GameErrorCode.OPENING_REQUIRED) { game.submit(TurnPlan(listOf(TurnAction.Add(listOf(4), run.id)), 5)) }
    }
    @Test fun openPlayerCanAddToAnyoneAndPreserveOwnership() {
        val run = meld(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3))).copy(ownerIndex = 1)
        val game = position(listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.TWO, Suit.CLUBS, 5), c(Rank.THREE, Suit.SPADES, 6)), open = true, table = listOf(run))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(4), run.id)), 5))
        assertEquals(4, game.state.table.first().cards.size); assertEquals(1, game.state.table.first().ownerIndex)
    }
    @Test fun addingToOwnNewMeldCanRaiseOpeningFrom48To56() {
        val runCards = listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3))
        val kings = listOf(c(Rank.KING, Suit.CLUBS, 4), c(Rank.KING, Suit.DIAMONDS, 5), c(Rank.KING, Suit.SPADES, 6))
        val run = meld(runCards); val actions = listOf(TurnAction.Meld(run), TurnAction.Meld(meld(kings, MeldKind.SET)))
        val game = position(runCards + kings + listOf(c(Rank.EIGHT, Suit.HEARTS, 7), c(Rank.TWO, Suit.CLUBS, 8), c(Rank.FOUR, Suit.SPADES, 9)))
        fails(GameErrorCode.OPENING_REQUIRED) { game.preview(TurnPlan(actions, 8)) }
        game.submit(TurnPlan(actions + TurnAction.Add(listOf(7), run.id), 8))
        assertTrue(game.state.players[0].isOpen); assertEquals(4, game.state.table.first { it.id == run.id }.cards.size)
    }
    @Test fun openPlayerMayKeepPickupButCannotThrowItBack() {
        val picked = c(Rank.SEVEN, Suit.HEARTS, 3)
        val game = position(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.KING, Suit.CLUBS, 4)), open = true, discard = listOf(picked), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD)
        fails(GameErrorCode.DISCARD_PICKUP_THROWN_BACK) { game.submit(TurnPlan(discardCardID = 3)) }
        game.submit(TurnPlan(discardCardID = 4))
        assertTrue(game.state.players[0].hand.contains(picked)); assertEquals(1, game.state.currentPlayerIndex)
    }
    @Test fun unopenedPickupRequiresOpeningButPickedCardMayStayInHand() {
        val opening = opening51(); val picked = c(Rank.QUEEN, Suit.DIAMONDS, 9)
        val game = position(opening.hand, discard = listOf(picked), phase = TurnPhase.DRAW); game.draw(DrawSource.DISCARD)
        fails(GameErrorCode.DISCARD_MUST_OPEN) { game.preview(TurnPlan(discardCardID = opening.discard.id)) }
        game.submit(TurnPlan(opening.melds.map { TurnAction.Meld(it) }, opening.discard.id))
        assertTrue(game.state.players[0].isOpen); assertTrue(game.state.players[0].hand.contains(picked))
    }
    @Test fun opponentDiscardCanCompleteExactly51Opening() {
        val opening = opening51(); val picked = opening.hand.first { it.id == 6 }
        val game = position(opening.hand.filterNot { it == picked }, discard = listOf(picked), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD); game.submit(TurnPlan(opening.melds.map { TurnAction.Meld(it) }, opening.discard.id))
        assertTrue(game.state.table.any { picked in it.cards }); assertTrue(game.state.players[0].isOpen)
    }
    @Test fun discardedCardMustActuallyBeInRemainingHand() {
        val game = position(listOf(c(Rank.TWO, Suit.HEARTS, 1), c(Rank.THREE, Suit.HEARTS, 2)))
        val before = game.state; fails(GameErrorCode.CARD_NOT_IN_HAND) { game.submit(TurnPlan(discardCardID = 999)) }; assertEquals(before, game.state)
    }
    @Test fun cannotSpendSamePhysicalCardInTwoMelds() {
        val shared = c(Rank.SEVEN, Suit.HEARTS, 1)
        val runCards = listOf(c(Rank.FIVE, Suit.HEARTS, 2), c(Rank.SIX, Suit.HEARTS, 3), shared)
        val setCards = listOf(shared, c(Rank.SEVEN, Suit.CLUBS, 4), c(Rank.SEVEN, Suit.SPADES, 5))
        val game = position(runCards + setCards.drop(1) + c(Rank.KING, Suit.DIAMONDS, 6), open = true); val before = game.state
        fails { game.submit(TurnPlan(listOf(TurnAction.Meld(meld(runCards)), TurnAction.Meld(meld(setCards, MeldKind.SET))), 6)) }; assertEquals(before, game.state)
    }
    @Test fun forgedCardFaceWithOwnedIdIsRejectedAtomically() {
        val cards = listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.KING, Suit.CLUBS, 3), c(Rank.TWO, Suit.DIAMONDS, 4))
        val game = position(cards, open = true); val before = game.state
        val fake = meld(cards.take(2) + c(Rank.SEVEN, Suit.HEARTS, 3))
        fails(GameErrorCode.CARD_NOT_IN_HAND) { game.submit(TurnPlan(listOf(TurnAction.Meld(fake)), 4)) }; assertEquals(before, game.state)
    }
    @Test fun mustKeepOneCardForTheFinalDiscard() {
        val cards = listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3)); val game = position(cards, open = true)
        fails(GameErrorCode.LEAVE_ONE_TO_DISCARD) { game.submit(TurnPlan(listOf(TurnAction.Meld(meld(cards))), 3)) }
        assertEquals(cards, game.state.currentPlayer.hand)
    }
    @Test fun previewAndCopiedGamesDoNotChangeLiveState() {
        val opening = opening51(); val game = position(opening.hand); val before = game.state
        val plan = TurnPlan(opening.melds.map { TurnAction.Meld(it) }, opening.discard.id)
        assertEquals(2, game.preview(plan).table.size); assertEquals(before, game.state)
        val copy = game.copy(); copy.submit(plan); assertEquals(before, game.state); assertNotEquals(game.state, copy.state)
    }
    @Test fun snapshotsAreDefensivelyCopiedFromMutableFixtureLists() {
        val hand = mutableListOf(c(Rank.TWO, Suit.HEARTS, 1), c(Rank.THREE, Suit.HEARTS, 2))
        val players = mutableListOf(Player(0, "You", hand), Player(1, "AI", emptyList()))
        val game = Game(GameState(players)); hand.clear(); players.clear()
        assertEquals(2, game.state.players.size); assertEquals(2, game.state.currentPlayer.hand.size)
        assertThrows(UnsupportedOperationException::class.java) { (game.state.currentPlayer.hand as MutableList<Card>).clear() }
    }
    @Test fun normalWinUsesPositiveOpenedHandValuesAndClosed100() {
        val run = meld(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3)))
        val left = listOf(Card.joker(104), c(Rank.ACE, Suit.CLUBS, 31), c(Rank.QUEEN, Suit.DIAMONDS, 32), c(Rank.NINE, Suit.SPADES, 33))
        val openLoser = position(listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.TWO, Suit.DIAMONDS, 5)), open = true, table = listOf(run), opponent = left, opponentOpen = true)
        val plan = TurnPlan(listOf(TurnAction.Add(listOf(4), run.id)), 5); openLoser.submit(plan)
        assertEquals(listOf(0, 31), openLoser.state.result!!.scoreChanges); assertFalse(openLoser.state.result!!.isPerfect)
        val closed = position(listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.TWO, Suit.DIAMONDS, 5)), open = true, table = listOf(run), opponent = listOf(c(Rank.TWO, Suit.CLUBS, 6)))
        closed.submit(plan); assertEquals(listOf(0, 100), closed.state.result!!.penalties)
    }
    @Test fun rulebookFourPlayerPenaltyExampleMatchesLatestAce10Rule() {
        val run = meld(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.HEARTS, 3)))
        val game = Game(GameState(players = listOf(Player(0, "Winner", listOf(c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.TWO, Suit.DIAMONDS, 5)), true, true),
            Player(1, "Open18", listOf(c(Rank.EIGHT, Suit.DIAMONDS, 6), c(Rank.KING, Suit.CLUBS, 7)), true, true),
            Player(2, "Open13", listOf(c(Rank.ACE, Suit.SPADES, 8), c(Rank.THREE, Suit.HEARTS, 9)), true, true),
            Player(3, "Closed", listOf(c(Rank.TWO, Suit.CLUBS, 10)))), table = listOf(run)))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(4), run.id)), 5)); assertEquals(listOf(0, 18, 13, 100), game.state.result!!.penalties)
    }
    @Test fun finishedRoundRejectsFurtherDrawsAndTurns() {
        val game = position(listOf(c(Rank.TWO, Suit.CLUBS, 1)), open = true)
        game.submit(TurnPlan(discardCardID = 1)); assertEquals(TurnPhase.FINISHED, game.state.phase)
        fails(GameErrorCode.WRONG_PHASE) { game.draw(DrawSource.STOCK) }; fails(GameErrorCode.WRONG_PHASE) { game.submit(TurnPlan(discardCardID = 1)) }
    }
}
