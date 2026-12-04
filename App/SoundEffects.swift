import Accelerate
import AVFoundation
import Foundation

// MARK: - Player

/// Procedurally synthesised sound effects for every ``GameSound`` cue; no audio files ship with the app.
///
/// Each cue is rendered once into a short mono 44.1 kHz buffer (from seeded noise, so it sounds identical every
/// time) and played through a small pool of `AVAudioPlayerNode` voices: overlapping cues mix instead of cutting
/// each other off, and a peak limiter keeps a pile-up from clipping. The audio engine starts lazily with the first
/// audible cue, pauses after a quiet spell and restarts after a hardware change. Without an audio output, cues are
/// skipped silently.
///
/// The main actor only scales buffers and hands cues over. Every `AVAudioEngine` call can block its caller for a
/// hardware cycle or longer, so all of them run on a private audio queue and never stall the UI.
@MainActor
final class SoundEffects {
    /// The app-wide sound player.
    static let shared = SoundEffects()

    private let output = AudioOutput()
    /// Mono 44.1 kHz float, shared by every buffer and voice.
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)
    /// Each cue's samples at full scale, kept to rebuild its buffer when the volume changes.
    private var rendered: [GameSound: [Float]] = [:]
    /// Ready-to-play buffers, scaled to the gain they were made for.
    private var cues: [GameSound: Cue] = [:]
    private var lastRequested: [GameSound: ContinuousClock.Instant] = [:]
    private var renderTask: Task<Void, Never>?

    private init() {}

    // MARK: Public API

    /// Warms the cues up at launch: renders every buffer on a background task and, with sound on, builds the audio
    /// graph on the audio queue, so the first `play(_:)` of each cue is prompt. Starts nothing audible; the engine
    /// itself only starts with the first cue. Calling it again does nothing.
    func prepare() {
        guard renderTask == nil else { return }
        if AppSettings.shared.soundEnabled { output.send(.warmUp) }
        renderTask = Task { [weak self] in
            let rendered = await Task.detached(priority: .utility) {
                Dictionary(uniqueKeysWithValues: GameSound.allCases.map { ($0, SoundEffects.samples(for: $0)) })
            }.value
            self?.install(rendered)
        }
    }

    /// Plays `sound` at `AppSettings.shared.soundVolume` (through a squared, perceptual taper); does nothing while
    /// `AppSettings.shared.soundEnabled` is off.
    ///
    /// Cheap enough to call on every card move, and it never waits for the audio hardware: the cue is handed to the
    /// audio queue, which schedules it on an idle voice, so overlapping cues mix. The same cue requested again within
    /// 35–250 ms (shorter for card sounds, longer for chimes) is merged into one, since stacked copies would only sound
    /// louder. A cue that is not rendered yet is rendered on the spot instead of being dropped; one the audio device
    /// could not play within half a second (say, while a Bluetooth route switches) is skipped, so it never sounds out of
    /// step with the table.
    func play(_ sound: GameSound) {
        let settings = AppSettings.shared
        let volume = min(1, max(0, settings.soundVolume))
        guard settings.soundEnabled, volume > 0.001 else { return }
        let now = ContinuousClock.now
        if let last = lastRequested[sound], now < last + sound.minimumGap { return }
        guard let cue = cue(for: sound, gain: Float(volume * volume)) else { return }
        lastRequested[sound] = now
        output.send(.play(cue, requested: now))
    }

    /// The mono 44.1 kHz samples of `sound`: peak at most 0.8, smooth attack, exact silence at both ends.
    /// Pure and deterministic, so it is safe to call from any thread.
    nonisolated static func samples(for sound: GameSound) -> [Float] {
        SoundSynth.render(sound)
    }

    // MARK: Buffers

    private func install(_ samples: [GameSound: [Float]]) {
        for (sound, cueSamples) in samples where rendered[sound] == nil {
            rendered[sound] = cueSamples
        }
        let volume = min(1, max(0, AppSettings.shared.soundVolume))
        for sound in GameSound.allCases { _ = cue(for: sound, gain: Float(volume * volume)) }
    }

    /// The cue's buffer at `gain`. The gain is scaled into the samples rather than set on a mixer, because a mixer
    /// ramps volume changes over tens of milliseconds and would play the next cue at a stale level. A cue that has not
    /// been rendered yet is rendered on the spot.
    private func cue(for sound: GameSound, gain: Float) -> Cue? {
        if let cached = cues[sound], cached.gain == gain { return cached }
        let samples: [Float]
        if let ready = rendered[sound] {
            samples = ready
        } else {
            prepare() // the other cues keep rendering in the background
            samples = Self.samples(for: sound)
            rendered[sound] = samples
        }
        guard let buffer = makeBuffer(samples, gain: gain) else { return nil }
        let cue = Cue(buffer: buffer, gain: gain)
        cues[sound] = cue
        return cue
    }

    private func makeBuffer(_ samples: [Float], gain: Float) -> AVAudioPCMBuffer? {
        guard let format, !samples.isEmpty,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        var destination = UnsafeMutableBufferPointer(start: channel, count: samples.count)
        vDSP.multiply(gain, samples, result: &destination)
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

/// A ready-to-play buffer and the gain its samples were scaled to. The samples are never written after the buffer is
/// made, so the audio queue may read it while the main actor keeps it cached; that is what makes this wrapper
/// `Sendable` although `AVAudioPCMBuffer` is not.
private struct Cue: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
    let gain: Float

    var duration: Duration { .seconds(Double(buffer.frameLength) / SoundSynth.sampleRate) }
}

