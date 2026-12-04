package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class AdvisorTest {
    private fun signature(plan: TurnPlan): String = plan.actions.joinToString(";") { action ->
        when (action) {
            is TurnAction.Meld -> "M:${action.meld.kind}:" + action.meld.slots.joinToString { "${it.card.id}/${it.face.rank}/${it.face.suit}" }
            is TurnAction.Add -> "A:${action.to}:${action.cardIDs.sorted()}"
            is TurnAction.Swap -> "S:${action.cardID}:${action.meldID}:${action.jokerID}"
        }
    } + "/D:${plan.discardCardID}/H:${plan.declaresHand}"
    @Test fun generalFinderMaximizesDisjointCoverageInsteadOfGreedyLongestRun() {
        val cards = (3..9).mapIndexed { i, rank -> c(Rank.fromValue(rank), Suit.HEARTS, i) } + listOf(c(Rank.FIVE, Suit.CLUBS, 20), c(Rank.FIVE, Suit.SPADES, 21), c(Rank.SIX, Suit.CLUBS, 22), c(Rank.SIX, Suit.SPADES, 23))
        val analysis = MeldFinder.analyze(cards); val used = analysis.melds.flatMap { it.cards }
        assertEquals(9, used.size); assertEquals(9, used.map { it.id }.toSet().size); assertEquals(2, analysis.unmatched.size)
        assertEquals(cards.map { it.id }.toSet(), (used + analysis.unmatched).map { it.id }.toSet())
    }
    @Test fun finderRejectsOversizedOrDuplicatedPhysicalHands() {
        val deck = Deck.standard()
        assertTrue(MeldFinder.analyze(deck.take(17)).melds.isEmpty())
        assertTrue(MeldFinder.analyze(listOf(deck[0], deck[0], deck[1], deck[2])).melds.isEmpty())
        assertEquals(0, MeldFinder.analyze(emptyList()).points)
    }
    @Test fun stress16AnalysisReturnsOnlyValidDisjointMelds() {
        val deck = Deck.standard(); val cards = deck.take(13) + listOf(Card.joker(104), Card.joker(105), deck[20])
        val began = System.nanoTime(); val analysis = MeldFinder.analyze(cards)
        println("Kotlin16-card analysis: ${(System.nanoTime() - began) / 1e6}ms")
        val used = analysis.melds.flatMap { it.cards }
        assertEquals(used.size, used.map { it.id }.toSet().size)
        assertEquals(cards.map { it.id }.toSet(), (used + analysis.unmatched).map { it.id }.toSet())
        analysis.melds.forEach { MeldValidator.validate(it) }
    }
    @Test fun advisorFindsCombined51Opening() {
        val opening = opening51(); val game = position(opening.hand)
        val result = game.preview(requireNotNull(GameAdvisor.plan(game)))
        assertTrue(result.players[0].isOpen); assertEquals(51, result.table.sumOf { it.points })
    }
    @Test fun everyLevelDiscardsOnlyOnTheMandatoryFirstMove() {
        for (level in Difficulty.entries) {
            val game = Game(seed = 42); val plan = requireNotNull(GameAdvisor.plan(game, level))
            assertTrue(plan.actions.isEmpty()); assertEquals(TurnPhase.DRAW, game.preview(plan).phase)
        }
    }
    @Test fun everyLevelReturnsLegalTurnsAndConserves106Cards() {
        for (level in Difficulty.entries) {
            val game = Game(seed = 31L + level.ordinal)
            repeat(45) {
                if (game.state.phase == TurnPhase.FINISHED) return@repeat
                if (game.state.phase == TurnPhase.DRAW) game.draw(if (GameAdvisor.drawsDiscard(game, level)) DrawSource.DISCARD else DrawSource.STOCK)
                val plan = requireNotNull(GameAdvisor.plan(game, level)) { "No legal plan for $level" }
                game.submit(plan)
                val all = allCards(game.state)
                assertEquals(106, all.size); assertEquals(106, all.map { it.id }.toSet().size)
                game.state.table.forEach { MeldValidator.validate(it) }
            }
        }
    }
    @Test fun hardDefaultAndExplicitHardAreSemanticallyIdentical() {
        val game = position(opening51().hand)
        assertEquals(signature(requireNotNull(GameAdvisor.plan(game))), signature(requireNotNull(GameAdvisor.plan(game, Difficulty.HARD))))
    }
    @Test fun easyReplaysSamePositionDeterministically() {
        for (seed in 1L..8L) {
            val game = Game(seed = seed)
            game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.last().id)); game.draw(DrawSource.STOCK)
            assertEquals(signature(requireNotNull(GameAdvisor.plan(game, Difficulty.EASY))), signature(requireNotNull(GameAdvisor.plan(game, Difficulty.EASY))))
        }
    }
    @Test fun hardAndVeryHardTakeExactTableJokerEvenWhenTheyKeepIt() {
        val joker = Card.joker(104)
        val table = Meld(kind = MeldKind.SET, slots = listOf(MeldSlot(c(Rank.NINE, Suit.HEARTS, 1), CardFace(Rank.NINE, Suit.HEARTS)), MeldSlot(joker, CardFace(Rank.NINE, Suit.CLUBS)), MeldSlot(c(Rank.NINE, Suit.SPADES, 2), CardFace(Rank.NINE, Suit.SPADES))))
        val hand = listOf(c(Rank.NINE, Suit.CLUBS, 3), c(Rank.TWO, Suit.CLUBS, 4), c(Rank.KING, Suit.SPADES, 5), c(Rank.SEVEN, Suit.DIAMONDS, 6))
        val game = position(hand, open = true, table = listOf(table))
        for (level in listOf(Difficulty.HARD, Difficulty.VERY_HARD)) {
            val plan = requireNotNull(GameAdvisor.plan(game, level))
            assertTrue(plan.actions.contains(TurnAction.Swap(3, table.id, 104)))
            assertTrue(game.preview(plan).players[0].hand.contains(joker))
        }
        assertTrue(requireNotNull(GameAdvisor.plan(game, Difficulty.EASY)).actions.none { it is TurnAction.Swap })
    }
    @Test fun easyNeverDiscardsAJokerOrTheJustTakenPickup() {
        val cards = listOf(c(Rank.FOUR, Suit.CLUBS, 1), c(Rank.KING, Suit.HEARTS, 2), c(Rank.SEVEN, Suit.SPADES, 3), Card.joker(104))
        val game = position(cards, open = true)
        assertNotEquals(104, requireNotNull(GameAdvisor.plan(game, Difficulty.EASY)).discardCardID)
        val picked = c(Rank.TWO, Suit.DIAMONDS, 4)
        val taking = position(cards, open = true, discard = listOf(picked), phase = TurnPhase.DRAW); taking.draw(DrawSource.DISCARD)
        assertNotEquals(picked.id, requireNotNull(GameAdvisor.plan(taking, Difficulty.EASY)).discardCardID)
    }
    @Test fun advisorsRespectDiscardOpeningAndNoThrowBackRule() {
        val picked = c(Rank.SEVEN, Suit.HEARTS, 3)
        val closed = position(listOf(c(Rank.FIVE, Suit.HEARTS, 1), c(Rank.SIX, Suit.HEARTS, 2), c(Rank.KING, Suit.CLUBS, 4)), discard = listOf(picked), phase = TurnPhase.DRAW)
        for (level in Difficulty.entries) assertFalse(GameAdvisor.drawsDiscard(closed, level))
        val open = position(closed.state.currentPlayer.hand, open = true, discard = listOf(picked), phase = TurnPhase.DRAW)
        assertTrue(GameAdvisor.drawsDiscard(open, Difficulty.HARD)); open.draw(DrawSource.DISCARD)
        val plan = requireNotNull(GameAdvisor.plan(open)); assertNotEquals(3, plan.discardCardID); assertEquals(TurnPhase.FINISHED, open.preview(plan).phase)
    }
    @Test fun veryHardKeepsHighCardsUntilItHasOpened() {
        val cards = listOf(c(Rank.KING, Suit.SPADES, 1), c(Rank.TWO, Suit.CLUBS, 2), c(Rank.SEVEN, Suit.HEARTS, 3), c(Rank.EIGHT, Suit.HEARTS, 4), c(Rank.QUEEN, Suit.DIAMONDS, 5), c(Rank.QUEEN, Suit.CLUBS, 6))
        assertEquals(2, requireNotNull(GameAdvisor.plan(position(cards), Difficulty.VERY_HARD)).discardCardID)
        assertEquals(1, requireNotNull(GameAdvisor.plan(position(cards, open = true), Difficulty.VERY_HARD)).discardCardID)
    }
    @Test fun veryHardMayKeepAUsefulDiscardWhileHardOnlyTakesWhatItLays() {
        val cards = listOf(c(Rank.EIGHT, Suit.CLUBS, 1), c(Rank.NINE, Suit.HEARTS, 2), c(Rank.KING, Suit.SPADES, 3), c(Rank.TWO, Suit.DIAMONDS, 4), c(Rank.FOUR, Suit.CLUBS, 5))
        val picked = c(Rank.EIGHT, Suit.HEARTS, 6)
        val game = position(cards, open = true, discard = listOf(picked), phase = TurnPhase.DRAW)
        assertFalse(GameAdvisor.drawsDiscard(game, Difficulty.HARD)); assertTrue(GameAdvisor.drawsDiscard(game, Difficulty.VERY_HARD))
        game.draw(DrawSource.DISCARD); assertTrue(game.preview(requireNotNull(GameAdvisor.plan(game, Difficulty.VERY_HARD))).players[0].hand.contains(picked))
        assertFalse(GameAdvisor.drawsDiscard(position(cards, discard = listOf(picked), phase = TurnPhase.DRAW), Difficulty.VERY_HARD))
    }
    @Test fun veryHardKeepsFlexiblePairWhenAlternativeMeldsTieOnPoints() {
        val cards = listOf(c(Rank.EIGHT, Suit.HEARTS, 1), c(Rank.EIGHT, Suit.CLUBS, 2), c(Rank.EIGHT, Suit.DIAMONDS, 3), c(Rank.SEVEN, Suit.DIAMONDS, 4), c(Rank.NINE, Suit.DIAMONDS, 5), c(Rank.KING, Suit.SPADES, 6), c(Rank.TWO, Suit.CLUBS, 7))
        val game = position(cards, open = true)
        val kept = game.preview(requireNotNull(GameAdvisor.plan(game, Difficulty.VERY_HARD))).players[0].hand.map { it.id }.toSet()
        assertTrue(kept.containsAll(listOf(1, 2)))
    }
    @Test fun planningDoesNotReadStockOrderOrOtherPlayersHiddenFaces() {
        val opening = opening51(); val base = position(opening.hand, stock = listOf(c(Rank.ACE, Suit.DIAMONDS, 40), c(Rank.FIVE, Suit.SPADES, 41)))
        val alternate = Game(base.state.copy(stock = base.state.stock.reversed(), players = base.state.players.mapIndexed { i, p -> if (i == 0) p else p.copy(hand = listOf(c(Rank.TWO, Suit.HEARTS, 100))) }))
        for (level in Difficulty.entries) assertEquals(signature(requireNotNull(GameAdvisor.plan(base, level))), signature(requireNotNull(GameAdvisor.plan(alternate, level))))
    }
    @Test fun veryHardFinishesPure14CardHandInsteadOfTa7shiWin() {
        val hearts = (9..13).map { c(Rank.fromValue(it), Suit.HEARTS, it) }
        val queens = listOf(c(Rank.QUEEN, Suit.CLUBS, 20), c(Rank.QUEEN, Suit.SPADES, 21), c(Rank.QUEEN, Suit.DIAMONDS, 22))
        val diamonds = listOf(c(Rank.FIVE, Suit.DIAMONDS, 23), c(Rank.SIX, Suit.DIAMONDS, 24), c(Rank.SEVEN, Suit.DIAMONDS, 25))
        val spades = listOf(c(Rank.EIGHT, Suit.SPADES, 26), c(Rank.NINE, Suit.SPADES, 27), c(Rank.TEN, Suit.SPADES, 28))
        val table = listOf(meld(listOf(c(Rank.TWO, Suit.DIAMONDS, 40), c(Rank.THREE, Suit.DIAMONDS, 41), c(Rank.FOUR, Suit.DIAMONDS, 42))), meld(listOf(c(Rank.FIVE, Suit.SPADES, 43), c(Rank.SIX, Suit.SPADES, 44), c(Rank.SEVEN, Suit.SPADES, 45))))
        val game = position(hearts + queens + diamonds + spades + c(Rank.TWO, Suit.CLUBS, 30), table = table)
        val plan = requireNotNull(GameAdvisor.plan(game, Difficulty.VERY_HARD))
        assertTrue(plan.declaresHand); assertTrue(plan.actions.none { it is TurnAction.Add || it is TurnAction.Swap })
        assertTrue(game.preview(plan).result!!.isPerfect); assertEquals(listOf(0, 200), game.preview(plan).result!!.penalties)
    }
}
