package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class RoundContractTest {
    private val deck = Deck.standard()
    private fun card(rank: Int, suit: Suit, blue: Boolean = false): Card = deck.first {
        it.rank?.rawValue == rank && it.suit == suit && it.deckColor == if (blue) DeckColor.BLUE else DeckColor.RED
    }
    private fun run(ranks: IntRange, suit: Suit) = ranks.map { card(it, suit) }
    private fun group(cards: List<Card>, kind: MeldKind = MeldKind.RUN): Meld =
        requireNotNull(MeldValidator.options(cards).firstOrNull { it.kind == kind })
    private fun position(hand: List<Card>, contract: RoundContract = RoundContract.Konkan(),
                         progress: RoundProgress = RoundProgress(), table: List<Meld> = emptyList(),
                         discard: List<Card> = emptyList(), phase: TurnPhase = TurnPhase.ACTION,
                         mixedLosers: Boolean = false): Game {
        val used = (hand + discard + table.flatMap { it.cards }).map { it.id }.toMutableSet()
        val opponents = if (mixedLosers) listOf(
            Player(1, "Closed", listOf(Card.joker(105))),
            Player(2, "Opened", listOf(card(8, Suit.DIAMONDS), card(13, Suit.CLUBS)), true, true))
        else listOf(Player(1, "Opponent", deck.filterNot { it.id in used }.take(2)))
        used += opponents.flatMap { it.hand }.map { it.id }
        return Game(GameState(listOf(Player(0, "Konkan", hand, contract = contract, roundProgress = progress)) + opponents,
            stock = deck.filterNot { it.id in used }, discard = discard, table = table, phase = phase))
    }
    private fun conserved(game: Game) {
        val state = game.state
        val all = state.players.flatMap { it.hand } + state.stock + state.discard + (state.table + state.finishedMelds).flatMap { it.cards }
        assertEquals(106, all.size); assertEquals(106, all.map { it.id }.toSet().size)
    }
    private fun opponentTurn(game: Game) {
        assertEquals(1, game.state.currentPlayerIndex)
        game.draw(DrawSource.STOCK)
        game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand.last().id))
        assertEquals(0, game.state.currentPlayerIndex)
    }
    private fun reject(code: GameErrorCode, game: Game, plan: TurnPlan) {
        val before = game.state
        fails(code) { game.submit(plan) }
        assertEquals(before, game.state)
    }

    @Test fun contractsAreInjectedWithoutChangingDealAndDefaultToStandard() {
        val plain = Game(seed = 73)
        val injected = Game(seed = 73, roundContracts = listOf(RoundContract.Konkan(3), RoundContract.Standard))
        assertEquals(listOf(RoundContract.Standard, RoundContract.Standard), plain.state.players.map { it.contract })
        assertEquals(plain.state.players.map { it.hand }, injected.state.players.map { it.hand })
        assertEquals(plain.state.stock, injected.state.stock)
        assertEquals(3, injected.state.players[0].contract.maxDiscardPickups)
        assertEquals(listOf(RoundProgress(), RoundProgress()), injected.state.players.map { it.roundProgress })
        fails(GameErrorCode.INVALID_ROUND_CONTRACT) { Game(roundContracts = listOf(RoundContract.Konkan())) }
        fails(GameErrorCode.INVALID_ROUND_CONTRACT) { Game(roundContracts = listOf(RoundContract.Konkan(-1), RoundContract.Standard)) }
        fails(GameErrorCode.INVALID_ROUND_CONTRACT) { Game(roundContracts = listOf(RoundContract.Konkan(ta7shiAllowance = 2), RoundContract.Standard)) }
    }

    @Test fun threeDiscardPickupsPersistAcrossRealTurnsAndFourthDoesNotConsumeStock() {
        val game = position(run(1..13, Suit.HEARTS) + card(1, Suit.HEARTS, true), RoundContract.Konkan(3),
            discard = listOf(card(13, Suit.SPADES)), phase = TurnPhase.DRAW)
        for (count in 1..3) {
            val thrown = game.state.currentPlayer.hand.first()
            game.draw(DrawSource.DISCARD); game.submit(TurnPlan(discardCardID = thrown.id))
            assertEquals(count, game.state.players[0].roundProgress.discardPickups)
            assertFalse(game.state.players[0].isOpen)
            opponentTurn(game); conserved(game)
        }
        val before = game.state
        fails(GameErrorCode.DISCARD_PICKUP_LIMIT) { game.draw(DrawSource.DISCARD) }
        assertEquals(before, game.state)
        val stockTop = game.state.stock.last()
        game.draw(DrawSource.STOCK)
        assertEquals(3, game.state.currentPlayer.roundProgress.discardPickups)
        assertTrue(game.state.currentPlayer.hand.contains(stockTop)); conserved(game)
    }

    @Test fun unlimitedKonkanAllowsMoreThanThreePublicPickups() {
        val game = position(run(1..13, Suit.HEARTS) + card(1, Suit.HEARTS, true),
            discard = listOf(card(13, Suit.SPADES)), phase = TurnPhase.DRAW)
        for (count in 1..6) {
            val thrown = game.state.currentPlayer.hand.first()
            game.draw(DrawSource.DISCARD); game.submit(TurnPlan(discardCardID = thrown.id))
            assertEquals(count, game.state.players[0].roundProgress.discardPickups)
            opponentTurn(game)
        }
        conserved(game)
    }

    @Test fun undoPublicDrawRefundsPickupAndFailedThrowKeepsTheAcceptedDrawAtomic() {
        val pickup = card(13, Suit.DIAMONDS)
        val game = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Konkan(3),
            RoundProgress(discardPickups = 2), discard = listOf(pickup), phase = TurnPhase.DRAW)
        val before = game.state
        game.draw(DrawSource.DISCARD)
        assertEquals(3, game.state.currentPlayer.roundProgress.discardPickups)
        reject(GameErrorCode.DISCARD_PICKUP_THROWN_BACK, game, TurnPlan(discardCardID = pickup.id))
        game.undoDraw(); assertEquals(before, game.state)
        game.draw(DrawSource.DISCARD); game.submit(TurnPlan(discardCardID = card(2, Suit.CLUBS).id))
        assertTrue(game.state.players[0].hand.contains(pickup)); assertFalse(game.state.players[0].isOpen)
        assertEquals(3, game.state.players[0].roundProgress.discardPickups)
    }

    @Test fun emptyDiscardDoesNotConsumePickupAllowance() {
        val game = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Konkan(3),
            RoundProgress(discardPickups = 2), phase = TurnPhase.DRAW)
        val before = game.state
        fails(GameErrorCode.EMPTY_PILE) { game.draw(DrawSource.DISCARD) }
        assertEquals(before, game.state)
    }

    @Test fun layoutAcceptsTenPlusFourRunOrSetAndThirteenOnlyAfterOneTa7shi() {
        val ten = group(run(2..11, Suit.HEARTS)); val fourRun = group(run(5..8, Suit.CLUBS))
        val fourSet = group(Suit.entries.map { card(13, it) }, MeldKind.SET)
        val three = group(run(5..7, Suit.CLUBS))
        assertTrue(KonkanLayout.isValid(listOf(ten, fourRun)))
        assertTrue(KonkanLayout.isValid(listOf(ten, fourSet)))
        assertFalse(KonkanLayout.isValid(listOf(ten, three)))
        assertTrue(KonkanLayout.isValid(listOf(ten, three), 1))
        assertFalse(KonkanLayout.isValid(listOf(ten, fourRun), 1))
        assertFalse(KonkanLayout.isValid(listOf(ten, three), 2))
        val dividedTen = listOf(group(run(2..5, Suit.HEARTS)), group(run(6..8, Suit.HEARTS)), group(run(9..11, Suit.HEARTS)))
        assertTrue(KonkanLayout.isValid(dividedTen + fourRun))
    }

    @Test fun layoutRejectsSevenPlusSevenSingleLongRunAndRepeatedPhysicalCards() {
        assertFalse(KonkanLayout.isValid(listOf(group(run(2..8, Suit.HEARTS)), group(run(2..8, Suit.CLUBS)))))
        assertFalse(KonkanLayout.isValid(listOf(group(run(1..13, Suit.HEARTS) + card(1, Suit.HEARTS, true)))))
        assertFalse(KonkanLayout.isValid(listOf(group(run(2..11, Suit.HEARTS)), group(run(5..8, Suit.HEARTS)))))
    }

    @Test fun layoutRejectsOneAndTwoCardGroupsEvenWithFourteenTotalCards() {
        val ten = run(2..11, Suit.HEARTS); val four = group(run(5..8, Suit.CLUBS))
        for (smallCount in 1..2) {
            val small = Meld(kind = MeldKind.RUN, slots = ten.take(smallCount).map { MeldSlot(it, it.face!!) })
            val rest = group(ten.drop(smallCount))
            assertFalse(KonkanLayout.isValid(listOf(small, rest, four)))
        }
    }

    @Test fun partialNewMeldMayBePreviewedButCannotBeCommitted() {
        val ten = group(run(2..11, Suit.HEARTS)); val four = run(5..8, Suit.CLUBS); val spare = card(2, Suit.SPADES)
        val game = position(ten.cards + four + spare); val before = game.state
        val draft = game.preview(listOf(TurnAction.Meld(ten)))
        assertEquals(5, draft.players[0].hand.size); assertTrue(draft.players[0].isOpen)
        assertEquals(before, game.state)
        reject(GameErrorCode.KONKAN_REQUIRES_FINISH, game, TurnPlan(listOf(TurnAction.Meld(ten)), spare.id))
    }

    @Test fun wrongCompleteLayoutIsRejectedWithoutMovingAnyCards() {
        val groups = listOf(group(run(2..8, Suit.HEARTS)), group(run(2..8, Suit.CLUBS))); val spare = card(2, Suit.SPADES)
        val game = position(groups.flatMap { it.cards } + spare)
        reject(GameErrorCode.INVALID_KONKAN_LAYOUT, game, TurnPlan(groups.map { TurnAction.Meld(it) }, spare.id))
    }

    @Test fun completeLayoutStillNeedsOpeningFiftyOneAndFinalDiscard() {
        val groups = listOf(false, true).flatMap { blue -> listOf(
            group(Suit.entries.map { card(2, it, blue) }, MeldKind.SET),
            group(listOf(Suit.HEARTS, Suit.CLUBS, Suit.SPADES).map { card(3, it, blue) }, MeldKind.SET)) }
        assertTrue(KonkanLayout.isValid(groups)); assertEquals(34, groups.sumOf { it.points })
        val spare = card(13, Suit.DIAMONDS); val low = position(groups.flatMap { it.cards } + spare)
        reject(GameErrorCode.OPENING_REQUIRED, low, TurnPlan(groups.map { TurnAction.Meld(it) }, spare.id))
        val valid = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..8, Suit.CLUBS)))
        val noDiscard = position(valid.flatMap { it.cards })
        reject(GameErrorCode.LEAVE_ONE_TO_DISCARD, noDiscard, TurnPlan(valid.map { TurnAction.Meld(it) }, valid[0].cards[0].id))
    }

    @Test fun onePreOpeningTa7shiCanCommitButSecondAndBatchAddsAreAtomicFailures() {
        val existing = group(run(5..7, Suit.DIAMONDS)); val eight = card(8, Suit.DIAMONDS); val nine = card(9, Suit.DIAMONDS); val spare = card(2, Suit.CLUBS)
        val game = position(listOf(eight, nine, spare, card(3, Suit.SPADES)), table = listOf(existing))
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, game, TurnPlan(listOf(TurnAction.Add(listOf(eight.id, nine.id), existing.id)), spare.id))
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, game, TurnPlan(listOf(TurnAction.Add(listOf(eight.id), existing.id), TurnAction.Add(listOf(nine.id), existing.id)), spare.id))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(eight.id), existing.id)), spare.id))
        assertFalse(game.state.players[0].isOpen); assertEquals(1, game.state.players[0].roundProgress.usedPreOpeningTa7shi)
        assertEquals(4, game.state.table[0].cards.size)
        opponentTurn(game); game.draw(DrawSource.STOCK)
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, game, TurnPlan(listOf(TurnAction.Add(listOf(nine.id), existing.id)), card(3, Suit.SPADES).id))
        conserved(game)
    }

    @Test fun zeroAllowanceAndNewlyStagedMeldAreNotEligibleForEarlyTa7shi() {
        val existing = group(run(5..7, Suit.DIAMONDS)); val eight = card(8, Suit.DIAMONDS); val spare = card(2, Suit.SPADES)
        val disabled = position(listOf(eight, spare, card(3, Suit.CLUBS)), RoundContract.Konkan(ta7shiAllowance = 0), table = listOf(existing))
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, disabled, TurnPlan(listOf(TurnAction.Add(listOf(eight.id), existing.id)), spare.id))
        val fresh = group(run(2..4, Suit.HEARTS)); val newTarget = position(fresh.cards + listOf(card(5, Suit.HEARTS), spare))
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, newTarget, TurnPlan(listOf(TurnAction.Meld(fresh), TurnAction.Add(listOf(card(5, Suit.HEARTS).id), fresh.id)), spare.id))
    }

    @Test fun failedInvalidAddDoesNotSpendTheOneCardAllowance() {
        val existing = group(run(5..7, Suit.DIAMONDS)); val wrong = card(10, Suit.DIAMONDS); val eight = card(8, Suit.DIAMONDS); val spare = card(2, Suit.SPADES)
        val game = position(listOf(wrong, eight, spare), table = listOf(existing)); val before = game.state
        fails(GameErrorCode.INVALID_MELD) { game.submit(TurnPlan(listOf(TurnAction.Add(listOf(wrong.id), existing.id)), spare.id)) }
        assertEquals(before, game.state)
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(eight.id), existing.id)), spare.id))
        assertEquals(1, game.state.players[0].roundProgress.usedPreOpeningTa7shi)
    }

    @Test fun jokerSwapCannotBeUsedAsTheAllowedKonkanTa7shi() {
        val joker = Card.joker(104)
        val target = Meld(kind = MeldKind.RUN, slots = listOf(
            MeldSlot(card(5, Suit.DIAMONDS), card(5, Suit.DIAMONDS).face!!),
            MeldSlot(joker, card(6, Suit.DIAMONDS).face!!),
            MeldSlot(card(7, Suit.DIAMONDS), card(7, Suit.DIAMONDS).face!!)))
        val spare = card(2, Suit.SPADES); val game = position(listOf(card(6, Suit.DIAMONDS), spare, card(3, Suit.CLUBS)), table = listOf(target))
        reject(GameErrorCode.KONKAN_TA7SHI_UNAVAILABLE, game, TurnPlan(listOf(TurnAction.Swap(card(6, Suit.DIAMONDS).id, target.id, joker.id)), spare.id))
    }

    @Test fun thirteenCardKonkanAfterAnEarlierTurnAddIsNotALegacyPerfectWin() {
        val groups = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..7, Suit.CLUBS)))
        val existing = group(run(5..7, Suit.DIAMONDS)); val early = card(8, Suit.DIAMONDS); val spare = card(2, Suit.SPADES)
        val game = position(groups.flatMap { it.cards } + listOf(early, spare), table = listOf(existing))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(early.id), existing.id)), spare.id))
        assertEquals(13, game.state.players[0].hand.size)
        opponentTurn(game); game.draw(DrawSource.STOCK)
        val last = game.state.currentPlayer.hand.last()
        game.submit(TurnPlan(groups.map { TurnAction.Meld(it) }, last.id, true))
        val result = requireNotNull(game.state.result)
        assertTrue(result.isKonkan); assertFalse(result.isPerfect); assertEquals(listOf(0, 100), result.penalties)
        assertEquals(1, game.state.players[0].roundProgress.usedPreOpeningTa7shi)
        assertEquals(last, game.state.discard.last()); conserved(game)
    }

    @Test fun finishingTa7shiCanComeBeforeOrAfterTheNewMelds() {
        val groups = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..7, Suit.CLUBS)))
        val existing = group(run(5..7, Suit.DIAMONDS)); val early = card(8, Suit.DIAMONDS); val spare = card(2, Suit.SPADES)
        val add = TurnAction.Add(listOf(early.id), existing.id); val lays = groups.map { TurnAction.Meld(it) }
        for (actions in listOf(listOf(add) + lays, lays + add)) {
            val game = position(groups.flatMap { it.cards } + listOf(early, spare), table = listOf(existing))
            game.submit(TurnPlan(actions, spare.id, true))
            assertTrue(requireNotNull(game.state.result).isKonkan); assertFalse(requireNotNull(game.state.result).isPerfect)
            assertEquals(listOf(0, 100), game.state.result?.penalties); conserved(game)
        }
    }

    @Test fun fourteenCardContractFinishDoesNotChangeLegacyPerfectBonusRules() {
        val groups = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..8, Suit.CLUBS))); val spare = card(2, Suit.SPADES)
        for (declares in listOf(false, true)) {
            val game = position(groups.flatMap { it.cards } + spare, mixedLosers = true)
            game.submit(TurnPlan(groups.map { TurnAction.Meld(it) }, spare.id, declares))
            assertEquals(TurnPhase.FINISHED, game.state.phase); assertTrue(requireNotNull(game.state.result).isKonkan)
            assertEquals(declares, game.state.result?.isPerfect)
            assertEquals(listOf(0, if (declares) 200 else 100, 18), game.state.result?.penalties)
            conserved(game)
        }
    }

    @Test fun standardPlayersStillMayOpenPartiallyAndFinishWithOtherLayouts() {
        val ten = group(run(2..11, Suit.HEARTS)); val spare = card(2, Suit.SPADES)
        val opening = position(ten.cards + run(5..8, Suit.CLUBS) + spare, RoundContract.Standard)
        opening.submit(TurnPlan(listOf(TurnAction.Meld(ten)), spare.id))
        assertTrue(opening.state.players[0].isOpen); assertNull(opening.state.result)
        val groups = listOf(group(run(2..8, Suit.HEARTS)), group(run(2..8, Suit.CLUBS)))
        val finish = position(groups.flatMap { it.cards } + spare, RoundContract.Standard)
        finish.submit(TurnPlan(groups.map { TurnAction.Meld(it) }, spare.id, true))
        assertTrue(requireNotNull(finish.state.result).isPerfect); assertFalse(requireNotNull(finish.state.result).isKonkan)
        val closedPickup = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Standard,
            discard = listOf(card(13, Suit.DIAMONDS)), phase = TurnPhase.DRAW)
        closedPickup.draw(DrawSource.DISCARD)
        reject(GameErrorCode.DISCARD_MUST_OPEN, closedPickup, TurnPlan(discardCardID = card(2, Suit.CLUBS).id))
    }
    @Test fun declarationBindsBeforeDrawAndSurvivesUndoWithoutChangingCards() {
        val game = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Standard,
            discard = listOf(card(13, Suit.DIAMONDS)), phase = TurnPhase.DRAW)
        val hand = game.state.currentPlayer.hand; val stock = game.state.stock; val discard = game.state.discard
        game.declareKonkan(0, 3)
        assertEquals(RoundContract.Konkan(3), game.state.currentPlayer.contract)
        assertEquals(hand, game.state.currentPlayer.hand); assertEquals(stock, game.state.stock); assertEquals(discard, game.state.discard)
        val bound = game.state
        fails(GameErrorCode.INVALID_KONKAN_DECLARATION) { game.declareKonkan(0) }
        assertEquals(bound, game.state)
        game.draw(DrawSource.DISCARD); game.undoDraw(); assertEquals(bound, game.state)
    }

    @Test fun starterMayDeclareBeforeItsMandatoryFirstDiscard() {
        val game = Game(seed = 8)
        game.declareKonkan(0)
        assertTrue(game.state.mustDiscardToStart); assertEquals(15, game.state.currentPlayer.hand.size)
        game.submit(TurnPlan(discardCardID = game.state.currentPlayer.hand[0].id))
        assertTrue(game.state.players[0].contract.requiresKonkan)
        assertFalse(game.state.mustDiscardToStart); assertEquals(1, game.state.currentPlayerIndex)
    }

    @Test fun lateOutOfTurnOrPreviouslyOpenedDeclarationsAreRejectedAtomically() {
        val base = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Standard, phase = TurnPhase.DRAW)
        val wrongSeat = base.copy(); val before = wrongSeat.state
        fails(GameErrorCode.INVALID_KONKAN_DECLARATION) { wrongSeat.declareKonkan(1) }
        assertEquals(before, wrongSeat.state)
        val afterStock = base.copy(); afterStock.draw(DrawSource.STOCK); val drawn = afterStock.state
        fails(GameErrorCode.INVALID_KONKAN_DECLARATION) { afterStock.declareKonkan(0) }
        assertEquals(drawn, afterStock.state)
        for (flag in 0..3) {
            var state = base.state
            val player = state.players[0]
            state = when(flag) {
                0 -> state.copy(players = listOf(player.copy(isOpen = true)) + state.players.drop(1))
                1 -> state.copy(players = listOf(player.copy(hasLaidCards = true)) + state.players.drop(1))
                2 -> state.copy(players = listOf(player.copy(roundProgress = RoundProgress(usedPreOpeningTa7shi = 1))) + state.players.drop(1))
                else -> state.copy(phase = TurnPhase.FINISHED)
            }
            val game = Game(state); val original = game.state
            fails(GameErrorCode.INVALID_KONKAN_DECLARATION) { game.declareKonkan(0) }
            assertEquals(original, game.state)
        }
    }

    @Test fun contractAdvisorFindsTenPlusFourInsteadOfInvalidSingleFourteenRun() {
        val hearts = run(1..13, Suit.HEARTS) + card(1, Suit.HEARTS, true)
        val game = position(hearts + card(2, Suit.SPADES))
        val plan = requireNotNull(GameAdvisor.handPlan(game))
        assertTrue(requireNotNull(game.preview(plan).result).isKonkan)
        val groups = plan.actions.filterIsInstance<TurnAction.Meld>().map { it.meld }
        assertTrue(KonkanLayout.isValid(groups)); assertTrue(groups.size > 1)
    }

    @Test fun allAdvisorLevelsFallbackLegallyWithoutCommittingPartialKonkanMelds() {
        val game = position(run(2..11, Suit.HEARTS) + listOf(card(2, Suit.SPADES), card(9, Suit.DIAMONDS)))
        assertNull(GameAdvisor.handPlan(game)); val before = game.state
        for (level in Difficulty.entries) {
            val plan = requireNotNull(GameAdvisor.plan(game, level)); val next = game.preview(plan)
            assertNull(next.result); assertTrue(plan.actions.none { it is TurnAction.Meld })
            assertEquals(game.state.players[0].hand.size - 1, next.players[0].hand.size)
        }
        assertEquals(before, game.state)
    }

    @Test fun advisorPreservesAnAlreadyCompletePrefixAndFindsFinishAfterEarlyAdd() {
        val fourGroups = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..8, Suit.CLUBS))); val spare = card(2, Suit.SPADES)
        val complete = position(fourGroups.flatMap { it.cards } + spare); val prefix = fourGroups.map { TurnAction.Meld(it) }
        val ready = requireNotNull(GameAdvisor.handPlan(complete, prefix))
        assertEquals(prefix, ready.actions); assertTrue(requireNotNull(complete.preview(ready).result).isKonkan)
        val threeGroups = listOf(group(run(2..11, Suit.HEARTS)), group(run(5..7, Suit.CLUBS)))
        val existing = group(run(5..7, Suit.DIAMONDS)); val early = card(8, Suit.DIAMONDS)
        val game = position(threeGroups.flatMap { it.cards } + listOf(early, spare), table = listOf(existing))
        val add = TurnAction.Add(listOf(early.id), existing.id)
        val finish = requireNotNull(GameAdvisor.handPlan(game, listOf(add)))
        assertEquals(add, finish.actions.first()); assertTrue(requireNotNull(game.preview(finish).result).isKonkan)
        for (level in Difficulty.entries) assertTrue(requireNotNull(game.preview(requireNotNull(GameAdvisor.plan(game, level))).result).isKonkan)
    }

    @Test fun advisorDeclinesPublicPickupWhenContractLimitIsSpent() {
        val game = position(run(2..10, Suit.HEARTS) + listOf(card(2, Suit.SPADES), card(9, Suit.DIAMONDS)),
            RoundContract.Konkan(3), RoundProgress(discardPickups = 3), discard = listOf(card(11, Suit.HEARTS)), phase = TurnPhase.DRAW)
        for (level in Difficulty.entries) assertFalse(GameAdvisor.drawsDiscard(game, level))
        assertFalse(GameAdvisor.prefersDiscard(game))
    }

    @Test fun undoCannotReopenDeclarationWindowButNextTurnCan() {
        val game = position(listOf(card(2, Suit.CLUBS), card(9, Suit.SPADES)), RoundContract.Standard,
            discard = listOf(card(13, Suit.DIAMONDS)), phase = TurnPhase.DRAW)
        game.draw(DrawSource.DISCARD); game.undoDraw()
        val before = game.state; val copy = game.copy()
        fails(GameErrorCode.INVALID_KONKAN_DECLARATION) { copy.declareKonkan(0) }
        assertEquals(before, copy.state)
        game.draw(DrawSource.STOCK); game.submit(TurnPlan(discardCardID = card(2, Suit.CLUBS).id))
        opponentTurn(game); game.declareKonkan(0, 3)
        assertTrue(game.state.currentPlayer.contract.requiresKonkan)
    }

    @Test fun newKonkanFourCardSetStaysFaceUpWithOnlyTheFinalCardDiscarded() {
        val groups = listOf(group(run(2..11, Suit.HEARTS)), group(Suit.entries.map { card(12, it) }, MeldKind.SET))
        val spare = card(2, Suit.SPADES); val game = position(groups.flatMap { it.cards } + spare)
        game.submit(TurnPlan(groups.map { TurnAction.Meld(it) }, spare.id, true))
        assertTrue(requireNotNull(game.state.result).isKonkan); assertEquals(2, game.state.table.size)
        assertTrue(game.state.table.any { it.kind == MeldKind.SET && it.cards.size == 4 })
        assertEquals(listOf(spare), game.state.discard); conserved(game)
    }

    @Test fun konkanEarlyAddStillCollectsAnExistingNormalSetWhenItCompletes() {
        val queens = listOf(card(12, Suit.HEARTS), card(12, Suit.CLUBS), card(12, Suit.SPADES))
        val existing = group(queens, MeldKind.SET).copy(ownerIndex = 1)
        val fourth = card(12, Suit.DIAMONDS); val spare = card(2, Suit.SPADES)
        val game = position(listOf(fourth, spare, card(9, Suit.DIAMONDS)), table = listOf(existing))
        game.submit(TurnPlan(listOf(TurnAction.Add(listOf(fourth.id), existing.id)), spare.id))
        assertTrue(game.state.table.isEmpty())
        assertEquals((queens + fourth).map { it.id }.toSet(), game.state.discard.dropLast(1).map { it.id }.toSet())
        assertEquals(spare, game.state.discard.last()); assertEquals(1, game.state.players[0].roundProgress.usedPreOpeningTa7shi)
        conserved(game)
    }

}