/// What the main actor asks of the audio queue.
private enum AudioRequest: Sendable {
    /// Build the audio graph ahead of the first cue (the first graph in a process loads the system's audio machinery,
    /// about 100 ms). Starts nothing.
    case warmUp
    /// Play this buffer on a free voice, starting the engine first when it is not running; skip it if that cannot
    /// happen within `AudioOutput.latestStart` of the request.
    case play(Cue, requested: ContinuousClock.Instant)
}

// MARK: - Audio engine

/// The audio engine and its voices, isolated to a serial queue of their own.
///
/// `AVAudioEngine` calls block their caller: a start takes some tens of milliseconds, and starting or stopping a voice
/// waits for the next hardware cycle (up to about 10 ms). They also share one engine-wide lock, so even scheduling a
/// buffer stalls while another thread starts a voice. Making every call here keeps the main thread out of the engine.
private actor AudioOutput {
    /// How many cues can sound at once.
    private static let voiceCount = 8
    /// After this long without a cue the engine pauses, so an idle table costs no power (on a Mac a running engine also
    /// keeps the system from idle sleep). The next cue restarts it.
    private static let idleTimeout = Duration.seconds(60)
    /// A cue that cannot start within this time of its request (the queue was held up by a slow device change, say) is
    /// skipped: played late, a burst of them would sound out of step with the table.
    private static let latestStart = Duration.milliseconds(500)

    private let queue = DispatchSerialQueue(label: "SoundEffects.audio", qos: .userInitiated)
    private let requests: AsyncStream<AudioRequest>.Continuation
    private var engine = AVAudioEngine()
    /// Mono 44.1 kHz float: the voices' format, equal to every cue buffer's.
    private let format = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 1)
    private var voices: [Voice] = []
    private var graph = Graph.notBuilt
    private var observers: [any NSObjectProtocol] = []
    private var warmUpTask: Task<Void, Never>?
    private var suspendTask: Task<Void, Never>?
    /// When the last scheduled cue finishes playing.
    private var activeUntil = ContinuousClock.now
    /// True from the engine's start for a cue until its idle pause: a hardware change then restarts it at once.
    private var engineWanted = false
    private var startFailures = 0
    private var nextStartAttempt = ContinuousClock.now
    #if os(iOS)
    private var sessionConfigured = false
    #endif

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private struct Voice {
        let node: AVAudioPlayerNode
        var busyUntil: ContinuousClock.Instant
        /// `play()` was called since the engine last started. After any engine stop a voice must be stopped and
        /// played again, or the buffers it schedules stay silent.
        var started = false
    }

    private enum Graph {
        case notBuilt
        case ready
        case unavailable(retryAt: ContinuousClock.Instant)
    }

    init() {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioRequest.self)
        requests = continuation
        Task { await self.serve(stream) }
    }

    /// Queues a request and returns at once; requests are served in order on the audio queue.
    nonisolated func send(_ request: AudioRequest) {
        requests.yield(request)
    }

    private func serve(_ stream: AsyncStream<AudioRequest>) async {
        for await request in stream {
            switch request {
            case .warmUp: _ = buildGraphIfNeeded(now: .now)
            case .play(let cue, let requested): play(cue, requested: requested)
            }
        }
    }

    // MARK: Voices

    private func play(_ cue: Cue, requested: ContinuousClock.Instant) {
        guard startEngineIfNeeded(now: .now) else { return }
        let now = ContinuousClock.now
        guard now - requested < Self.latestStart else { return }
        let index = freeVoice(now: now)
        let node = voices[index].node
        // With every voice busy, cut over the one closest to its end (stop() would wait for the render thread).
        let options: AVAudioPlayerNodeBufferOptions = voices[index].busyUntil > now ? .interrupts : []
        node.scheduleBuffer(cue.buffer, at: nil, options: options, completionHandler: nil)
        if !voices[index].started {
            node.play()
            voices[index].started = true
        }
        let end = now + cue.duration + .milliseconds(60)
        voices[index].busyUntil = end
        activeUntil = max(activeUntil, end)
        scheduleSuspend()
    }

    /// An idle voice, preferring one already started; when every voice is busy, the one closest to its end (its quiet
    /// tail is the least missed).
    private func freeVoice(now: ContinuousClock.Instant) -> Int {
        var idle: Int?
        var soonest = 0
        for index in voices.indices {
            if voices[index].busyUntil <= now {
                if voices[index].started { return index }
                idle = idle ?? index
            } else if voices[index].busyUntil < voices[soonest].busyUntil {
                soonest = index
            }
        }
        return idle ?? soonest
    }

    /// Starts the remaining voices one at a time after the engine starts, so a later burst of cues only schedules
    /// buffers. Each start waits for a hardware cycle; spacing them lets cues slip in between.
    private func scheduleWarmUp() {
        warmUpTask?.cancel()
        warmUpTask = Task {
            repeat {
                try? await Task.sleep(for: .milliseconds(20))
            } while !Task.isCancelled && self.startIdleVoice()
        }
    }

    /// Starts one voice that is not started yet; false when none is left or the engine is not running.
    private func startIdleVoice() -> Bool {
        guard engine.isRunning, let index = voices.firstIndex(where: { !$0.started }) else { return false }
        voices[index].node.play()
        voices[index].started = true
        return true
    }

    // MARK: Engine

    /// Builds the graph once: mono voices → stereo sub-mixer → peak limiter → main mixer, all at 44.1 kHz (the main
    /// mixer converts to the hardware rate). Upmixing in the sub-mixer keeps the level the same on every device; a mono
    /// source fed straight to the main mixer comes out 3 dB louder when the hardware runs at 48 kHz.
    /// Returns false (and retries later) while there is no usable output device.
    private func buildGraphIfNeeded(now: ContinuousClock.Instant) -> Bool {
        switch graph {
        case .ready: return true
        case .unavailable(let retryAt) where now < retryAt: return false
        default: break
        }
        guard let format, let stereo = AVAudioFormat(standardFormatWithSampleRate: SoundSynth.sampleRate, channels: 2)
        else { return false }
        #if os(iOS)
        try? configureSession() // retried before every start until it succeeds
        #endif
        // Checked before touching the main mixer: wiring it to an output without channels would raise.
        let hardware = engine.outputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
            graph = .unavailable(retryAt: now + .seconds(5))
            return false
        }
        let submix = AVAudioMixerNode()
        engine.attach(submix)
        if let limiter = Self.makeLimiter() {
            engine.attach(limiter)
            engine.connect(submix, to: limiter, format: stereo)
            engine.connect(limiter, to: engine.mainMixerNode, format: stereo)
        } else {
            engine.connect(submix, to: engine.mainMixerNode, format: stereo)
        }
        voices = (0..<Self.voiceCount).map { _ in
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: submix, fromBus: 0, toBus: submix.nextAvailableInputBus, format: format)
            return Voice(node: node, busyUntil: now)
        }
        observeNotifications()
        engine.prepare()
        graph = .ready
        return true
    }

    /// Apple's peak limiter with a 4 ms look-ahead, so overlapping cues never clip; nil if the unit is missing.
    private static func makeLimiter() -> AVAudioUnitEffect? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        guard AudioComponentFindNext(nil, &description) != nil else { return nil }
        let limiter = AVAudioUnitEffect(audioComponentDescription: description)
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.004, 0)
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.04, 0)
        return limiter
    }

    /// Starts (or restarts) the engine for a cue. Failures back off (2 s, doubling to 30 s) so a missing device costs
    /// nothing.
    private func startEngineIfNeeded(now: ContinuousClock.Instant) -> Bool {
        guard buildGraphIfNeeded(now: now) else { return false }
        if engine.isRunning { return true }
        guard now >= nextStartAttempt else { return false }
        do {
            #if os(iOS)
            // Never start under the default solo-ambient category: it would stop the music of other apps.
            try configureSession()
            #endif
            try engine.start()
        } catch {
            startFailures += 1
            nextStartAttempt = now + .seconds(min(30, 1 << min(startFailures, 5)))
            return false
        }
        startFailures = 0
        engineWanted = true
        // Voices still marked started outlived an unplanned stop (hardware change, interruption) and no longer
        // render. Reset them now that the engine runs: stopping them while it was stopped blocks far longer.
        let started = ContinuousClock.now
        for index in voices.indices where voices[index].started {
            voices[index].node.stop()
            voices[index].started = false
            voices[index].busyUntil = started
        }
        scheduleWarmUp()
        // Every start gets its idle pause, even when no cue follows (a stale cue skipped, a restart after a change).
        activeUntil = max(activeUntil, started)
        scheduleSuspend()
        return true
    }

    private var idleDeadline: ContinuousClock.Instant { activeUntil + Self.idleTimeout }

    /// Pauses the engine once no cue has played for `idleTimeout`.
    private func scheduleSuspend() {
        guard suspendTask == nil else { return }
        suspendTask = Task {
            while self.idleDeadline > .now {
                do {
                    try await Task.sleep(until: self.idleDeadline, tolerance: .seconds(1), clock: .continuous)
                } catch {
                    return // cancelled by a media-services reset, which clears suspendTask itself
                }
            }
            self.suspendIfIdle()
        }
    }

    private func suspendIfIdle() {
        suspendTask = nil
        guard ContinuousClock.now >= idleDeadline else {
            scheduleSuspend()
            return
        }
        engineWanted = false
        warmUpTask?.cancel()
        guard engine.isRunning else { return }
        // Stopped while the engine still runs (about a millisecond each), the voices need no cleanup on restart.
        for index in voices.indices where voices[index].started {
            voices[index].node.stop()
            voices[index].started = false
        }
        engine.pause()
    }

    // MARK: System events

    /// Follows hardware changes and, on iOS, interruptions and media-services resets. The handlers only hop onto the
    /// audio queue: the engine posts its notification from its own thread and must not be called back synchronously.
    private func observeNotifications() {
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
        observers = [
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                Task { await self?.configurationChanged() }
            }
        ]
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: nil) { [weak self] note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            Task { await self?.interrupted(ended: ended) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: nil) { [weak self] _ in
            Task { await self?.mediaServicesReset() }
        })
        #endif
    }

    /// The hardware changed (output device, sample rate, headphones) and the engine stopped itself: restart it at once
    /// if it was in use; otherwise the next cue starts it.
    private func configurationChanged() {
        guard !engine.isRunning else { return }
        warmUpTask?.cancel()
        startFailures = 0
        nextStartAttempt = .now
        if engineWanted { _ = startEngineIfNeeded(now: .now) }
    }

    #if os(iOS)
    /// Ambient: mixes with other apps' audio and follows the silent switch. Set once (again after a media-services
    /// reset), before the engine first runs.
    private func configureSession() throws {
        guard !sessionConfigured else { return }
        try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [])
        sessionConfigured = true
    }

    /// A call, alarm or Siri stopped the engine (its voices are reset on the next start). When the interruption ends,
    /// the next cue may start it again at once, whatever back-off failed starts during the interruption had built up.
    private func interrupted(ended: Bool) {
        warmUpTask?.cancel()
        guard ended else { return }
        startFailures = 0
        nextStartAttempt = .now
    }

    /// The media server restarted, so every audio object is dead: start over with a new engine on the next cue.
    private func mediaServicesReset() {
        warmUpTask?.cancel()
        suspendTask?.cancel()
        suspendTask = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        voices = []
        engine = AVAudioEngine()
        graph = .notBuilt
        engineWanted = false
        startFailures = 0
        nextStartAttempt = .now
        sessionConfigured = false
    }
    #endif
}

