package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

class MatchRulesTest {
    private fun players(leaderPoints: Int, count: Int = 4): List<Player> {
        val ranks = if (leaderPoints == 50) listOf(10, 11, 12, 13, 1) else listOf(9, 11, 12, 13, 1)
        val leader = ranks.mapIndexed { i, rank -> Card(200 + i, Rank.fromValue(rank), Suit.HEARTS) }
        return List(count) { Player(it, "Seat $it", if (it == 0) leader else emptyList()) }
    }

    @Test fun defaultEightRoundsReserveTheFinalTwoForSpecialRules() {
        for (round in 1..6) {
            val policy = MatchRound(MatchConfiguration.STANDARD, round, listOf(200, 250, 320, 400))
            assertEquals(MatchRoundKind.REGULAR, policy.kind)
            assertEquals(List(4) { MatchRole.STANDARD }, policy.roles)
            assertEquals(3, policy.dealBatchSize); assertNull(policy.guaranteedSide)
        }
        val extra = MatchRound(MatchConfiguration.STANDARD, 7, listOf(200, 250, 320, 400))
        assertEquals(MatchRoundKind.EXTRA_KONKAN, extra.kind)
        assertEquals(listOf(MatchRole.STANDARD, MatchRole.EXTRA_OPTIONAL, MatchRole.EXTRA_OPTIONAL, MatchRole.EXTRA_OPTIONAL), extra.roles)
        assertEquals(List(4) { RoundContract.Standard }, extra.initialContracts)
        assertFalse(extra.canDeclareKonkan(0)); assertTrue(extra.canDeclareKonkan(3)); assertEquals(3, extra.dealBatchSize)
        assertEquals(MatchRoundKind.FINAL_KONKAN, MatchRound(MatchConfiguration.STANDARD, 8, listOf(200, 250, 320, 400)).kind)
    }

    @Test fun fiveRoundSelectionMovesSpecialRoundsToFourAndFive() {
        val configuration = MatchConfiguration(roundCount = 5)
        assertEquals(MatchRoundKind.REGULAR, MatchRound(configuration, 3, listOf(0, 100)).kind)
        assertEquals(MatchRoundKind.EXTRA_KONKAN, MatchRound(configuration, 4, listOf(0, 100)).kind)
        assertEquals(MatchRoundKind.FINAL_KONKAN, MatchRound(configuration, 5, listOf(0, 100)).kind)
    }

    @Test fun oneRoundPointsMatchAndStandaloneKonkanHaveDifferentContracts() {
        val points = MatchRound(MatchConfiguration(roundCount = 1), 1, listOf(0, 0))
        assertEquals(MatchRoundKind.REGULAR, points.kind)
        assertEquals(listOf(MatchRole.STANDARD, MatchRole.STANDARD), points.roles)
        assertEquals(listOf(RoundContract.Standard, RoundContract.Standard), points.initialContracts)
        assertNull(points.guaranteedSide)
        assertFalse(points.canDeclareKonkan(0)); assertFalse(points.canDeclareKonkan(1))
        val standalone = MatchRound(MatchConfiguration(mode = MatchMode.SINGLE_KONKAN), 1, listOf(0, 0, 0))
        assertEquals(MatchRoundKind.SINGLE_KONKAN, standalone.kind)
        assertEquals(List(3) { MatchRole.FORCED_KONKAN }, standalone.roles)
        assertTrue(standalone.initialContracts.all { it.requiresKonkan }); assertNull(standalone.guaranteedSide)
        assertEquals(3, points.dealBatchSize); assertEquals(2, standalone.dealBatchSize)
        assertFalse(standalone.canDeclareKonkan(1))
        val normalPlayers = List(2) { Player(it, "Seat $it", emptyList()) }
        for (finisher in 0..1) {
            val penalties = List(2) { if (it == finisher) 0 else 100 }
            val outcome = points.resolve(RoundResult(finisher, false, penalties), normalPlayers)
            assertEquals(finisher, outcome.winnerSide)
            assertEquals(penalties, outcome.penalties)
            assertNull(outcome.pointsChallengeSucceeded)
        }
    }

