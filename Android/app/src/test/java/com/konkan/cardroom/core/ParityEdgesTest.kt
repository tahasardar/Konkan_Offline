package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

/** Rules and strategic boundaries that are easy to lose when porting between runtimes. */
class ParityEdgesTest {
    @Test fun completedMeldIdentifierCannotBeReusedByANewMeld() {
        val complete = meld(Suit.entries.mapIndexed { i, suit -> c(Rank.QUEEN, suit, i) }, MeldKind.SET)
        val run = meld((5..7).map { c(Rank.fromValue(it), Suit.HEARTS, it + 5) })
        val spare = c(Rank.TWO, Suit.CLUBS, 14)
        val game = position(run.cards + spare, open = true, archived = listOf(complete)); val before = game.state
        fails(GameErrorCode.INVALID_MELD) { game.submit(TurnPlan(listOf(TurnAction.Meld(run.copy(id = complete.id))), spare.id)) }
        assertEquals(before, game.state)
    }
    @Test fun jokerCanBeTakenFromANewMeldAgainAndKept() {
        val joker = Card.joker(104)
        val original = Meld(kind = MeldKind.RUN, slots = listOf(
            MeldSlot(c(Rank.FIVE, Suit.HEARTS, 1), CardFace(Rank.FIVE, Suit.HEARTS)),
            MeldSlot(joker, CardFace(Rank.SIX, Suit.HEARTS)),
            MeldSlot(c(Rank.SEVEN, Suit.HEARTS, 3), CardFace(Rank.SEVEN, Suit.HEARTS))))
        val replacement = c(Rank.SIX, Suit.HEARTS, 4)
        val nine = c(Rank.NINE, Suit.CLUBS, 5); val ten = c(Rank.TEN, Suit.CLUBS, 6)
        val jack = c(Rank.JACK, Suit.CLUBS, 7); val spare = c(Rank.TWO, Suit.DIAMONDS, 8)
        val next = Meld(kind = MeldKind.RUN, slots = listOf(MeldSlot(nine, nine.face!!), MeldSlot(ten, ten.face!!), MeldSlot(joker, jack.face!!)))
        val game = position(listOf(replacement, nine, ten, jack, spare), open = true, table = listOf(original))
        game.submit(TurnPlan(listOf(TurnAction.Swap(4, original.id, 104), TurnAction.Meld(next), TurnAction.Swap(7, next.id, 104)), 8))
        assertEquals(listOf(joker), game.state.players[0].hand)
        assertEquals(setOf(1, 3, 4, 5, 6, 7), game.state.table.flatMap { it.cards }.map { it.id }.toSet())
    }
    @Test fun publicPickupCanExtendANewOpeningMeldThisTurn() {
        val diamonds = (5..7).mapIndexed { i, rank -> c(Rank.fromValue(rank), Suit.DIAMONDS, i + 1) }
        val kings = listOf(Suit.SPADES, Suit.HEARTS, Suit.CLUBS).mapIndexed { i, suit -> c(Rank.KING, suit, i + 4) }
        val queens = listOf(Suit.SPADES, Suit.HEARTS, Suit.CLUBS).mapIndexed { i, suit -> c(Rank.QUEEN, suit, i + 7) }
        val spare = c(Rank.TWO, Suit.CLUBS, 10); val pickup = c(Rank.EIGHT, Suit.DIAMONDS, 11); val run = meld(diamonds)
        val game = position(diamonds + kings + queens + listOf(spare, c(Rank.FOUR, Suit.SPADES, 12)), discard = listOf(pickup), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD)
        game.submit(TurnPlan(listOf(TurnAction.Meld(run), TurnAction.Meld(meld(kings, MeldKind.SET)), TurnAction.Meld(meld(queens, MeldKind.SET)), TurnAction.Add(listOf(11), run.id)), 10))
        assertTrue(game.state.players[0].isOpen); assertEquals(4, game.state.table.first { it.id == run.id }.cards.size)
    }
    @Test fun easyAlwaysOpensAfterPickupButCanWaitAfterStock() {
        val opening = opening51(); val ten = opening.hand.first { it.id == 6 }
        var took = 0; var waited = 0; var opened = 0
        for (turn in 1..40) {
            val base = position(opening.hand.filterNot { it.id == 6 }, discard = listOf(ten), phase = TurnPhase.DRAW)
            val picking = Game(base.state.copy(turnNumber = turn))
            if (GameAdvisor.drawsDiscard(picking, Difficulty.EASY)) took++
            picking.draw(DrawSource.DISCARD)
            assertTrue(picking.preview(requireNotNull(GameAdvisor.plan(picking, Difficulty.EASY))).players[0].isOpen)
            val free = Game(position(opening.hand).state.copy(turnNumber = turn))
            if (free.preview(requireNotNull(GameAdvisor.plan(free, Difficulty.EASY))).players[0].isOpen) opened++ else waited++
            assertTrue(free.preview(requireNotNull(GameAdvisor.plan(free, Difficulty.HARD))).players[0].isOpen)
        }
        assertTrue(took in 1..39); assertTrue(waited > 0); assertTrue(opened > waited)
    }
    @Test fun easyLaysLessAndKeepsMorePenaltyAcrossTheSameSeededPositions() {
        var easyLaid = 0; var hardLaid = 0; var easyKept = 0; var hardKept = 0; var checked = 0
        for (seed in listOf(300L, 600L)) for (players in 2..4) {
            val game = Game(List(players) { "Player $it" }, seed + players)
            repeat(40) {
                if (game.state.phase == TurnPhase.FINISHED) return@repeat
                if (game.state.phase == TurnPhase.DRAW) game.draw(if (GameAdvisor.drawsDiscard(game)) DrawSource.DISCARD else DrawSource.STOCK)
                if (!game.state.mustDiscardToStart && game.state.drawnDiscardID == null) {
                    val before = game.state.currentPlayer.hand
                    for (level in listOf(Difficulty.EASY, Difficulty.HARD)) {
                        val plan = requireNotNull(GameAdvisor.plan(game, level)); val after = game.preview(plan).players[game.state.currentPlayerIndex].hand
                        val laid = before.filter { card -> card.id != plan.discardCardID && after.none { it.id == card.id } }.sumOf { it.penalty }; val kept = after.sumOf { it.penalty }
                        if (level == Difficulty.EASY) { easyLaid += laid; easyKept += kept } else { hardLaid += laid; hardKept += kept }
                    }
                    checked++
                }
                game.submit(requireNotNull(GameAdvisor.plan(game)))
            }
        }
        assertTrue("Sampled $checked positions", checked > 40)
        assertTrue("Laid easy=$easyLaid hard=$hardLaid", easyLaid < hardLaid)
        assertTrue("Kept easy=$easyKept hard=$hardKept", easyKept > hardKept)
    }
    @Test fun veryHardDoesNotFeedExistingRunsOrSets() {
        val low = listOf(c(Rank.TWO, Suit.SPADES, 1), c(Rank.NINE, Suit.DIAMONDS, 2), c(Rank.KING, Suit.CLUBS, 3), c(Rank.FIVE, Suit.HEARTS, 4), c(Rank.FIVE, Suit.DIAMONDS, 5), c(Rank.SEVEN, Suit.CLUBS, 6), c(Rank.EIGHT, Suit.CLUBS, 7))
        assertEquals(1, requireNotNull(GameAdvisor.plan(position(low), Difficulty.VERY_HARD)).discardCardID)
        val run = meld((3..5).map { c(Rank.fromValue(it), Suit.SPADES, it + 17) })
        val threes = meld(listOf(Suit.HEARTS, Suit.CLUBS, Suit.SPADES).mapIndexed { i, suit -> c(Rank.THREE, suit, i + 23) }, MeldKind.SET); val fourth = c(Rank.THREE, Suit.DIAMONDS, 8)
        for ((hand, table) in listOf(low to listOf(run), (low.drop(1) + fourth) to listOf(threes), (low + fourth) to listOf(run, threes))) {
            val game = position(hand, table = table); val plan = requireNotNull(GameAdvisor.plan(game, Difficulty.VERY_HARD)); val discarded = hand.first { it.id == plan.discardCardID }
            game.preview(plan); assertFalse(table.any { runCatching { MeldValidator.extending(it, listOf(discarded)) }.isSuccess })
        }
    }
    @Test fun veryHardDoesNotHandOverTheExactCardForATableJoker() {
        val run = Meld(kind = MeldKind.RUN, slots = listOf(
            MeldSlot(c(Rank.JACK, Suit.HEARTS, 20), CardFace(Rank.JACK, Suit.HEARTS)),
            MeldSlot(Card.joker(104), CardFace(Rank.QUEEN, Suit.HEARTS)),
            MeldSlot(c(Rank.KING, Suit.HEARTS, 21), CardFace(Rank.KING, Suit.HEARTS))), ownerIndex = 1, runStart = 11)
        val hand = listOf(c(Rank.QUEEN, Suit.HEARTS, 1), c(Rank.TWO, Suit.CLUBS, 2), c(Rank.THREE, Suit.DIAMONDS, 3), c(Rank.FOUR, Suit.SPADES, 4), c(Rank.SIX, Suit.CLUBS, 5))
        assertEquals(1, requireNotNull(GameAdvisor.plan(position(hand, open = true), Difficulty.VERY_HARD)).discardCardID)
        val game = position(hand, open = true, table = listOf(run)); val plan = requireNotNull(GameAdvisor.plan(game, Difficulty.VERY_HARD))
        assertNotEquals(1, plan.discardCardID); game.preview(plan)
    }
}
