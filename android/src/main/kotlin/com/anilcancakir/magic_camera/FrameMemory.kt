package com.anilcancakir.magic_camera

import java.util.concurrent.atomic.AtomicLong
import kotlin.math.min

// What is remembered of analysed frames, and how a new one links to them. FrameMemory.swift does
// the same.

/** From an earlier frame to a new one, four numbers a point. */
internal class FrameLink(
    val frame: Long,
    val points: FloatArray,
)

/** How one frame links to earlier ones, as the channel carries it. */
internal class FrameLinks(
    /** Never used twice in the process. */
    val frame: Long,
    /** Whether it is kept to find things again. */
    val isKey: Boolean,
    /** The most points first within the last frames and within the key frames. */
    val links: List<FrameLink>,
    /** The key frame that was let go of for this one, null for none. */
    val dropped: Long?,
)

/** The last frames, the key frames and the pinned ones of one detector that follows. */
internal class FrameMemory {
    private class Kept(
        val frame: Long,
        val features: Features,
    )

    /** With the vote of each with the one before it. */
    private class Key(
        val kept: Kept,
        var shared: Int,
    )

    private val recent = ArrayList<Kept>()
    private val keys = ArrayList<Key>()
    private var pinned: Map<Long, Kept> = emptyMap()
    private var added = 0

    val keyCount: Int
        @Synchronized get() = keys.size

    /** Keeps these frames as long as they are named, and links every new frame to them. */
    @Synchronized
    fun pin(frames: List<Long>) {
        pinned =
            frames
                .mapNotNull { frame ->
                    pinned[frame] ?: recent.firstOrNull { it.frame == frame }
                        ?: keys.firstOrNull { it.kept.frame == frame }?.kept
                }.associateBy { it.frame }
    }

    /** Links the frame with [features], whose grey copy is [width] by [height], and remembers it. */
    @Synchronized
    fun add(
        features: Features,
        width: Int,
        height: Int,
    ): FrameLinks {
        val new = Kept(numbers.incrementAndGet(), features)
        val isKey = added % KEY_EVERY == 0
        added++

        // A small mark has few of the points, so a pinned frame's link leaves none out.
        fun link(from: Kept) =
            FrameLink(
                from.frame,
                Linking.link(
                    from.features,
                    features,
                    width.toDouble(),
                    height.toDouble(),
                    if (from.frame in pinned) Int.MAX_VALUE else Linking.MOST_POINTS,
                ),
            )

        fun isUseful(link: FrameLink) = link.points.size >= 4 * LEAST_POINTS

        // 1. To the frames before.
        val before = recent.asReversed().map(::link)
        val links = before.filter(::isUseful).toMutableList()
        val done = recent.mapTo(HashSet()) { it.frame }

        // 2. To the key frames that a few strong corners vote for.
        val candidates =
            keys
                .filter { it.kept.frame !in done }
                .map { it.kept to vote(features, it.kept.features) }
                .filter { it.second >= LEAST_VOTES }
                .sortedByDescending { it.second }
                .take(MOST_CANDIDATES)
        val keyFrames = keys.mapTo(HashSet()) { it.kept.frame }
        val near =
            (before.filter { it.frame in keyFrames } + candidates.map { link(it.first) })
                .filter(::isUseful)
                .sortedByDescending { min(it.points.size, 4 * Linking.MOST_POINTS) }
                .take(NEAR_KEYS)
        links += near.filter { it.frame !in done }
        near.forEach { done.add(it.frame) }

        // 3. To the pinned ones, whatever they share.
        links +=
            pinned.values
                .filter { it.frame !in done }
                .sortedBy { it.frame }
                .map(::link)
                .filter(::isUseful)

        recent.add(new)
        if (recent.size > RECENT_FRAMES) recent.removeAt(0)
        val dropped = if (isKey) keep(new) else null

        return FrameLinks(new.frame, isKey, links, dropped)
    }

    private fun vote(
        now: Features,
        key: Features,
    ): Int = Linking.matches(key, now, VOTE_QUERIES, VOTE_TRAINS).size

    /** Keeps [new] as a key frame, and answers the one that had to go for it. */
    private fun keep(new: Kept): Long? {
        val shared = keys.lastOrNull()?.let { vote(new.features, it.kept.features) } ?: 0
        keys.add(Key(new, shared))
        if (keys.size <= MOST_KEYS) return null

        // The one that shows most of what its two neighbours show is missed least.
        var drop = 1
        for (i in 2 until keys.size - 1) {
            if (keys[i].shared + keys[i + 1].shared > keys[drop].shared + keys[drop + 1].shared) drop = i
        }
        val dropped = keys.removeAt(drop).kept.frame
        keys[drop].shared = vote(keys[drop].kept.features, keys[drop - 1].kept.features)

        return dropped
    }

    private companion object {
        const val RECENT_FRAMES = 3
        const val KEY_EVERY = 3
        const val MOST_KEYS = 60
        const val NEAR_KEYS = 6

        /** A link with fewer points says nothing. */
        const val LEAST_POINTS = 10

        /** The coarse vote that picks which key frames are matched in full. */
        const val VOTE_QUERIES = 120
        const val VOTE_TRAINS = 300
        const val LEAST_VOTES = 3
        const val MOST_CANDIDATES = 7

        val numbers = AtomicLong()
    }
}

/**
 * The memories by the number Dart gave them. They outlive an opening, so that a session that
 * resumes finds what it saw before.
 */
internal object FrameMemories {
    /** The oldest goes beyond this many. */
    private const val MOST = 4

    private val all = LinkedHashMap<Long, FrameMemory>(MOST, 0.75f, true)

    @Synchronized
    fun of(key: Long): FrameMemory {
        val memory = all.getOrPut(key) { FrameMemory() }
        if (all.size > MOST) all.remove(all.keys.first())

        return memory
    }

    @Synchronized
    fun clear() = all.clear()
}
