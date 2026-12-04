package com.konkan.cardroom.core

import org.junit.Assert.*
import org.junit.Test

/** Confirmed match boundaries and real opposite-seat penalty examples shared with Swift. */
class MatchConfigurationTest {
    private val modes = listOf(MatchMode.FIXED_ROUNDS, MatchMode.SINGLE_KONKAN)

    private fun invalid(body: () -> Unit) {
        try {
            body()
            fail("Expected INVALID_SETUP")
        } catch (error: GameException) {
            assertEquals(GameErrorCode.INVALID_SETUP, error.code)
        }
    }

    @Test fun defaultStartsAnEightRoundIndividualMatch() {
        val configuration = MatchConfiguration()
        assertEquals(MatchConfiguration.STANDARD, configuration)
        assertEquals(MatchMode.FIXED_ROUNDS, configuration.mode)
        assertEquals(MatchTeams.INDIVIDUALS, configuration.teams)
        assertEquals(8, configuration.roundCount)
        assertEquals(8, configuration.effectiveRoundCount)
        configuration.validatePlayerCount(2)
    }

    @Test fun everySelectableFixedLengthEndsAtTheSelectedRound() {
        for (rounds in 1..8) {
            val configuration = MatchConfiguration(roundCount = rounds)
            assertEquals(rounds, configuration.roundCount)
            assertEquals(rounds, configuration.effectiveRoundCount)
        }
    }

    @Test fun roundCountsOutsideOneThroughEightAreRejected() {
        for (mode in modes) for (rounds in listOf(Int.MIN_VALUE, 0, 9, Int.MAX_VALUE)) {
            invalid { MatchConfiguration(mode = mode, roundCount = rounds) }
        }
    }

    @Test fun standaloneKonkanAlwaysHasExactlyOneEffectiveRound() {
        for (rounds in 1..8) {
            val configuration = MatchConfiguration(mode = MatchMode.SINGLE_KONKAN, roundCount = rounds)
            assertEquals(1, configuration.effectiveRoundCount)
        }
    }

    @Test fun bothModesSupportTwoThreeAndFourIndividualPlayers() {
        for (mode in modes) {
            val configuration = MatchConfiguration(mode = mode)
            for (count in 2..4) configuration.validatePlayerCount(count)
            for (count in listOf(0, 1, 5)) invalid { configuration.validatePlayerCount(count) }
        }
    }

    @Test fun oppositePartnersRequireExactlyFourPlayersInEitherMode() {
        for (mode in modes) {
            val configuration = MatchConfiguration(mode = mode, teams = MatchTeams.OPPOSITE_PAIRS)
            configuration.validatePlayerCount(4)
            for (count in listOf(0, 1, 2, 3, 5)) invalid { configuration.validatePlayerCount(count) }
        }
    }

    @Test fun partnersAreOppositeSeatsRatherThanNeighbors() {
        val configuration = MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS)
        assertEquals(listOf(0, 1, 0, 1), (0..3).map { configuration.sideID(it) })
        val standalone = MatchConfiguration(mode = MatchMode.SINGLE_KONKAN, teams = MatchTeams.OPPOSITE_PAIRS)
        assertEquals(configuration.sideID(2), standalone.sideID(0))
        assertEquals(configuration.sideID(3), standalone.sideID(1))
        assertNotEquals(configuration.sideID(0), configuration.sideID(1))
    }

    @Test fun individualSeatsKeepSeparateScoringIdentities() {
        assertEquals(listOf(0, 1, 2, 3), (0..3).map { MatchConfiguration().sideID(it) })
    }

    @Test fun unknownSeatsCannotBecomeScoringSides() {
        for (teams in listOf(MatchTeams.INDIVIDUALS, MatchTeams.OPPOSITE_PAIRS)) {
            val configuration = MatchConfiguration(teams = teams)
            for (seat in listOf(Int.MIN_VALUE, -1, 4, Int.MAX_VALUE)) invalid { configuration.sideID(seat) }
        }
    }

    @Test fun individualPenaltiesStayInStableSeatOrder() {
        val configuration = MatchConfiguration()
        for (penalties in listOf(listOf(0, 200), listOf(3, 100, 18), listOf(3, 100, 18, 9))) {
            assertEquals(penalties, configuration.sidePenalties(penalties))
        }
    }

    @Test fun teamPenaltiesCombineOppositePartnersExactlyOnce() {
        for (mode in modes) {
            val configuration = MatchConfiguration(mode = mode, teams = MatchTeams.OPPOSITE_PAIRS)
            assertEquals(listOf(21, 109), configuration.sidePenalties(listOf(3, 100, 18, 9)))
            assertEquals(listOf(18, 300), configuration.sidePenalties(listOf(0, 200, 18, 100)))
            assertEquals(listOf(0, 0), configuration.sidePenalties(listOf(0, 0, 0, 0)))
        }
    }

    @Test fun scoreListsMustDescribeALegalTable() {
        val individual = MatchConfiguration()
        val pairs = MatchConfiguration(teams = MatchTeams.OPPOSITE_PAIRS)
        for (penalties in listOf(emptyList(), listOf(100), listOf(1, 2, 3, 4, 5))) {
            invalid { individual.sidePenalties(penalties) }
            invalid { pairs.sidePenalties(penalties) }
        }
        invalid { pairs.sidePenalties(listOf(0, 100)) }
        invalid { pairs.sidePenalties(listOf(0, 100, 18)) }
    }
}