private extension GameSound {
    /// The same cue requested again within this gap is merged with the first.
    var minimumGap: Duration {
        switch self {
        case .tap, .arrange, .draw, .takeDiscard, .putBack, .discard, .invalid: .milliseconds(35)
        case .meld, .ta7shi: .milliseconds(60)
        case .shuffleBend, .shuffleRiffle, .shuffleBridge, .deckSquare: .milliseconds(80)
        case .deal, .jokerSwap, .setComplete, .yourTurn, .win, .lose: .milliseconds(250)
        }
    }
}

// MARK: - Cue designs

/// The cue recipes: card sounds from filtered, seeded noise; chimes from additive bell partials.
/// The chimes share one key (C major) so cues that overlap stay consonant.
private enum SoundSynth {
    static let sampleRate = 44_100.0

    static func render(_ sound: GameSound) -> [Float] {
        let shape = shape(of: sound)
        var track = Track(seconds: shape.length, seed: seed(for: sound))
        switch sound {
        case .deal, .deckSquare: deckSquare(&track)
        case .shuffleBend: shuffleBend(&track)
        case .shuffleRiffle: shuffleRiffle(&track)
        case .shuffleBridge: shuffleBridge(&track)
        case .draw: draw(&track)
        case .takeDiscard: takeDiscard(&track)
        case .putBack: putBack(&track)
        case .arrange: arrange(&track)
        case .meld: meld(&track)
        case .ta7shi: ta7shi(&track)
        case .jokerSwap: jokerSwap(&track)
        case .setComplete: setComplete(&track)
        case .discard: discard(&track)
        case .yourTurn: yourTurn(&track)
        case .win: win(&track)
        case .lose: lose(&track)
        case .invalid: invalid(&track)
        case .tap: tap(&track)
        }
        return track.finished(peak: shape.peak, fadeOut: shape.fade)
    }

