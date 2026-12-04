package com.konkan.cardroom

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Android-free geometry used by the renderer and host layout checks. */
data class FlowRect(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    val width: Float get() = (right - left).coerceAtLeast(0f)
    val height: Float get() = (bottom - top).coerceAtLeast(0f)
    val centerX: Float get() = (left + right) / 2
    val centerY: Float get() = (top + bottom) / 2
    fun expanded(amount: Float) = FlowRect(left - amount, top - amount, right + amount, bottom + amount)
    fun intersects(other: FlowRect) = left < other.right && right > other.left && top < other.bottom && bottom > other.top
    fun contains(other: FlowRect) = other.left >= left - .01f && other.top >= top - .01f && other.right <= right + .01f && other.bottom <= bottom + .01f
    fun intersection(other: FlowRect): FlowRect? {
        val r = FlowRect(max(left, other.left), max(top, other.top), min(right, other.right), min(bottom, other.bottom))
        return r.takeIf { it.width > .01f && it.height > .01f }
    }
}
enum class MeldRegionSide { TOP, BOTTOM, LEFT, RIGHT }
data class MeldRegion(val rect: FlowRect, val side: MeldRegionSide)
data class MeldPlacement(val index: Int, val rect: FlowRect, val clip: FlowRect, val cardWidth: Float,
                         val contentWidth: Float, val side: MeldRegionSide, val page: Int) {
    val maximumPan: Float get() = (contentWidth - clip.width).coerceAtLeast(0f)
}
data class MeldFlowResult(val placements: List<MeldPlacement>, val pageCount: Int, val unplacedIndices: List<Int>) {
    fun pageFor(index: Int): Int? = placements.firstOrNull { it.index == index }?.page
}
data class UniformMeldLayout(val canonical: MeldFlowResult, val cardWidth: Float, val compactViewports: Boolean)
data class PileGeometry(val stock: FlowRect, val discard: FlowRect, val timer: FlowRect?,
                        val blocked: FlowRect, val showsLabels: Boolean)

enum class HandControl(val title: String, val minimumWidth: Float = 44f) {
    UNDO("Undo"), PUT_BACK("Put back", 98f), DECLARE("I am Konkan", 132f), FINISH("Hand", 92f),
    // The widest points label accounts for a complete hand of face cards.
    MELD_ALL("Meld all · 150", 128f), MELD("Meld", 76f), DISCARD("Discard", 88f),
    GROUP("Group & front", 104f), SWITCH("Switch", 76f), CLEAR("Clear", 64f)
}

enum class HandControlMode { POINTS, OPTIONAL_KONKAN, FORCED_KONKAN }

data class HandControlRows(val headingCount: Int, val rows: List<IntRange>) {
    fun headingHeight(defaultHeight: Float) = if (headingCount > 0) TableLayoutGeometry.controlHeight else defaultHeight
    fun rowsHeight(gap: Float) = TableLayoutGeometry.controlRowsHeight(rows.size, gap)
}

object TableLayoutGeometry {
    const val controlHeight = 44f
    const val controlGap = 6f

    fun handCardWidth(rowWidth: Float, viewHeight: Float, compact: Boolean, count: Int): Float =
        max(54f, minOf(if (compact) 96f else 150f, viewHeight * if (compact) .115f else .165f,
            rowWidth / (1 + .21f * (count.coerceAtLeast(1) - 1))))

    fun handCardExposure(cardWidth: Float, shortRoom: Boolean): Float =
        (cardWidth * 1.42f * if (shortRoom) .42f else .5f).roundToInt().toFloat()

    fun controlRowsHeight(count: Int, gap: Float): Float =
        if (count == 0) 0f else count * controlHeight + (count - 1) * controlGap + gap

    fun handControlRows(widths: List<Float>, headingWidth: Float, rowWidth: Float): HandControlRows {
        var headingCount = 0
        var headingUsed = 0f
        for (width in widths) {
            val next = headingUsed + width + if (headingCount == 0) 0f else controlGap
            if (next > headingWidth) break
            headingUsed = next
            headingCount++
        }
        val rows = ArrayList<IntRange>()
        var first = headingCount
        var used = 0f
        for (index in headingCount until widths.size) {
            val width = widths[index]
            if (index > first && used + controlGap + width > rowWidth) {
                rows += first until index
                first = index
                used = 0f
            }
            used += width + if (index == first) 0f else controlGap
        }
        if (first < widths.size) rows += first until widths.size
        return HandControlRows(headingCount, rows)
    }

