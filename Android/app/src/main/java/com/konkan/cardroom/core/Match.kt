package com.konkan.cardroom.core

/** A one-round points match and a one-round Konkan game are distinct modes. */
enum class MatchMode { FIXED_ROUNDS, SINGLE_KONKAN }

enum class MatchTeams { INDIVIDUALS, OPPOSITE_PAIRS }

/** Confirmed setup only; special-round eligibility and victory policies are separate rules. */
data class MatchConfiguration(
    val mode: MatchMode = MatchMode.FIXED_ROUNDS,
    /** Retains the selected points-match length while the single-Konkan mode is selected. */
    val roundCount: Int = 8,
    val teams: MatchTeams = MatchTeams.INDIVIDUALS
) {
    init {
        rule(roundCount in 1..8, GameErrorCode.INVALID_SETUP, "Choose between 1 and 8 rounds.")
    }

    val effectiveRoundCount: Int get() = if (mode == MatchMode.SINGLE_KONKAN) 1 else roundCount

    fun validatePlayerCount(playerCount: Int) {
        rule(playerCount in 2..4, GameErrorCode.INVALID_SETUP, "Konkan requires two to four players.")
        rule(teams != MatchTeams.OPPOSITE_PAIRS || playerCount == 4, GameErrorCode.INVALID_SETUP,
            "Opposite partnerships require exactly four players.")
    }

    /** Stable seats 0 + 2 form side 0; seats 1 + 3 form side 1, regardless of display order. */
    fun sideID(seatID: Int): Int {
        rule(seatID in 0..3, GameErrorCode.INVALID_SETUP, "A player seat must be between 0 and 3.")
        return if (teams == MatchTeams.OPPOSITE_PAIRS) seatID % 2 else seatID
    }

    /**
     * Input is indexed by stable seat ID, not a rotated table display. Individuals retain that order;
     * partnerships return [seat0 + seat2, seat1 + seat3]. No winner or tie is inferred.
     */
    fun sidePenalties(seatPenalties: List<Int>): List<Int> {
        validatePlayerCount(seatPenalties.size)
        if (teams == MatchTeams.INDIVIDUALS) return immutable(seatPenalties)
        val even = seatPenalties[0].toLong() + seatPenalties[2]
        val odd = seatPenalties[1].toLong() + seatPenalties[3]
        rule(even in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong() &&
            odd in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong(), GameErrorCode.INVALID_SETUP,
            "Side penalties exceed the supported integer range.")
        return immutable(listOf(even.toInt(), odd.toInt()))
    }

    companion object { val STANDARD = MatchConfiguration() }
}