    @Test fun finalRolesUseInclusiveHundredPointGapBoundary() {
        val policy = MatchRound(MatchConfiguration.STANDARD, 8, listOf(200, 300, 301, 400))
        assertEquals(0, policy.guaranteedSide)
        assertEquals(listOf(0, 100, 101, 200), policy.gaps)
        assertEquals(listOf(MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL, MatchRole.FORCED_KONKAN, MatchRole.FORCED_KONKAN), policy.roles)
        assertEquals(listOf(false, false, true, true), policy.initialContracts.map { it.requiresKonkan })
        assertTrue(policy.canDeclareKonkan(1)); assertFalse(policy.canDeclareKonkan(0)); assertFalse(policy.canDeclareKonkan(2))
        assertFalse(policy.canDeclareKonkan(-1)); assertFalse(policy.canDeclareKonkan(4))
    }

    @Test fun fiftyPointChallengeSucceedsExactlyAtFiftyAndFailsAtFortyNine() {
        val policy = MatchRound(MatchConfiguration.STANDARD, 8, listOf(200, 250, 320, 400))
        val result = RoundResult(1, false, listOf(100, 0, 100, 100))
        for (points in listOf(49, 50)) {
            val outcome = policy.resolve(result, players(points))
            assertEquals(if (points == 50) 1 else 0, outcome.winnerSide)
            assertEquals(points == 50, outcome.pointsChallengeSucceeded)
            assertEquals(listOf(100, 0, 100, 100), outcome.penalties)
        }
    }

    @Test fun konkanWinsOutrightAndGuaranteeWinsWhenItFinishes() {
        val policy = MatchRound(MatchConfiguration.STANDARD, 8, listOf(200, 250, 320, 400))
        val konkan = policy.resolve(RoundResult(2, false, listOf(100, 100, 0, 100), true), players(49))
        assertEquals(2, konkan.winnerSide); assertNull(konkan.pointsChallengeSucceeded)
        val guaranteed = policy.resolve(RoundResult(0, false, listOf(0, 100, 100, 100)), players(49))
        assertEquals(0, guaranteed.winnerSide); assertNull(guaranteed.pointsChallengeSucceeded)
    }

    @Test fun regularAndExtraRoundsDoNotEndTheWholeMatch() {
        for (number in listOf(1, 7)) {
            val policy = MatchRound(MatchConfiguration.STANDARD, number, listOf(200, 250))
            val outcome = policy.resolve(RoundResult(1, true, listOf(200, 0), true), players(49, 2))
            assertNull(outcome.winnerSide); assertNull(outcome.pointsChallengeSucceeded)
            assertEquals(listOf(200, 0), outcome.penalties)
        }
    }

    @Test fun oppositeTeamsDetermineRolesFromTheirCombinedScores() {
        val configuration = MatchConfiguration(roundCount = 5, teams = MatchTeams.OPPOSITE_PAIRS)
        val extra = MatchRound(configuration, 4, listOf(60, 110, 140, 140))
        assertEquals(listOf(MatchRole.STANDARD, MatchRole.EXTRA_OPTIONAL, MatchRole.STANDARD, MatchRole.EXTRA_OPTIONAL), extra.roles)
        val final = MatchRound(configuration, 5, listOf(60, 110, 140, 140))
        assertEquals(0, final.guaranteedSide); assertEquals(listOf(0, 50, 0, 50), final.gaps)
        assertEquals(listOf(MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL, MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL), final.roles)
        val forced = MatchRound(configuration, 5, listOf(60, 160, 140, 141))
        assertEquals(listOf(MatchRole.GUARANTEED, MatchRole.FORCED_KONKAN, MatchRole.GUARANTEED, MatchRole.FORCED_KONKAN), forced.roles)
    }

    @Test fun eitherPartnerFinishingZerosBothPartnersAndWinsTheStandaloneGame() {
        val configuration = MatchConfiguration(mode = MatchMode.SINGLE_KONKAN, teams = MatchTeams.OPPOSITE_PAIRS)
        val policy = MatchRound(configuration, 1, listOf(0, 0, 0, 0))
        for (finisher in 0..3) {
            val outcome = policy.resolve(RoundResult(finisher, false, listOf(40, 100, 18, 9), true), players(49))
            assertEquals(finisher % 2, outcome.winnerSide)
            assertEquals(if (finisher % 2 == 0) listOf(0, 100, 0, 0) else listOf(100, 0, 0, 0), outcome.penalties)
            assertEquals(if (finisher % 2 == 0) listOf(0, 100) else listOf(100, 0), outcome.sidePenalties)
        }
    }