    fun reservedHandControls(widths: Map<HandControl, Float>, mode: HandControlMode, headingWidth: Float,
                             rowWidth: Float, defaultHeadingHeight: Float, gap: Float): Float {
        val selectionOptions = listOf(
            listOf(HandControl.DISCARD, HandControl.CLEAR),
            listOf(HandControl.GROUP, HandControl.SWITCH, HandControl.CLEAR),
            listOf(HandControl.MELD, HandControl.GROUP, HandControl.CLEAR)
        )
        val combinations = ArrayList<List<HandControl>>()
        if (mode != HandControlMode.FORCED_KONKAN) for (selection in selectionOptions) {
            // A points Hand finish is available before the player stages actions.
            combinations += listOf(HandControl.UNDO, HandControl.PUT_BACK, HandControl.MELD_ALL) + selection
            combinations += listOf(HandControl.PUT_BACK, HandControl.FINISH, HandControl.MELD_ALL) + selection
        }
        if (mode != HandControlMode.POINTS) for (selection in selectionOptions.take(2)) {
            combinations += listOf(HandControl.UNDO, HandControl.PUT_BACK, HandControl.FINISH) + selection
            if (mode == HandControlMode.OPTIONAL_KONKAN) combinations += listOf(HandControl.DECLARE) + selection
        }
        val maxRows = combinations.maxOf { controls ->
            handControlRows(controls.map(widths::getValue), headingWidth, rowWidth).rows.size
        }
        val canUseHeading = combinations.any { controls -> controls.any { widths.getValue(it) <= headingWidth } }
        val headingHeight = if (canUseHeading) controlHeight else defaultHeadingHeight
        return headingHeight + controlRowsHeight(maxRows, gap)
    }

    fun cardPadding(cardWidth: Float) = if (cardWidth < 26f) 6f * cardWidth / 26f else max(6f, cardWidth * .12f)
    fun headerHeight(cardWidth: Float) = if (cardWidth < 26f) 16f * cardWidth / 26f else max(16f, cardWidth * .18f + 4)
    fun meldHeight(cardWidth: Float) = cardPadding(cardWidth) * 2 + headerHeight(cardWidth) + cardWidth * 1.42f
    fun meldContentWidth(cardCount: Int, cardWidth: Float) = cardPadding(cardWidth) * 2 + cardWidth * (1 + max(0, cardCount - 1) * .62f)

    /** Card centers, rather than the whole timer island, are exactly at the table's geometric midY. */
    fun piles(table: FlowRect, preferredWidth: Float, showTimer: Boolean): PileGeometry {
        val labels = table.height >= 180
        val labelHeight = if (labels) 14f else 0f
        val timerHeight = if (table.height >= 180) 28f else if (table.height >= 110) 22f else 20f
        val timerGap = if (labels) 6f else 4f
        val padding = if (table.height < 160) 4f else 8f
        val below = labelHeight + if (showTimer) timerGap + timerHeight else 0f
        val maximumHeight = table.height - padding * 2 - below * 2
        val cardWidth = min(preferredWidth, maximumHeight / 1.42f).coerceAtLeast(22f)
        val cardHeight = cardWidth * 1.42f
        val gap = 22f
        val stockX = table.centerX - (cardWidth + gap) / 2
        val discardX = table.centerX + (cardWidth + gap) / 2
        val top = table.centerY - cardHeight / 2
        val stock = FlowRect(stockX - cardWidth / 2, top, stockX + cardWidth / 2, top + cardHeight)
        val discard = FlowRect(discardX - cardWidth / 2, top, discardX + cardWidth / 2, top + cardHeight)
        val timer = if (showTimer) {
            val width = if (timerHeight >= 28) 80f else 68f
            val y = stock.bottom + labelHeight + timerGap
            FlowRect(table.centerX - width / 2, y, table.centerX + width / 2, y + timerHeight)
        } else null
        val hitW = max(cardWidth, 44f); val hitH = max(cardHeight, 44f)
        val blocked = FlowRect(min(stockX - hitW / 2, timer?.left ?: Float.MAX_VALUE), table.centerY - hitH / 2,
            max(discardX + hitW / 2, timer?.right ?: -Float.MAX_VALUE),
            max(table.centerY + hitH / 2 + labelHeight, timer?.bottom ?: -Float.MAX_VALUE))
        return PileGeometry(stock, discard, timer, blocked, labels)
    }

