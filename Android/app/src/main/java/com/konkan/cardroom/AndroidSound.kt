package com.konkan.cardroom

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import android.os.SystemClock
import android.util.Log
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * The Apple game's exact, deterministic SoundSynth samples, exported as mono 44.1 kHz PCM.
 * SoundPool loads and mixes the short cues asynchronously; table animation never synthesizes audio.
 * prepare/play/release may be called from any thread. Device media volume remains under user control.
 */
object AndroidSound {
    private const val TAG = "KonkanSound"
    private val lock = Any()
    private val names = listOf("deal", "shuffleBend", "shuffleRiffle", "shuffleBridge", "deckSquare",
        "draw", "takeDiscard", "putBack", "arrange", "meld", "ta7shi", "jokerSwap", "setComplete",
        "discard", "yourTurn", "win", "lose", "invalid", "tap")
    private var pool: SoundPool? = null
    private var loader: ExecutorService? = null
    private val soundIDs = HashMap<String, Int>()
    private val ready = HashSet<Int>()
    private val pending = HashMap<String, Long>()
    private val lastRequested = HashMap<String, Long>()
    private val streams = ArrayDeque<Int>()
    private var reportedPlayback = false

    @Volatile var enabled: Boolean = true
        set(value) {
            field = value
            if (!value) synchronized(lock) {
                pending.clear()
                streams.forEach { pool?.stop(it) }
                streams.clear()
            }
        }

    fun prepare(context: Context) {
        val app = context.applicationContext
        synchronized(lock) {
            if (pool != null) return
            val next = SoundPool.Builder().setMaxStreams(8).setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build()
            pool = next
            reportedPlayback = false
            next.setOnLoadCompleteListener { loadedPool, id, status ->
                synchronized(lock) {
                    if (pool !== loadedPool) return@setOnLoadCompleteListener
                    if (status != 0) {
                        Log.w(TAG, "Cue load failed: soundId=$id status=$status")
                        return@setOnLoadCompleteListener
                    }
                    ready.add(id)
                    val cue = soundIDs.entries.firstOrNull { it.value == id }?.key
                    if (cue != null) {
                        val requested = pending.remove(cue)
                        if (requested != null && SystemClock.elapsedRealtime() - requested <= 750)
                            playReady(cue, id)
                    }
                    if (ready.size == names.size) Log.i(TAG, "Ready: ${ready.size} Apple PCM cues")
                }
            }
            val executor = Executors.newSingleThreadExecutor { task ->
                Thread(task, "Konkan-audio-load").apply { isDaemon = true }
            }
            loader = executor
            try {
                executor.execute {
                    for (cue in names) {
                        synchronized(lock) {
                            if (pool !== next) return@execute
                            try {
                                app.assets.openFd("audio/$cue.wav").use { asset ->
                                    val id = next.load(asset, 1)
                                    if (id != 0) soundIDs[cue] = id
                                    else Log.w(TAG, "SoundPool refused $cue")
                                }
                            } catch (error: Exception) {
                                Log.w(TAG, "Cannot load audio/$cue.wav", error)
                            }
                        }
                    }
                }
            } catch (_: RejectedExecutionException) {
                // An Activity may release its pool while a new window is being prepared.
            }
        }
    }

    fun play(cue: String = "tap") {
        if (!enabled) return
        val name = when (cue) { "shuffle" -> "shuffleRiffle"; "joker" -> "jokerSwap"; else -> cue }
        if (name !in names) return
        val volume = AndroidTheme.soundVolume.coerceIn(0f, 1f)
        if (volume <= .001f || !volume.isFinite()) return
        synchronized(lock) {
            if (!enabled || pool == null) return
            val now = SystemClock.elapsedRealtime()
            val gap = when (name) {
                "meld", "ta7shi" -> 60L
                "shuffleBend", "shuffleRiffle", "shuffleBridge", "deckSquare" -> 80L
                "deal", "jokerSwap", "setComplete", "yourTurn", "win", "lose" -> 250L
                else -> 35L
            }
            val last = lastRequested[name]
            if (last != null && now - last < gap) return
            lastRequested[name] = now
            val id = soundIDs[name]
            if (id != null && id in ready) playReady(name, id)
            else pending[name] = now
        }
    }

    /** Called under lock, including by the asynchronous load-completion callback. */
    private fun playReady(cue: String, id: Int) {
        if (!enabled) return
        val volume = AndroidTheme.soundVolume.coerceIn(0f, 1f)
        if (volume <= .001f || !volume.isFinite()) return
        // The same perceptual slider response as SoundEffects.swift.
        val gain = volume * volume
        val stream = pool?.play(id, gain, gain, 1, 0, 1f) ?: 0
        if (stream == 0) Log.w(TAG, "Playback refused: cue=$cue")
        else {
            streams.addLast(stream)
            while (streams.size > 24) streams.removeFirst()
            if (!reportedPlayback) {
                reportedPlayback = true
                Log.i(TAG, "Playback active: cue=$cue streamId=$stream gain=$gain usage=GAME")
            }
        }
    }

    fun release() {
        synchronized(lock) {
            loader?.shutdownNow()
            loader = null
            pool?.setOnLoadCompleteListener(null)
            pool?.release()
            pool = null
            soundIDs.clear()
            ready.clear()
            pending.clear()
            lastRequested.clear()
            streams.clear()
            reportedPlayback = false
        }
    }
}