    @Test fun teamPointsChallengeAddsBothGuaranteedPartnersRemainingCards() {
        val policy = MatchRound(MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS), 8, listOf(60, 110, 140, 140))
        for (total in listOf(49, 50)) {
            val seats = players(49).toMutableList()
            seats[0] = seats[0].copy(hand = listOf(Card(300, Rank.KING, Suit.HEARTS), Card(301, Rank.TEN, Suit.HEARTS), Card(302, Rank.FIVE, Suit.HEARTS)))
            seats[2] = seats[2].copy(hand = listOf(Card(303, Rank.KING, Suit.CLUBS), Card(304, Rank.TEN, Suit.CLUBS), Card(305, if (total == 50) Rank.FIVE else Rank.FOUR, Suit.CLUBS)))
            val outcome = policy.resolve(RoundResult(3, false, listOf(100, 18, 100, 0)), seats)
            assertEquals(if (total == 50) 1 else 0, outcome.winnerSide)
            assertEquals(total == 50, outcome.pointsChallengeSucceeded)
            assertEquals(listOf(100, 0, 0, 0), outcome.penalties)
            assertEquals(listOf(100, 0), outcome.sidePenalties)
        }
    }

    @Test fun tiedLeadersUseTheFirstStableSideWithoutInventingForcedGaps() {
        val extra = MatchRound(MatchConfiguration.STANDARD, 7, listOf(200, 200, 200, 200))
        assertEquals(List(4) { MatchRole.STANDARD }, extra.roles)
        val final = MatchRound(MatchConfiguration.STANDARD, 8, listOf(200, 200, 200, 200))
        assertEquals(0, final.guaranteedSide); assertEquals(listOf(0, 0, 0, 0), final.gaps)
        assertEquals(listOf(MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL, MatchRole.POINTS_OPTIONAL, MatchRole.POINTS_OPTIONAL), final.roles)
        val teams = MatchRound(MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS), 8, listOf(60, 110, 140, 90))
        assertEquals(0, teams.guaranteedSide)
        assertEquals(listOf(MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL, MatchRole.GUARANTEED, MatchRole.POINTS_OPTIONAL), teams.roles)
    }

    @Test fun invalidRoundNumberScoresOrResultShapeAreRejected() {
        for (number in listOf(0, 9)) fails(GameErrorCode.INVALID_SETUP) { MatchRound(MatchConfiguration.STANDARD, number, listOf(0, 0)) }
        fails(GameErrorCode.INVALID_SETUP) { MatchRound(MatchConfiguration.STANDARD, 1, listOf(-1, 0)) }
        val policy = MatchRound(MatchConfiguration.STANDARD, 8, listOf(0, 100))
        fails(GameErrorCode.INVALID_SETUP) { policy.resolve(RoundResult(2, false, listOf(0, 100)), players(49, 2)) }
        fails(GameErrorCode.INVALID_SETUP) { policy.resolve(RoundResult(0, false, listOf(0)), players(49, 2)) }
    }
    @Test fun twoClosedOpponentsPayOneTeamPenaltyForNormalWinOrTrueHand() {
        val policy = MatchRound(MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS), 1, listOf(0, 0, 0, 0))
        for (hand in listOf(false, true)) {
            val amount = if (hand) 200 else 100
            val outcome = policy.resolve(RoundResult(1, hand, listOf(amount, 0, amount, 100)), players(49))
            assertEquals(listOf(amount, 0), outcome.sidePenalties)
            assertEquals(amount, outcome.penalties.sum())
            assertEquals(0, outcome.penalties[1]); assertEquals(0, outcome.penalties[3])
        }
    }

    @Test fun mixedLosingTeamPaysOpenedCardsPlusTheSingleClosedPenalty() {
        val policy = MatchRound(MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS), 1, listOf(0, 0, 0, 0))
        val seats = players(49).toMutableList()
        seats[2] = Player(2, "Opened", listOf(Card(401, Rank.KING, Suit.CLUBS), Card(402, Rank.TEN, Suit.CLUBS)), true, true)
        val outcome = policy.resolve(RoundResult(1, false, listOf(100, 0, 20, 100)), seats)
        assertEquals(listOf(120, 0), outcome.sidePenalties)
        assertEquals(listOf(120, 0, 0, 0), outcome.penalties)
    }

}