    fun regions(bounds: FlowRect, center: FlowRect, exclusions: List<FlowRect> = emptyList(), gap: Float = 6f): List<MeldRegion> {
        val island = center.expanded(gap).intersection(bounds)
        var result = if (island == null) listOf(MeldRegion(bounds, MeldRegionSide.TOP)) else listOf(
            MeldRegion(FlowRect(bounds.left, bounds.top, bounds.right, island.top), MeldRegionSide.TOP),
            MeldRegion(FlowRect(bounds.left, island.bottom, bounds.right, bounds.bottom), MeldRegionSide.BOTTOM),
            MeldRegion(FlowRect(bounds.left, island.top, island.left, island.bottom), MeldRegionSide.LEFT),
            MeldRegion(FlowRect(island.right, island.top, bounds.right, island.bottom), MeldRegionSide.RIGHT)
        ).filter { it.rect.width > .01f && it.rect.height > .01f }
        for (obstacle in exclusions) result = result.flatMap { region ->
            val keepSideCorridor = region.side == MeldRegionSide.LEFT || region.side == MeldRegionSide.RIGHT
            subtract(region.rect, obstacle.expanded(gap), keepSideCorridor).map { MeldRegion(it, region.side) }
        }
        return result
    }

    private data class ScreenGrid(val side: MeldRegionSide, val columns: Int, val rows: Int)
    private data class ScreenSlot(val index: Int, val grid: Int, val row: Int, val column: Int)

    /** Fixed reference slots retain their side and order while the live board changes height. */
    fun singleScreenLayout(cardCounts: List<Int>, referenceBounds: FlowRect, referenceCenter: FlowRect,
                           referenceExclusions: List<FlowRect>, liveBounds: FlowRect, liveCenter: FlowRect,
                           liveExclusions: List<FlowRect>, preferredCardWidth: Float = 96f): MeldFlowResult {
        require(cardCounts.all { it in 3..14 })
        require(preferredCardWidth > 0)
        if (cardCounts.isEmpty()) return MeldFlowResult(emptyList(), 1, emptyList())
        val count = cardCounts.size
        val visibleCards = if (count == 1) cardCounts.single() else 3
        val reference = screenRegions(referenceBounds, referenceCenter, referenceExclusions)
        val live = screenRegions(liveBounds, liveCenter, liveExclusions)
        fun dimensions(region: MeldRegion, width: Float): ScreenGrid {
            val gap = screenGap(width)
            val columns = ((region.rect.width + gap) / (meldContentWidth(visibleCards, width) + gap)).toInt().coerceIn(0, count)
            val rows = ((region.rect.height + gap) / (meldHeight(width) + gap)).toInt().coerceIn(0, count)
            return ScreenGrid(region.side, columns, rows)
        }
        val referenceWidth = largestScreenWidth(preferredCardWidth) { width ->
            reference.sumOf { region ->
                val grid = dimensions(region, width)
                min(count, grid.columns * grid.rows)
            } >= count
        }
        if (referenceWidth <= 0) return MeldFlowResult(emptyList(), 1, cardCounts.indices.toList())
        val grids = reference.map { dimensions(it, referenceWidth) }
        val used = IntArray(grids.size)
        val slots = ArrayList<ScreenSlot>()
        while (slots.size < count) {
            for ((gridIndex, grid) in grids.withIndex()) {
                if (used[gridIndex] >= grid.columns * grid.rows) continue
                val position = used[gridIndex]++
                slots += ScreenSlot(slots.size, gridIndex, position / grid.columns, position % grid.columns)
                if (slots.size == count) break
            }
        }
        val occupiedGrids = grids.mapIndexed { gridIndex, grid ->
            val assigned = slots.filter { it.grid == gridIndex }
            ScreenGrid(grid.side, assigned.maxOfOrNull { it.column + 1 } ?: 0, assigned.maxOfOrNull { it.row + 1 } ?: 0)
        }
        val cardWidth = largestScreenWidth(preferredCardWidth) { width ->
            val gap = screenGap(width)
            occupiedGrids.withIndex().all { (index, grid) ->
                grid.columns == 0 || live[index].rect.width >= grid.columns * meldContentWidth(visibleCards, width) + (grid.columns - 1) * gap &&
                    live[index].rect.height >= grid.rows * meldHeight(width) + (grid.rows - 1) * gap
            }
        }
        if (cardWidth <= 0) return MeldFlowResult(emptyList(), 1, cardCounts.indices.toList())
        val gap = screenGap(cardWidth)
        val cellWidth = meldContentWidth(visibleCards, cardWidth)
        val cellHeight = meldHeight(cardWidth)
        val placements = slots.map { slot ->
            val region = live[slot.grid]
            val grid = occupiedGrids[slot.grid]
            val boxWidth = (region.rect.width - (grid.columns - 1) * gap) / grid.columns
            val boxHeight = (region.rect.height - (grid.rows - 1) * gap) / grid.rows
            val x = region.rect.left + slot.column * (boxWidth + gap) + boxWidth / 2
            val y = region.rect.top + slot.row * (boxHeight + gap) + boxHeight / 2
            val rect = FlowRect(x - cellWidth / 2, y - cellHeight / 2, x + cellWidth / 2, y + cellHeight / 2)
            MeldPlacement(slot.index, rect, rect, cardWidth, meldContentWidth(cardCounts[slot.index], cardWidth), region.side, 0)
        }
        return MeldFlowResult(placements, 1, emptyList())
    }