    /// Buffer length (s), loudest sample, and the fade that closes the tail (s).
    private static func shape(of sound: GameSound) -> (length: Double, peak: Float, fade: Double) {
        switch sound {
        case .deal, .deckSquare: (0.13, 0.32, 0.018)
        case .shuffleBend: (0.42, 0.22, 0.025)
        case .shuffleRiffle: (0.82, 0.4, 0.025)
        case .shuffleBridge: (0.70, 0.34, 0.025)
        case .draw: (0.19, 0.55, 0.012)
        case .takeDiscard: (0.22, 0.55, 0.03)
        case .putBack: (0.16, 0.5, 0.012)
        case .arrange: (0.1, 0.45, 0.02)
        case .meld: (0.9, 0.62, 0.25)
        case .ta7shi: (0.6, 0.56, 0.18)
        case .jokerSwap: (0.85, 0.7, 0.2)
        case .setComplete: (0.85, 0.66, 0.25)
        case .discard: (0.15, 0.7, 0.03)
        case .yourTurn: (0.45, 0.42, 0.12)
        case .win: (1.4, 0.75, 0.35)
        case .lose: (1.0, 0.55, 0.3)
        case .invalid: (0.2, 0.55, 0.05)
        case .tap: (0.04, 0.4, 0.012)
        }
    }

    /// A stable per-cue seed (FNV-1a of the cue's name; `hashValue` changes between launches).
    private static func seed(for sound: GameSound) -> UInt64 {
        sound.rawValue.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
    }

    /// Equal-tempered pitch of a MIDI note number (69 = A4 = 440 Hz).
    private static func note(_ midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }

    // MARK: Cards

    /// Dry paper fibres flexing under the dealer's thumbs. Irregular, broad-band and quiet;
    /// no pitched "boing" or continuous air sweep accompanies the bending cards.
    private static func shuffleBend(_ track: inout Track) {
        for index in 0..<18 {
            let at = 0.012 + Double(index) * 0.020 + track.random(-0.004...0.004)
            let level = track.random(0.16...0.38)
            track.burst(at: at, hz: track.random(1_000...2_200), q: 0.55, amp: level,
                        attack: 0.001, decay: track.random(0.003...0.007))
            track.burst(at: at + 0.002, hz: 4_100, q: 0.6, amp: level * 0.22,
                        attack: 0.0006, decay: 0.0025, filter: .highPass)
        }
    }

