package com.konkan.cardroom.core

/** Injected player objective. Match roles and special-round scoring are resolved elsewhere. */
sealed interface RoundContract {
    val requiresKonkan: Boolean
    val maxDiscardPickups: Int?
    val ta7shiAllowance: Int

    data object Standard : RoundContract {
        override val requiresKonkan = false
        override val maxDiscardPickups: Int? = null
        override val ta7shiAllowance = 0
    }
    data class Konkan(override val maxDiscardPickups: Int? = null,
                      override val ta7shiAllowance: Int = 1) : RoundContract {
        override val requiresKonkan = true
        init { validate() }
    }
    fun validate() {
        rule(maxDiscardPickups == null || maxDiscardPickups!! >= 0, GameErrorCode.INVALID_ROUND_CONTRACT,
            "A discard pickup limit cannot be negative.")
        rule(ta7shiAllowance in 0..1, GameErrorCode.INVALID_ROUND_CONTRACT,
            "A Konkan contract permits at most one pre-opening Ta7shi card.")
    }
}

data class RoundProgress(val discardPickups: Int = 0, val usedPreOpeningTa7shi: Int = 0) {
    internal fun validate(contract: RoundContract) {
        contract.validate()
        rule(discardPickups >= 0 && usedPreOpeningTa7shi in 0..1 &&
            (!contract.requiresKonkan || usedPreOpeningTa7shi <= contract.ta7shiAllowance),
            GameErrorCode.INVALID_ROUND_CONTRACT, "The round's pickup or Ta7shi progress is invalid.")
    }
}

/** Structural finish only; Game separately enforces opening51 and the final discard. */
object KonkanLayout {
    fun isValid(melds: List<Meld>, usedPreOpeningTa7shi: Int = 0): Boolean {
        if (usedPreOpeningTa7shi !in 0..1) return false
        val finalSize = if (usedPreOpeningTa7shi == 0) 4 else 3
        val cards = melds.flatMap { it.cards }
        if (cards.size != 10 + finalSize || cards.map { it.id }.distinct().size != cards.size ||
            melds.none { it.cards.size == finalSize }) return false
        return melds.all { runCatching { MeldValidator.validate(it) }.isSuccess }
    }
}