    private fun screenGap(cardWidth: Float) = 6f * min(1f, cardWidth / 26f)

    private fun largestScreenWidth(preferred: Float, fits: (Float) -> Boolean): Float {
        var lower = 0f
        var upper = preferred
        repeat(28) {
            val candidate = (lower + upper) / 2
            if (fits(candidate)) lower = candidate else upper = candidate
        }
        return lower
    }

    private fun screenRegions(bounds: FlowRect, center: FlowRect, exclusions: List<FlowRect>): List<MeldRegion> {
        val seats = exclusions.filter { it.intersects(bounds) }
        val top = (min(center.top, seats.minOfOrNull { it.top } ?: center.top) - 6).coerceIn(bounds.top, bounds.bottom)
        val bottom = (max(center.bottom, seats.maxOfOrNull { it.bottom } ?: center.bottom) + 6).coerceIn(top, bounds.bottom)
        val left = max(bounds.left, seats.filter { it.centerX < bounds.centerX }.maxOfOrNull { it.right + 6 } ?: bounds.left)
        val right = min(bounds.right, seats.filter { it.centerX > bounds.centerX }.minOfOrNull { it.left - 6 } ?: bounds.right)
        val leftEnd = (center.left - 6).coerceIn(bounds.left, bounds.right)
        val rightStart = (center.right + 6).coerceIn(bounds.left, bounds.right)
        // A thin bottom strip can disappear at the pile-label height threshold.
        val bottomStart = if (bounds.bottom - bottom <= 22) bounds.bottom else bottom
        return listOf(
            MeldRegion(FlowRect(bounds.left, bounds.top, bounds.right, top), MeldRegionSide.TOP),
            MeldRegion(FlowRect(bounds.left, bottomStart, bounds.right, bounds.bottom), MeldRegionSide.BOTTOM),
            MeldRegion(FlowRect(min(left, leftEnd), top, leftEnd, bottom), MeldRegionSide.LEFT),
            MeldRegion(FlowRect(rightStart, top, max(right, rightStart), bottom), MeldRegionSide.RIGHT)
        )
    }