    /// Many closely spaced card-edge contacts, alternating between the two packets. Each
    /// tick is only a few milliseconds long and has a different paper texture and strength.
    private static func shuffleRiffle(_ track: inout Track) {
        let ticks = 34
        for index in 0..<ticks {
            let progress = Double(index) / Double(ticks - 1)
            let at = 0.008 + 0.73 * pow(progress, 0.88) + track.random(-0.0015...0.0015)
            let level = (0.62 + 0.32 * sin(Double.pi * progress)) * track.random(0.75...1.05)
            let edge = (index.isMultiple(of: 2) ? 2_400.0 : 3_500.0) * track.random(0.86...1.15)
            track.burst(at: at, hz: edge, q: 0.65, amp: level, attack: 0.0005, decay: 0.0024)
            track.burst(at: at, hz: track.random(650...1_100), q: 0.6, amp: 0.3 * level,
                        attack: 0.0007, decay: 0.004, filter: .lowPass)
        }
    }

    /// A lower, denser flutter as the arched cards settle flat. The little gaps widen toward
    /// the end; only card noise is used, with no musical spring effect or long hiss.
    private static func shuffleBridge(_ track: inout Track) {
        let ticks = 30
        for index in 0..<ticks {
            let progress = Double(index) / Double(ticks - 1)
            let at = 0.006 + 0.61 * pow(progress, 1.28) + track.random(-0.001...0.001)
            let level = (0.85 - 0.45 * progress) * track.random(0.8...1.1)
            track.burst(at: at, hz: track.random(1_500...2_800), q: 0.6, amp: level,
                        attack: 0.0006, decay: 0.003)
            track.burst(at: at + 0.001, hz: track.random(500...850), q: 0.55, amp: level * 0.38,
                        attack: 0.001, decay: 0.0045, filter: .lowPass)
        }
    }

    /// Two compact contacts as the deck is squared. Felt damps the sound immediately.
    private static func deckSquare(_ track: inout Track) {
        for (at, level) in [(0.004, 1.0), (0.055, 0.58)] {
            track.burst(at: at, hz: 1_250, q: 0.55, amp: level, attack: 0.0008, decay: 0.004)
            track.burst(at: at, hz: 440, q: 0.6, amp: level * 0.65,
                        attack: 0.0015, decay: 0.009, filter: .lowPass)
            track.burst(at: at, hz: 3_600, q: 0.65, amp: level * 0.2, attack: 0.0004, decay: 0.002)
        }
    }

    /// A card pulled off the stock: a soft slide that brightens as it speeds up.
    private static func draw(_ track: inout Track) {
        track.slide(at: 0, length: 0.18, from: 1_100, to: 2_600, q: 0.9, amp: 1, peak: 0.16, contact: 0.5, grain: 0.35,
                    sheen: 0.07)
    }

    /// The top discard slid into the hand, landing with a light tap.
    private static func takeDiscard(_ track: inout Track) {
        track.slide(at: 0, length: 0.15, from: 1_500, to: 2_400, q: 0.95, amp: 0.85, peak: 0.22, contact: 0.45, grain: 0.3,
                    sheen: 0.1)
        track.burst(at: 0.122, hz: 2_300, q: 1.4, amp: 0.55, decay: 0.006)
        track.burst(at: 0.122, hz: 760, q: 1, amp: 0.3, decay: 0.012)
    }

    /// A picked-up discard returned: a slide heard backwards (swells in, stops short, pitch falling).
    private static func putBack(_ track: inout Track) {
        track.slide(at: 0, length: 0.15, from: 2_600, to: 1_250, q: 0.95, amp: 1, peak: 0.72, grain: 0.3, sheen: 0.12)
    }

    /// Two tiny card-edge ticks.
    private static func arrange(_ track: inout Track) {
        for (at, hz, level) in [(0.004, 3_000.0, 1.0), (0.052, 3_450.0, 0.78)] {
            track.burst(at: at, hz: hz, q: 1.6, amp: level, decay: 0.005)
            track.burst(at: at, hz: hz * 0.36, q: 1.1, amp: 0.35 * level, decay: 0.008)
        }
    }

    /// A crisp flick onto the pile, the felt muffling its landing.
    private static func discard(_ track: inout Track) {
        track.burst(at: 0, hz: 3_800, q: 1.1, amp: 1, decay: 0.006) // the snap
        track.burst(at: 0, hz: 6_200, q: 1.2, amp: 0.3, decay: 0.003)
        track.burst(at: 0, hz: 1_500, q: 0.9, amp: 0.45, decay: 0.01) // the card's body
        track.tone(at: 0, hz: 118, amp: 0.22, decay: 0.03, from: 190, glide: 0.02) // felt thump
        track.burst(at: 0, hz: 420, q: 0.7, amp: 0.2, attack: 0.004, decay: 0.022, filter: .lowPass)
        track.burst(at: 0.036, hz: 2_700, q: 1.3, amp: 0.2, decay: 0.005) // it settles
        track.slide(at: 0.018, length: 0.1, from: 2_200, to: 1_400, q: 0.9, amp: 0.14, peak: 0.15, grain: 0.3)
    }

    // MARK: Table

    /// Cards laid on the felt with a soft thud, answered by a warm rising major third (C5, E5).
    private static func meld(_ track: inout Track) {
        feltThud(&track, at: 0)
        track.bell(at: 0.045, hz: note(72), amp: 0.42, decay: 0.55, timbre: .warm)
        track.bell(at: 0.125, hz: note(76), amp: 0.4, decay: 0.6, timbre: .warm)
    }

    /// A card added to a table meld: a placement tick and one bright chime (E6).
    private static func ta7shi(_ track: inout Track) {
        track.burst(at: 0, hz: 2_600, q: 1.4, amp: 0.6, decay: 0.007)
        track.burst(at: 0, hz: 900, q: 1, amp: 0.35, decay: 0.012)
        track.bell(at: 0.03, hz: note(88), amp: 0.5, decay: 0.38, timbre: .bright)
    }

