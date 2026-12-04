package com.konkan.cardroom.core

import java.util.Collections
import kotlin.random.Random

enum class Suit(val symbol: String, val isRed: Boolean) {
    HEARTS("♥", true), CLUBS("♣", false), SPADES("♠", false), DIAMONDS("♦", true)
}

enum class Rank(val rawValue: Int, val label: String) {
    ACE(1, "A"), TWO(2, "2"), THREE(3, "3"), FOUR(4, "4"), FIVE(5, "5"), SIX(6, "6"),
    SEVEN(7, "7"), EIGHT(8, "8"), NINE(9, "9"), TEN(10, "10"), JACK(11, "J"), QUEEN(12, "Q"), KING(13, "K");
    val points: Int get() = if (this == ACE) 10 else rawValue.coerceAtMost(10)
    companion object { fun fromValue(value: Int): Rank = entries.first { it.rawValue == value } }
}

enum class DeckColor { RED, BLUE }

/** Unique physical identity. 0..51 red, 52..103 blue, Joker104 red, Joker105 blue. */
data class Card(val id: Int, val rank: Rank? = null, val suit: Suit? = null) {
    init { require((rank == null) == (suit == null)) { "A natural card requires both rank and suit." } }
    val isJoker: Boolean get() = rank == null
    val deckColor: DeckColor get() = if (id < 52 || id == 104) DeckColor.RED else DeckColor.BLUE
    val penalty: Int get() = rank?.points ?: 2
    val face: CardFace? get() = if (rank != null && suit != null) CardFace(rank, suit) else null
    val label: String get() = face?.label ?: "Joker"
    companion object { fun joker(id: Int) = Card(id) }
}

data class CardFace(val rank: Rank, val suit: Suit) {
    val points: Int get() = rank.points
    val label: String get() = rank.label + suit.symbol
}

object Deck {
    fun standard(): List<Card> {
        val cards = mutableListOf<Card>()
        repeat(2) { for (suit in Suit.entries) for (rank in Rank.entries) cards += Card(cards.size, rank, suit) }
        cards += Card.joker(104); cards += Card.joker(105)
        return immutable(cards)
    }
    /** A supplied seed reproduces the JVM deal; physical IDs match the Swift catalog. */
    fun shuffled(seed: Long? = null): List<Card> = immutable(standard().shuffled(seed?.let { Random(it) } ?: Random.Default))
}

enum class Difficulty(val title: String, val summary: String) {
    EASY("Easy", "Relaxed opponents: they miss chances and throw careless cards."),
    HARD("Hard", "Solid opponents: they meld, add and take Jokers whenever they can."),
    VERY_HARD("Very hard", "Sharp opponents: they plan ahead and avoid feeding useful cards.")
}

/** Defensive snapshots cannot be changed by casting a Kotlin read-only List to MutableList. */
internal fun <T> immutable(items: Collection<T>): List<T> = Collections.unmodifiableList(ArrayList(items))