    /** Ordered contiguous pages, with independent cell viewports; panning never moves a viewport across the island. */
    fun layout(cardCounts: List<Int>, bounds: FlowRect, center: FlowRect, exclusions: List<FlowRect> = emptyList(),
               preferredCardWidth: Float = 96f, minimumCardWidth: Float = 26f, gap: Float = 6f): MeldFlowResult {
        require(minimumCardWidth >= 26 && preferredCardWidth >= minimumCardWidth)
        require(cardCounts.all { it in 3..14 })
        val original = regions(bounds, center, exclusions, gap)
        val placed = ArrayList<MeldPlacement>()
        val unplaced = ArrayList<Int>()
        var index = 0; var page = 0
        while (index < cardCounts.size) {
            var free = original
            var onPage = 0
            while (index < cardCounts.size) {
                var chosen: Pair<MeldRegion, Pair<Float, FlowRect>>? = null
                // Prefer a complete readable fan, then a three-card-wide viewport for a long fan.
                for (allowPan in listOf(false, true)) {
                    for (region in free) {
                        val fit = fit(cardCounts[index], region.rect, preferredCardWidth, minimumCardWidth, allowPan)
                        if (fit != null) { chosen = region to fit; break }
                    }
                    if (chosen != null) break
                }
                val found = chosen ?: break
                val region = found.first; val cardWidth = found.second.first; val rect = found.second.second
                placed += MeldPlacement(index, rect, rect, cardWidth, meldContentWidth(cardCounts[index], cardWidth), region.side, page)
                free = free.flatMap { r -> subtract(r.rect, rect.expanded(gap)).map { MeldRegion(it, r.side) } }
                index++; onPage++
            }
            if (onPage == 0) { unplaced += index; index++ }
            else page++
        }
        return MeldFlowResult(placed.toList(), max(1, page), unplaced.toList())
    }

    /** Selects one card size for the core and lower band before adding another visible page. */
    fun adaptiveUniformLayout(cardCounts: List<Int>, coreBounds: FlowRect, center: FlowRect,
                              maximumBand: FlowRect, readyViewport: FlowRect,
                              exclusions: List<FlowRect> = emptyList(), preferredCardWidth: Float = 96f,
                              minimumCardWidth: Float = 26f, gap: Float = 6f): UniformMeldLayout {
        require(minimumCardWidth >= 26 && preferredCardWidth >= minimumCardWidth)
        require(cardCounts.all { it in 3..14 })
        val coreRegions = regions(coreBounds, center, exclusions, gap)
        var cardWidth = preferredCardWidth
        while (true) {
            for (compact in listOf(false, true)) {
                val canonical = uniformPages(cardCounts, coreRegions, cardWidth, compact, gap)
                if (canonical.unplacedIndices.isNotEmpty()) continue
                val supplemental = supplementalPlacements(canonical, cardCounts, 0, maximumBand,
                    readyViewport, exclusions + center, cardWidth, compact, gap)
                val visibleIndices = canonical.placements.filter { it.page == 0 }.map { it.index }.toSet() +
                    supplemental.map { it.index }
                if (visibleIndices.size == cardCounts.size) return UniformMeldLayout(canonical, cardWidth, compact)
            }
            if (cardWidth == minimumCardWidth) break
            cardWidth = max(minimumCardWidth, cardWidth - 2)
        }
        return UniformMeldLayout(uniformPages(cardCounts, coreRegions, minimumCardWidth, true, gap),
            minimumCardWidth, true)
    }

    private fun uniformPages(cardCounts: List<Int>, regions: List<MeldRegion>, cardWidth: Float,
                             compactViewports: Boolean, gap: Float): MeldFlowResult {
        val remaining = cardCounts.indices.toMutableList()
        val placed = ArrayList<MeldPlacement>()
        var page = 0
        while (remaining.isNotEmpty()) {
            val next = uniformPage(remaining, cardCounts, regions, cardWidth, compactViewports, page, gap)
            if (next.isEmpty()) break
            placed += next
            remaining.removeAll(next.map { it.index }.toSet())
            page++
        }
        return MeldFlowResult(placed.sortedBy { it.index }, max(1, page), remaining.toList())
    }

    private fun uniformPage(indices: List<Int>, cardCounts: List<Int>, regions: List<MeldRegion>,
                            cardWidth: Float, compactViewports: Boolean, page: Int, gap: Float): List<MeldPlacement> {
        val placed = ArrayList<MeldPlacement>()
        var free = regions
        val height = meldHeight(cardWidth)
        for (index in indices) {
            val visibleCards = if (compactViewports) min(cardCounts[index], 3) else cardCounts[index]
            val width = meldContentWidth(visibleCards, cardWidth)
            val region = free.firstOrNull { it.rect.width + .01f >= width && it.rect.height + .01f >= height } ?: continue
            val rect = FlowRect(region.rect.left, region.rect.top, region.rect.left + width, region.rect.top + height)
            placed += MeldPlacement(index, rect, rect, cardWidth, meldContentWidth(cardCounts[index], cardWidth),
                region.side, page)
            free = free.flatMap { current ->
                subtract(current.rect, rect.expanded(gap)).map { MeldRegion(it, current.side) }
            }
        }
        return placed
    }