    /// The showpiece: an airy whoosh carrying a fast ascending bell arpeggio (C major pentatonic, G5 to C7)
    /// and a scatter of sparkles.
    private static func jokerSwap(_ track: inout Track) {
        track.slide(at: 0, length: 0.78, from: 450, to: 5_500, q: 0.8, amp: 0.3, peak: 0.42, grain: 0.15, sheen: 0.2)
        for (index, midi) in [79.0, 81, 84, 86, 88, 91, 93, 96].enumerated() {
            let step = Double(index)
            track.bell(at: 0.006 + 0.042 * step, hz: note(midi), amp: 0.2 + 0.025 * step, decay: 0.34 - 0.012 * step,
                       timbre: .glass)
        }
        track.bell(at: 0.3, hz: note(100), amp: 0.1, decay: 0.3, timbre: .glass) // E7 halo on the top note
        track.sparkles(14, from: 0.1, to: 0.66, hz: 4_800...9_500, amp: 0.03...0.065)
    }

    /// A set's fourth card: the cards swept to the pile under a rolled C-major triad.
    private static func setComplete(_ track: inout Track) {
        track.burst(at: 0, hz: 2_400, q: 1.3, amp: 0.3, decay: 0.006)
        track.slide(at: 0, length: 0.36, from: 3_600, to: 900, q: 0.85, amp: 0.5, peak: 0.3, grain: 0.25, sheen: 0.15)
        for (index, midi) in [72.0, 76, 79].enumerated() {
            track.bell(at: 0.07 + 0.024 * Double(index), hz: note(midi), amp: 0.3, decay: 0.55, timbre: .warm)
        }
        track.bell(at: 0.15, hz: note(84), amp: 0.15, decay: 0.45, timbre: .glass)
    }

    /// The muffled thud of cards meeting felt.
    private static func feltThud(_ track: inout Track, at time: Double) {
        track.tone(at: time, hz: 92, amp: 0.55, decay: 0.05, from: 150, glide: 0.03)
        track.burst(at: time, hz: 520, q: 0.7, amp: 0.5, attack: 0.004, decay: 0.03, filter: .lowPass)
        track.burst(at: time, hz: 1_600, q: 0.9, amp: 0.32, decay: 0.012)
    }

    // MARK: Signals

    /// A gentle, soft bell (G5).
    private static func yourTurn(_ track: inout Track) {
        track.bell(at: 0, hz: note(79), amp: 0.5, decay: 0.17, timbre: .soft, attack: 0.007)
    }

    /// A bright little fanfare: C5 E5 G5 C6 rising, blooming into E6 G6 C7, with a few glints on top.
    private static func win(_ track: inout Track) {
        for (index, midi) in [72.0, 76, 79, 84].enumerated() {
            let step = Double(index)
            track.bell(at: 0.004 + 0.09 * step, hz: note(midi), amp: 0.3 + 0.02 * step, decay: 0.42, timbre: .fanfare)
        }
        for (midi, level) in [(88.0, 0.24), (91, 0.2), (96, 0.13)] {
            track.bell(at: 0.4, hz: note(midi), amp: level, decay: 0.62, timbre: .fanfare)
        }
        track.sparkles(8, from: 0.42, to: 1, hz: 5_000...9_000, amp: 0.02...0.04)
    }

    /// A soft descending minor phrase (E5, C5, A4).
    private static func lose(_ track: inout Track) {
        for (index, midi) in [76.0, 72, 69].enumerated() {
            let step = Double(index)
            track.bell(at: 0.19 * step, hz: note(midi), amp: 0.36, decay: 0.3 + 0.06 * step, timbre: .soft, attack: 0.008)
        }
    }

    /// A low, muted thump, with a woody overtone that small speakers can still play.
    private static func invalid(_ track: inout Track) {
        track.tone(at: 0, hz: 92, amp: 0.6, attack: 0.005, decay: 0.05, from: 140, glide: 0.04)
        track.tone(at: 0, hz: 265, amp: 0.2, attack: 0.005, decay: 0.03, from: 330, glide: 0.03)
        track.tone(at: 0, hz: 520, amp: 0.1, attack: 0.005, decay: 0.018, from: 600, glide: 0.02)
        track.burst(at: 0, hz: 380, q: 0.7, amp: 0.4, attack: 0.005, decay: 0.03, filter: .lowPass)
    }

    /// A tiny click.
    private static func tap(_ track: inout Track) {
        track.burst(at: 0, hz: 2_400, q: 2.2, amp: 0.8, decay: 0.0045)
        track.tone(at: 0, hz: 1_850, amp: 0.22, attack: 0.003, decay: 0.006)
    }
}

// MARK: - Synthesis kit

/// A bell's recipe: partials as (frequency ratio, level, decay relative to the note's).
private struct Timbre {
    struct Partial {
        let ratio: Double
        let gain: Double
        let decay: Double
    }

    let partials: [Partial]
    /// Level of a copy of the fundamental tuned 3 cents sharp: a slow beat that warms the tone.
    let twin: Double
    /// Level of the mallet's soft noise tick.
    let strike: Double

    init(_ partials: [(Double, Double, Double)], twin: Double, strike: Double) {
        self.partials = partials.map { Partial(ratio: $0.0, gain: $0.1, decay: $0.2) }
        self.twin = twin
        self.strike = strike
    }

