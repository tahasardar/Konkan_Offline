package com.konkan.cardroom.core

enum class MatchRoundKind { REGULAR, EXTRA_KONKAN, FINAL_KONKAN, SINGLE_KONKAN }
enum class MatchRole { STANDARD, EXTRA_OPTIONAL, GUARANTEED, POINTS_OPTIONAL, FORCED_KONKAN }
data class MatchRoundOutcome(val penalties: List<Int>, val sidePenalties: List<Int>, val winnerSide: Int?, val pointsChallengeSucceeded: Boolean?)

/** Stable seats remain present for the whole fixed-length match. */
class MatchRound(val configuration: MatchConfiguration, val number: Int, seatScores: List<Int>) {
    val kind: MatchRoundKind
    val roles: List<MatchRole>
    val initialContracts: List<RoundContract>
    val guaranteedSide: Int?
    val gaps: List<Int>
    val dealBatchSize: Int get() = if (kind == MatchRoundKind.FINAL_KONKAN || kind == MatchRoundKind.SINGLE_KONKAN) 2 else 3

    init {
        configuration.validatePlayerCount(seatScores.size)
        rule(number in 1..configuration.effectiveRoundCount && seatScores.all { it >= 0 }, GameErrorCode.INVALID_SETUP,
            "Invalid match round or penalty total.")
        val sides = configuration.sidePenalties(seatScores)
        // Equal leaders use the first stable side as the guaranteed player/partnership.
        val leader = sides.indices.minBy { sides[it] }
        gaps = immutable(seatScores.indices.map { sides[configuration.sideID(it)] - sides[leader] })
        kind = when {
            configuration.mode == MatchMode.SINGLE_KONKAN -> MatchRoundKind.SINGLE_KONKAN
            configuration.effectiveRoundCount == 1 -> MatchRoundKind.REGULAR
            number == configuration.effectiveRoundCount -> MatchRoundKind.FINAL_KONKAN
            number == configuration.effectiveRoundCount - 1 -> MatchRoundKind.EXTRA_KONKAN
            else -> MatchRoundKind.REGULAR
        }
        guaranteedSide = leader.takeIf { kind == MatchRoundKind.FINAL_KONKAN }
        roles = immutable(seatScores.indices.map { seat ->
            val side = configuration.sideID(seat)
            when (kind) {
                MatchRoundKind.REGULAR -> MatchRole.STANDARD
                MatchRoundKind.SINGLE_KONKAN -> MatchRole.FORCED_KONKAN
                MatchRoundKind.EXTRA_KONKAN -> if (sides[side] > sides[leader]) MatchRole.EXTRA_OPTIONAL else MatchRole.STANDARD
                MatchRoundKind.FINAL_KONKAN -> when {
                    side == leader -> MatchRole.GUARANTEED
                    sides[side] - sides[leader] > 100 -> MatchRole.FORCED_KONKAN
                    else -> MatchRole.POINTS_OPTIONAL
                }
            }
        })
        initialContracts = immutable(roles.map { if (it == MatchRole.FORCED_KONKAN) RoundContract.Konkan() else RoundContract.Standard })
    }

    fun canDeclareKonkan(seat: Int): Boolean = roles.getOrNull(seat) in listOf(MatchRole.EXTRA_OPTIONAL, MatchRole.POINTS_OPTIONAL)

    /** The final points challenger must cover the gap using the guaranteed side's actual remaining cards. */
    fun resolve(result: RoundResult, players: List<Player>): MatchRoundOutcome {
        rule(players.size == roles.size && result.penalties.size == roles.size && result.winnerIndex in players.indices,
            GameErrorCode.INVALID_SETUP, "Round results must contain every match seat.")
        val finisher = result.winnerIndex
        val finishingSide = configuration.sideID(finisher)
        val penalties = result.penalties.toMutableList()
        if (configuration.teams == MatchTeams.OPPOSITE_PAIRS) for (side in 0..1) {
            val seats = players.indices.filter { configuration.sideID(it) == side }
            val total = when {
                side == finishingSide -> 0
                seats.all { !players[it].isOpen } -> if (result.isPerfect) 200 else 100
                else -> seats.sumOf { result.penalties[it] }
            }
            // Carry one team ledger entry on its first stable seat, never on both partners.
            seats.forEach { penalties[it] = 0 }
            penalties[seats.first()] = total
        }
        var challenge: Boolean? = null
        val winner = when (kind) {
            MatchRoundKind.REGULAR -> finishingSide.takeIf { number == configuration.effectiveRoundCount }
            MatchRoundKind.EXTRA_KONKAN -> null
            MatchRoundKind.SINGLE_KONKAN -> finishingSide
            MatchRoundKind.FINAL_KONKAN -> {
                val guarantee = guaranteedSide!!
                if (result.isKonkan || finishingSide == guarantee) finishingSide
                else {
                    challenge = players.indices.filter { configuration.sideID(it) == guarantee }.sumOf { players[it].penalty } >= gaps[finisher]
                    if (challenge) finishingSide else guarantee
                }
            }
        }
        return MatchRoundOutcome(immutable(penalties), configuration.sidePenalties(penalties), winner, challenge)
    }
}