    /** A fixed first page of overflow melds, with whole-cell visibility inside the live table. */
    fun supplementalPlacements(canonical: MeldFlowResult, cardCounts: List<Int>, currentPage: Int,
                               maximumBand: FlowRect, liveViewport: FlowRect,
                               exclusions: List<FlowRect> = emptyList(), cardWidth: Float? = null,
                               compactViewports: Boolean = false, gap: Float = 6f): List<MeldPlacement> {
        require(currentPage in 0 until canonical.pageCount)
        require(cardCounts.all { it in 3..14 })
        require(canonical.placements.all { it.index in cardCounts.indices })
        require(cardWidth == null || cardWidth >= 26)
        if (maximumBand.width <= 0 || maximumBand.height <= 0) return emptyList()

        val currentPlacements = canonical.placements.filter { it.page == currentPage }
        val currentIndices = currentPlacements.map { it.index }.toSet()
        val candidates = canonical.placements.map { it.index }.filterNot { it in currentIndices }.distinct().sorted()
        val occupied = exclusions + currentPlacements.map { it.rect }
        var free = listOf(maximumBand)
        for (obstacle in occupied) free = free.flatMap { subtract(it, obstacle.expanded(gap), keepSideCorridor = true) }

        if (cardWidth != null) {
            val regions = free.map { MeldRegion(it, MeldRegionSide.BOTTOM) }
            return uniformPage(candidates, cardCounts, regions, cardWidth, compactViewports, currentPage, gap)
                .filter { liveViewport.contains(it.rect) }
        }
        val planned = ArrayList<MeldPlacement>()
        for (index in candidates) {
            var chosen: Pair<Float, FlowRect>? = null
            for (allowPan in listOf(false, true)) {
                for (space in free) {
                    chosen = fit(cardCounts[index], space, 96f, 26f, allowPan)
                    if (chosen != null) break
                }
                if (chosen != null) break
            }
            val (cardWidth, rect) = chosen ?: break
            planned += MeldPlacement(index, rect, rect, cardWidth,
                meldContentWidth(cardCounts[index], cardWidth), MeldRegionSide.BOTTOM, currentPage)
            free = free.flatMap { subtract(it, rect.expanded(gap)) }
        }
        return planned.filter { liveViewport.contains(it.rect) }
    }

    private fun fit(count: Int, space: FlowRect, preferred: Float, minimum: Float, allowPan: Boolean): Pair<Float, FlowRect>? {
        var width = preferred
        while (width >= minimum - .01f) {
            val height = meldHeight(width)
            val content = meldContentWidth(count, width)
            val required = if (allowPan) meldContentWidth(min(count, 3), width) else content
            if (height <= space.height + .01f && required <= space.width + .01f) {
                return width to FlowRect(space.left, space.top, space.left + min(content, space.width), space.top + height)
            }
            if (width == minimum) break
            width = max(minimum, width - 2)
        }
        return null
    }

    private fun subtract(rect: FlowRect, obstacle: FlowRect, keepSideCorridor: Boolean = false): List<FlowRect> {
        val cut = rect.intersection(obstacle) ?: return listOf(rect)
        val free = if (keepSideCorridor) listOf(
            FlowRect(rect.left, rect.top, cut.left, rect.bottom),
            FlowRect(cut.right, rect.top, rect.right, rect.bottom),
            FlowRect(cut.left, rect.top, cut.right, cut.top),
            FlowRect(cut.left, cut.bottom, cut.right, rect.bottom)
        ) else listOf(
            FlowRect(rect.left, rect.top, rect.right, cut.top),
            FlowRect(rect.left, cut.top, cut.left, cut.bottom),
            FlowRect(cut.right, cut.top, rect.right, cut.bottom),
            FlowRect(rect.left, cut.bottom, rect.right, rect.bottom)
        )
        return free.filter { it.width > .01f && it.height > .01f }
    }
}