    /// Round and mellow, mostly harmonic: the table chimes.
    static let warm = Timbre([(1, 1, 1), (2, 0.32, 0.55), (3, 0.12, 0.35), (4.16, 0.05, 0.22)], twin: 0.3, strike: 0.12)
    /// Nearly pure, with the faintest overtones: turn and loss signals.
    static let soft = Timbre([(1, 1, 1), (2, 0.18, 0.55), (3, 0.05, 0.35), (4.2, 0.02, 0.2)], twin: 0.25, strike: 0.05)
    /// Glockenspiel-like bar modes over an octave: a clear, bright chime.
    static let bright = Timbre([(1, 1, 1), (2, 0.3, 0.6), (2.76, 0.24, 0.45), (5.4, 0.08, 0.25), (8.93, 0.025, 0.12)],
                               twin: 0.15, strike: 0.22)
    /// Pure bar modes: glassy, for the magic of the Joker.
    static let glass = Timbre([(1, 1, 1), (2.76, 0.3, 0.5), (5.4, 0.1, 0.28), (8.93, 0.03, 0.14)], twin: 0.1, strike: 0.15)
    /// Full harmonic series with a little bar shimmer: bright but round, for the win.
    static let fanfare = Timbre([(1, 1, 1), (2, 0.42, 0.65), (3, 0.2, 0.45), (4.2, 0.08, 0.28), (5.4, 0.05, 0.2)],
                                twin: 0.2, strike: 0.18)
}

/// A mono render target and the few instruments every cue is built from.
private struct Track {
    enum Filter { case lowPass, bandPass, highPass }

    private var samples: [Float]
    private var noise: SeededNoise

    init(seconds: Double, seed: UInt64) {
        samples = [Float](repeating: 0, count: max(1, Int((seconds * SoundSynth.sampleRate).rounded())))
        noise = SeededNoise(seed: seed)
    }

    /// A value from the cue's own seeded stream, for humanised timing and pitch.
    mutating func random(_ range: ClosedRange<Double>) -> Double { noise.uniform(range) }

    /// A sine partial with a raised-cosine attack and an exponential decay, optionally gliding down from `startHz`.
    mutating func tone(at start: Double, hz: Double, amp: Double, attack: Double = 0.004, decay: Double,
                       from startHz: Double? = nil, glide: Double = 0.03) {
        let rate = SoundSynth.sampleRate
        let first = max(0, Int((start * rate).rounded()))
        guard first < samples.count, amp > 0, hz < rate * 0.45 else { return }
        let count = min(samples.count - first, Int((attack + decay * 8) * rate))
        let settle = exp(-1 / (glide * rate))
        let step = 2 * Double.pi / rate
        var envelope = AttackDecay(attack: attack, decay: decay)
        var offset = (startHz ?? hz) - hz
        var phase = 0.0
        samples.withUnsafeMutableBufferPointer { out in
            for index in 0..<count {
                out[first + index] += Float(amp * envelope.next() * sin(phase))
                phase += step * (hz + offset)
                if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                offset *= settle
            }
        }
    }

    /// Noise through a state-variable filter under a raised-cosine attack and an exponential decay:
    /// ticks, snaps and thuds.
    mutating func burst(at start: Double, hz: Double, q: Double = 1, amp: Double, attack: Double = 0.003,
                        decay: Double, filter: Filter = .bandPass) {
        let rate = SoundSynth.sampleRate
        let first = max(0, Int((start * rate).rounded()))
        guard first < samples.count, amp > 0 else { return }
        let count = min(samples.count - first, Int((attack + decay * 8) * rate))
        var envelope = AttackDecay(attack: attack, decay: decay)
        var resonator = StateVariableFilter(cutoff: hz, q: q)
        var source = noise
        samples.withUnsafeMutableBufferPointer { out in
            for index in 0..<count {
                let output = resonator.process(source.next() * envelope.next())
                let value = switch filter {
                case .lowPass: output.low
                case .bandPass: output.band
                case .highPass: output.high
                }
                out[first + index] += Float(amp * value)
            }
        }
        noise = source
    }

    /// A card sliding: noise through a band-pass swept from `startHz` to `endHz`, swelling to its loudest at `peak`
    /// (a fraction of `length`) and easing out to silence; `grain` roughens it like felt fibres, `sheen` adds paper.
    /// A non-zero `contact` is the level (of the peak) reached within 5 ms as the card is first touched.
    mutating func slide(at start: Double, length: Double, from startHz: Double, to endHz: Double, q: Double = 0.9,
                        amp: Double, peak: Double = 0.2, contact: Double = 0, grain: Double = 0.3, sheen: Double = 0.1) {
        let rate = SoundSynth.sampleRate
        let first = max(0, Int((start * rate).rounded()))
        let total = max(2, Int(length * rate))
        guard first < samples.count, amp > 0 else { return }
        let count = min(samples.count - first, total)
        let rise = min(total - 1, max(1, Int(Double(total) * peak)))
        let touch = contact > 0 ? min(rise - 1, Int(0.005 * rate)) : 0
        let smoothing = 1 - exp(-2 * Double.pi * 90 / rate)
        let textureScale = 1 / (0.577 * (smoothing / (2 - smoothing)).squareRoot()) // unit-variance texture
        var resonator = StateVariableFilter(cutoff: startHz, q: q)
        var source = noise
        var texture = 0.0
        samples.withUnsafeMutableBufferPointer { out in
            for index in 0..<count {
                if index % 8 == 0 {
                    resonator.tune(cutoff: startHz * pow(endHz / startHz, Double(index) / Double(total)), q: q)
                }
                let envelope: Double
                if index < touch {
                    envelope = contact * (0.5 - 0.5 * cos(Double.pi * Double(index) / Double(touch)))
                } else if index < rise {
                    let swell = 0.5 - 0.5 * cos(Double.pi * Double(index - touch) / Double(rise - touch))
                    envelope = touch > 0 ? contact + (1 - contact) * swell : swell
                } else {
                    envelope = pow(0.5 + 0.5 * cos(Double.pi * Double(index - rise) / Double(total - rise)), 1.6)
                }
                texture += smoothing * (source.next() - texture)
                let roughness = max(0, 1 + grain * texture * textureScale)
                let output = resonator.process(source.next() * envelope * roughness)
                out[first + index] += Float(amp * (output.band + sheen * output.high))
            }
        }
        noise = source
    }

    /// A struck bell: the timbre's partials (each decaying at its own rate), a detuned twin of the fundamental
    /// and a soft mallet tick.
    mutating func bell(at start: Double, hz: Double, amp: Double, decay: Double, timbre: Timbre, attack: Double = 0.004) {
        for partial in timbre.partials where hz * partial.ratio < 12_000 {
            tone(at: start, hz: hz * partial.ratio, amp: amp * partial.gain, attack: attack, decay: decay * partial.decay)
        }
        tone(at: start, hz: hz * 1.0018, amp: amp * timbre.twin, attack: attack, decay: decay * 0.8)
        burst(at: start, hz: min(hz * 4, 7_000), q: 1.2, amp: amp * timbre.strike, decay: 0.004)
    }

    /// Tiny, high sine glints scattered between `start` and `end`.
    mutating func sparkles(_ count: Int, from start: Double, to end: Double, hz: ClosedRange<Double>,
                           amp: ClosedRange<Double>) {
        for _ in 0..<count {
            let at = noise.uniform(start...end)
            let pitch = noise.uniform(hz)
            let level = noise.uniform(amp)
            let decay = noise.uniform(0.025...0.06)
            tone(at: at, hz: pitch, amp: level, attack: 0.003, decay: decay)
        }
    }

    /// The finished cue: DC removed, both ends faded to exact silence, scaled so the loudest sample is `peak`.
    func finished(peak: Float, fadeOut: Double) -> [Float] {
        let rate = SoundSynth.sampleRate
        var out = samples
        out.withUnsafeMutableBufferPointer { data in
            var previousIn: Float = 0
            var previousOut: Float = 0
            for index in data.indices { // one-pole DC blocker, about 10 Hz
                let value = data[index]
                previousOut = value - previousIn + 0.9986 * previousOut
                previousIn = value
                data[index] = previousOut
            }
            let fadeIn = min(data.count, max(1, Int(0.001 * rate)))
            for index in 0..<fadeIn {
                data[index] *= Float(0.5 - 0.5 * cos(Double.pi * Double(index) / Double(fadeIn)))
            }
            let fade = min(data.count, max(1, Int(fadeOut * rate)))
            for index in 0..<fade {
                data[data.count - fade + index] *= Float(0.5 + 0.5 * cos(Double.pi * Double(index + 1) / Double(fade)))
            }
            let loudest = data.reduce(Float(0)) { max($0, abs($1)) }
            guard loudest > 0 else { return }
            let gain = peak / loudest
            for index in data.indices { data[index] *= gain }
        }
        return out
    }
}

/// A raised-cosine attack into an exponential decay, one sample at a time.
private struct AttackDecay {
    private let rise: Int
    private let fall: Double
    private var index = 0
    private var level = 1.0

    init(attack: Double, decay: Double) {
        rise = max(1, Int(attack * SoundSynth.sampleRate))
        fall = exp(-1 / (decay * SoundSynth.sampleRate))
    }

    mutating func next() -> Double {
        if index < rise {
            index += 1
            return 0.5 - 0.5 * cos(Double.pi * Double(index - 1) / Double(rise))
        }
        defer { level *= fall }
        return level
    }
}

/// A zero-delay-feedback state-variable filter (Zavalishin's topology): stays stable while its cutoff sweeps.
private struct StateVariableFilter {
    private var k = 1.0
    private var a1 = 0.0
    private var a2 = 0.0
    private var a3 = 0.0
    private var state1 = 0.0
    private var state2 = 0.0

    init(cutoff: Double, q: Double) { tune(cutoff: cutoff, q: q) }

    mutating func tune(cutoff: Double, q: Double) {
        let g = tan(Double.pi * min(max(cutoff, 10), SoundSynth.sampleRate * 0.45) / SoundSynth.sampleRate)
        k = 1 / q
        a1 = 1 / (1 + g * (g + k))
        a2 = g * a1
        a3 = g * a2
    }

    /// One sample in; low-pass, unity-peak band-pass and high-pass out.
    mutating func process(_ input: Double) -> (low: Double, band: Double, high: Double) {
        let v3 = input - state2
        let v1 = a1 * state1 + a2 * v3
        let v2 = state2 + a2 * state1 + a3 * v3
        state1 = 2 * v1 - state1
        state2 = 2 * v2 - state2
        return (v2, k * v1, input - k * v1 - v2)
    }
}

/// SplitMix64: a tiny deterministic generator, so every cue renders identically each time.
private struct SeededNoise {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// White noise, uniform in -1..<1.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) * 0x1p-52 - 1
    }

    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (next() + 1) * 0.5 * (range.upperBound - range.lowerBound)
    }
}
