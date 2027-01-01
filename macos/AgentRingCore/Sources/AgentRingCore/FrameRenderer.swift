import Foundation

/// RGB renderer, carried over from the original Node implementation.
///
/// The output is the same 24 × RGB byte array the service serves on `/frame`
/// and pushes over the TCP stream: layout, accent palette, per-state effects,
/// gamma, night mode and the power budget all live here.
public enum FrameRenderer {
    public static let ledCount = 24
    private static let maPerChannel = 20.0

    public static func render(
        _ snapshot: RingSnapshot,
        config: RingConfig,
        leds: Int = ledCount,
        topology: LedTopology = .ring,
        now: Double? = nil
    ) -> [UInt8] {
        guard leds > 0 else { return [] }
        let clock = now ?? snapshot.ts
        let t = snapshot.ts / 1_000
        let agents = selectAgents(snapshot.agents, config: config, now: clock)

        guard !agents.isEmpty else {
            return renderStandby(config: config, leds: leds, topology: topology, now: clock)
        }

        var lit: [Int: Light] = [:]
        if config.layout.mode == "split", agents.count > 1 {
            let segments = agents.count
            let baseSpan = leds / segments
            let extra = leds % segments
            var start = 0
            for (segment, agent) in agents.enumerated() {
                let span = Swift.max(1, baseSpan + (segment < extra ? 1 : 0))
                let usable = Swift.max(1, span - Int(config.layout.gapLeds.rounded()))
                for j in 0..<usable {
                    let index = topology.isRing ? (start + j) % leds : start + j
                    lit[index] = lightFor(
                        agent,
                        j: j,
                        size: usable,
                        t: t,
                        config: config,
                        segment: segment,
                        segments: segments,
                        topology: topology
                    )
                }
                start += span
            }
        } else if let agent = agents.first {
            for j in 0..<leds {
                lit[j] = lightFor(
                    agent,
                    j: j,
                    size: leds,
                    t: t,
                    config: config,
                    segment: 0,
                    segments: 1,
                    topology: topology
                )
            }
        }

        let brightness = effectiveBrightness(config, now: clock)
        var channels = [Double](repeating: 0, count: leds * 3)
        var estimatedMa = 0.0
        let gamma = config.display.gamma

        for (index, entry) in lit {
            let shaped = pow(Swift.max(0, entry.level), gamma) * brightness
            for channel in 0..<3 {
                let component = entry.color.components[channel] / 255
                let value = Swift.min(1, component * shaped)
                channels[index * 3 + channel] = value
                estimatedMa += value * maPerChannel
            }
        }

        let budget = config.display.currentLimitMa
        let scale = estimatedMa > budget ? budget / estimatedMa : 1
        var out = [UInt8](repeating: 0, count: leds * 3)
        for index in channels.indices {
            let value = Swift.min(1, Swift.max(0, channels[index] * scale))
            out[index] = UInt8((value * 255).rounded())
        }
        return out
    }

    // MARK: - Standby

    private static func renderStandby(
        config: RingConfig,
        leds: Int,
        topology: LedTopology = .ring,
        now: Double
    ) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: leds * 3)
        guard leds > 0 else { return out }
        let brightness = effectiveBrightness(config, now: now)
        let t = now / 1_000
        let speed = config.display.standbySpeed
        let mode = config.display.standby
        let spec = paletteSpec(config.display.standbyPalette)
        let baseColor = parseHex(config.display.standbyColor) ?? RGB(180, 190, 255)

        if mode == "orbit" {
            let cycle = t * speed * 4
            if topology.isStrip {
                let span = Double(leds)
                let phase = positiveRemainder(cycle, 2 * span)
                let position = phase <= span ? phase : 2 * span - phase
                for index in 0..<leds {
                    let delta = Double(index) - position
                    let level = 0.08 + 0.92 * exp(-(delta * delta) / (2 * 0.9 * 0.9))
                    if level <= 0.01 { continue }
                    let color = orbitColor(
                        spec: spec,
                        base: baseColor,
                        tail: Swift.min(1, abs(delta) / 3),
                        t: t,
                        speed: speed
                    )
                    paint(&out, index: index, color: color, level: level * brightness)
                }
                return out
            }
            let position = cycle.truncatingRemainder(dividingBy: Double(leds))
            let tailLength = Swift.min(2.5, Double(leds - 1))
            for index in 0..<leds {
                let behind = positiveRemainder(position - Double(index), Double(leds))
                var level = 0.0
                if behind <= tailLength {
                    let x = 1 - behind / tailLength
                    let smooth = x * x * (3 - 2 * x)
                    level = 0.08 + 0.92 * smooth
                }
                var delta = Double(index) - position
                if delta > Double(leds) / 2 { delta -= Double(leds) }
                if delta < -Double(leds) / 2 { delta += Double(leds) }
                let head = exp(-(delta * delta) / (2 * 0.42 * 0.42))
                level = Swift.max(level, head)
                if level <= 0.01 { continue }
                let tail = behind <= tailLength ? behind / tailLength : 0
                let color = orbitColor(spec: spec, base: baseColor, tail: tail, t: t, speed: speed)
                paint(&out, index: index, color: color, level: level * brightness)
            }
            return out
        }

        if mode == "breathe" {
            let slotSeconds = 2.8
            let slotFloat = (t * speed) / slotSeconds
            let slot = Int(floor(slotFloat))
            let progress = (slotFloat - Double(slot)) * 0.95
            let index = standbyIndex(slot, leds: leds)
            let level = levelAt(progress) * brightness
            paint(
                &out,
                index: index,
                color: ambientColor(spec: spec, base: baseColor, index: index, leds: leds, t: t, speed: speed),
                level: level
            )
            if slot > 0 {
                let previousProgress = progress + 0.95
                if previousProgress < 1 {
                    let previous = standbyIndex(slot - 1, leds: leds)
                    paint(
                        &out,
                        index: previous,
                        color: ambientColor(
                            spec: spec,
                            base: baseColor,
                            index: previous,
                            leds: leds,
                            t: t,
                            speed: speed
                        ),
                        level: levelAt(previousProgress) * brightness
                    )
                }
            }
            return out
        }

        let restIndex = topology.isStrip ? leds / 2 : 0
        paint(
            &out,
            index: restIndex,
            color: ambientColor(
                spec: spec,
                base: baseColor,
                index: restIndex,
                leds: leds,
                t: t,
                speed: speed
            ),
            level: 0.12 * brightness
        )
        return out
    }

    private static func standbyIndex(_ slot: Int, leds: Int) -> Int {
        var index = Int(floor(hash01(Double(slot * 37 + 11)) * Double(leds))) % leds
        if slot > 0 {
            let previous = Int(floor(hash01(Double((slot - 1) * 37 + 11)) * Double(leds))) % leds
            if index == previous { index = (index + 1) % leds }
        }
        return index
    }

    private static func levelAt(_ progress: Double) -> Double {
        0.03 + 0.87 * pow(sin(.pi * progress), 2)
    }

    private static func orbitColor(
        spec: PaletteSpec,
        base: RGB,
        tail: Double,
        t: Double,
        speed: Double
    ) -> RGB {
        switch spec.kind {
        case .hue:
            return hsv((t * speed * 60 + tail * 43).truncatingRemainder(dividingBy: 360), s: 0.9, v: 1)
        case .ramp:
            return sampleRamp(spec.stops, position: tail, cyclic: false) ?? base
        default:
            return base
        }
    }

    private static func ambientColor(
        spec: PaletteSpec,
        base: RGB,
        index: Int,
        leds: Int,
        t: Double,
        speed: Double
    ) -> RGB {
        switch spec.kind {
        case .hue:
            return hsv(
                (t * speed * 60 + Double(index) / Double(leds) * 360)
                    .truncatingRemainder(dividingBy: 360),
                s: 0.9,
                v: 1
            )
        case .ramp:
            let position = 0.5 - 0.5 * cos(Double(index) / Double(leds) * .pi * 2)
            return sampleRamp(spec.stops, position: position) ?? base
        default:
            return base
        }
    }

    // MARK: - Running sessions

    private struct Light {
        let color: RGB
        let level: Double
    }

    private static func selectAgents(
        _ agents: [RingAgentSnapshot],
        config: RingConfig,
        now: Double
    ) -> [RingAgentSnapshot] {
        var selected = agents.filter { agent in
            if let source = config.sources[agent.source], !source.enabled { return false }
            if agent.state == .idle, !config.layout.showIdle { return false }
            return true
        }
        selected = Array(selected.prefix(Swift.max(1, Int(config.layout.maxAgents.rounded()))))
        guard !selected.isEmpty else { return [] }
        if config.layout.mode == "focus" { return [selected[0]] }
        if config.layout.mode == "rotate" {
            let slot = Int(floor(now / 1_000 / Swift.max(1, config.layout.rotateSeconds)))
            return [selected[slot % selected.count]]
        }
        return selected
    }

    private static func lightFor(
        _ agent: RingAgentSnapshot,
        j: Int,
        size: Int,
        t: Double,
        config: RingConfig,
        segment: Int,
        segments: Int,
        topology: LedTopology = .ring
    ) -> Light {
        let sourceColor = sourceColor(agent.source, config: config)
        let speed = speedFor(agent.state, config: config)
        let localT = t * speed
        let span = Swift.max(1, size)
        let base = accentColor(
            config: config,
            state: agent.state,
            segment: segment,
            segments: segments,
            j: j,
            size: span,
            t: localT,
            sourceColor: sourceColor
        )
        let since = agent.sinceMs / 1_000

        switch agent.state {
        case .thinking:
            return effect(
                config.motion.effects.thinking,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed,
                topology: topology
            )
        case .tool:
            return effect(
                config.motion.effects.tool,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed,
                topology: topology
            )
        case .editing:
            return effect(
                config.motion.effects.editing,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed,
                topology: topology,
                seed: UInt32(truncatingIfNeeded: hashString(agent.key))
            )
        case .waiting:
            // "Needs your attention" should read as a calm pulse, not an
            // alarm: a gentle amber glow at roughly half brightness.
            return effect(
                config.motion.effects.waiting,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed * 0.6,
                topology: topology,
                accent: stateColor("waiting", config: config) ?? RGB(255, 170, 40),
                peak: 0.45
            )
        case .error:
            return effect(
                config.motion.effects.error,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed,
                topology: topology,
                accent: stateColor("error", config: config) ?? RGB(255, 48, 48)
            )
        case .done:
            return effect(
                config.motion.effects.done,
                base: base,
                j: j,
                size: span,
                t: localT,
                speed: speed,
                topology: topology,
                accent: stateColor("done", config: config) ?? RGB(40, 220, 110),
                since: since
            )
        case .idle:
            return Light(color: base, level: 0.08)
        }
    }

    private static func accentColor(
        config: RingConfig,
        state: RingState,
        segment: Int,
        segments: Int,
        j: Int,
        size: Int,
        t: Double,
        sourceColor: RGB
    ) -> RGB {
        let spec = paletteSpec(config.display.accent)
        switch spec.kind {
        case .state:
            return stateColor(state.rawValue, config: config) ?? sourceColor
        case .source:
            return sourceColor
        case .hue:
            let position = ringPosition(segment: segment, segments: segments, j: j, size: size)
            return hsv(
                (position * 360 + t * config.display.rainbowSpeed * 60)
                    .truncatingRemainder(dividingBy: 360),
                s: 0.85,
                v: 1
            )
        case .ramp:
            let position = ringPosition(segment: segment, segments: segments, j: j, size: size)
            return sampleRamp(spec.stops, position: position) ?? sourceColor
        case .mono:
            return sourceColor
        }
    }

    private static func ringPosition(segment: Int, segments: Int, j: Int, size: Int) -> Double {
        let count = Swift.max(1, segments)
        let within = size <= 1 ? 0.5 : (Double(j) + 0.5) / Double(size)
        let raw = (Double(segment) + within) / Double(count)
        return raw - floor(raw)
    }

    private static func sourceColor(_ source: String, config: RingConfig) -> RGB {
        if let hex = config.sources[source]?.color, let color = parseHex(hex) {
            return color
        }
        switch source {
        case "codex": return RGB(16, 163, 127)
        case "dsh": return RGB(77, 107, 254)
        case "claude": return RGB(217, 119, 87)
        case "trae": return RGB(255, 77, 77)
        case "workbuddy": return RGB(255, 159, 10)
        default: return RGB(140, 140, 160)
        }
    }

    private static func stateColor(_ state: String, config: RingConfig) -> RGB? {
        config.stateColors[state].flatMap(parseHex)
    }

    private static func speedFor(_ state: RingState, config: RingConfig) -> Double {
        switch state {
        case .thinking: return config.motion.speeds.thinking
        case .tool: return config.motion.speeds.tool
        case .editing: return config.motion.speeds.editing
        case .waiting: return config.motion.speeds.waiting
        case .done: return config.motion.speeds.done
        case .error: return config.motion.speeds.error
        case .idle: return 1
        }
    }

    // MARK: - Effects

    private static func effect(
        _ name: String,
        base: RGB,
        j: Int,
        size: Int,
        t: Double,
        speed: Double,
        topology: LedTopology = .ring,
        accent: RGB? = nil,
        since: Double = 0,
        seed: UInt32 = 0,
        peak: Double = 1
    ) -> Light {
        let color = accent ?? base
        let span = Swift.max(1, size)
        switch name {
        case "solid":
            return Light(color: color, level: 0.6)
        case "pulse":
            let wave = 0.5 + 0.5 * sin(t * 2 * .pi * 0.6)
            return Light(color: color, level: 0.04 + 0.9 * peak * pow(wave, 1.2))
        case "blink":
            return Light(
                color: color,
                level: Int(floor(t * 2.2)) % 2 == 0 ? 1 : 0.06
            )
        case "breathe":
            let wave = 0.5 + 0.5 * sin(t * 2 * .pi * 1.1)
            return Light(color: color, level: 0.03 + 0.92 * peak * pow(wave, 1.3))
        case "flash":
            if since > 8 { return Light(color: color, level: 0) }
            if since < 1.5 {
                return Light(
                    color: color,
                    level: Int(floor(since * 6 * speed)) % 2 == 0 ? 1 : 0.15
                )
            }
            return Light(color: color, level: 0.4)
        case "patches":
            return Light(color: color, level: rainLevel(j: j, span: span, t: t, seed: seed))
        case "comet":
            fallthrough
        default:
            if topology.isStrip {
                // A strip has no wrap-around: bounce the head instead of
                // teleporting the tail from the end back to the start.
                let spanD = Double(span)
                let phase = positiveRemainder(t * 5, 2 * spanD)
                let head = phase <= spanD ? phase : 2 * spanD - phase
                let tail = Double(Swift.max(2, Int((spanD / 4).rounded())))
                let delta = abs(Double(j) - head)
                let glow = exp(-(delta * delta) / (2 * 0.7 * 0.7))
                let trail = delta <= tail ? pow(1 - delta / tail, 2) * 0.55 : 0
                let shape = Swift.max(glow, trail)
                let baseLevel = span >= 8 ? 0.05 : 0.09
                let floor = baseLevel * 0.45
                return Light(color: color, level: floor + (1 - floor) * shape)
            }
            let head = (t * 5).truncatingRemainder(dividingBy: Double(span))
            let tail = Swift.max(2, Int((Double(span) / 4).rounded()))
            var delta = Double(j) - head
            if delta > Double(span) / 2 { delta -= Double(span) }
            if delta < -Double(span) / 2 { delta += Double(span) }
            let sigma = 0.7
            let headGlow = exp(-(delta * delta) / (2 * sigma * sigma))
            var tailGlow = 0.0
            if delta < 0 {
                let x = 1 + delta / Double(tail)
                if x > 0 { tailGlow = x * x * (3 - 2 * x) }
            }
            let shape = Swift.max(headGlow, tailGlow)
            let baseLevel = span >= 8 ? 0.05 : 0.09
            let floor = baseLevel * 0.45
            return Light(color: color, level: floor + (1 - floor) * shape)
        }
    }

    private static func rainLevel(j: Int, span: Int, t: Double, seed: UInt32) -> Double {
        let floor = span >= 8 ? 0.025 : 0.018
        var level = floor
        let drops = Swift.max(1, Swift.min(4, Int((Double(span) / 6).rounded())))
        let period = 1.2
        let life = 1.1
        let speed = Double(span) / 5
        let trailLength = Swift.max(1.2, Swift.min(3.2, Double(span) * 0.36))
        let segmentPhase = hash01(Double(seed) * 31 + 5) * period

        for k in 0..<drops {
            let shifted = t + segmentPhase + Double(k) * period / Double(drops)
                + hash01(Double(k) * 19 + 7) * 0.22
            let cycle = Int((shifted / period).rounded(.down))
            let age = shifted - Double(cycle) * period
            if age >= life { continue }

            let dropSeed = Double(cycle * 97 + k * 53) + Double(seed) * 17 + 11
            let fadeIn = Swift.min(1, age / 0.08)
            let fadeOut = pow(Swift.max(0, 1 - age / life), 1.25)
            let strength = (0.65 + 0.35 * hash01(dropSeed + 1)) * fadeIn * fadeOut
            if strength <= 0.01 { continue }

            let position = positiveRemainder(
                hash01(dropSeed) * Double(span) + speed * age,
                Double(span)
            )
            var delta = Double(j) - position
            if delta > Double(span) / 2 { delta -= Double(span) }
            if delta < -Double(span) / 2 { delta += Double(span) }

            let head = exp(-(delta * delta) / (2 * 0.55 * 0.55))
            var trail = 0.0
            if delta < 0 {
                let x = 1 + delta / trailLength
                if x > 0 { trail = 0.75 * x * x * (3 - 2 * x) }
            }
            level = Swift.max(level, (head + trail) * strength)
        }
        return Swift.min(1, level)
    }

    private static func paint(_ out: inout [UInt8], index: Int, color: RGB, level: Double) {
        let offset = index * 3
        out[offset] = UInt8((color.r * level).rounded())
        out[offset + 1] = UInt8((color.g * level).rounded())
        out[offset + 2] = UInt8((color.b * level).rounded())
    }

    // MARK: - Colour and time helpers

    private static func effectiveBrightness(_ config: RingConfig, now: Double) -> Double {
        let night = config.display.nightMode
        guard night.enabled else { return config.display.brightness }
        let date = Date(timeIntervalSince1970: now / 1_000)
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if isInNightWindow(minute, start: night.startMinute, end: night.endMinute) {
            return Swift.min(config.display.brightness, night.brightness)
        }
        return config.display.brightness
    }

    private static func isInNightWindow(_ minute: Int, start: Int, end: Int) -> Bool {
        if start == end { return false }
        if start < end { return minute >= start && minute < end }
        return minute >= start || minute < end
    }

    private static func positiveRemainder(_ value: Double, _ divisor: Double) -> Double {
        guard divisor > 0 else { return 0 }
        let remainder = value.truncatingRemainder(dividingBy: divisor)
        return remainder < 0 ? remainder + divisor : remainder
    }

    private static func hash01(_ n: Double) -> Double {
        var x = UInt32(truncatingIfNeeded: Int64(n)) ^ 0x9e37_79b9
        x = x &* 0x85eb_ca6b
        x ^= x >> 13
        x = x &* 0xc2b2_ae35
        x ^= x >> 16
        return Double(x) / 4_294_967_296
    }

    private static func hashString(_ text: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        // The original implementation hashes JavaScript UTF-16 code units, not Unicode scalars.
        for unit in text.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 16_777_619
        }
        return hash
    }

    private static func hsv(_ h: Double, s: Double, v: Double) -> RGB {
        let h = positiveRemainder(h, 360)
        let c = v * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = v - c
        let rgb: (Double, Double, Double)
        switch h {
        case ..<60: rgb = (c, x, 0)
        case ..<120: rgb = (x, c, 0)
        case ..<180: rgb = (0, c, x)
        case ..<240: rgb = (0, x, c)
        case ..<300: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        return RGB((rgb.0 + m) * 255, (rgb.1 + m) * 255, (rgb.2 + m) * 255)
    }

    private static func sampleRamp(_ stops: [RGB], position: Double, cyclic: Bool = true) -> RGB? {
        guard !stops.isEmpty else { return nil }
        if stops.count == 1 { return stops[0] }
        let count = stops.count
        let p = Swift.min(1, Swift.max(0, position))
        let x = cyclic
            ? positiveRemainder(p, 1) * Double(count)
            : p * Double(count - 1)
        let floorIndex = Int(floor(x))
        let index = cyclic ? floorIndex % count : Swift.min(count - 2, floorIndex)
        let k = x - Double(floorIndex)
        let from = stops[index]
        let to = stops[cyclic ? (index + 1) % count : index + 1]
        return RGB(
            from.r + (to.r - from.r) * k,
            from.g + (to.g - from.g) * k,
            from.b + (to.b - from.b) * k
        )
    }

    private enum PaletteKind {
        case state, source, hue, ramp, mono
    }

    private struct PaletteSpec {
        let kind: PaletteKind
        let stops: [RGB]
    }

    private static func paletteSpec(_ id: String) -> PaletteSpec {
        switch id {
        case "state": return PaletteSpec(kind: .state, stops: [])
        case "source": return PaletteSpec(kind: .source, stops: [])
        case "rainbow": return PaletteSpec(kind: .hue, stops: [])
        case "mono": return PaletteSpec(kind: .mono, stops: [])
        case "neon":
            return PaletteSpec(kind: .ramp, stops: [
                RGB(0, 229, 255), RGB(124, 77, 255), RGB(255, 45, 149),
            ])
        case "sunset":
            return PaletteSpec(kind: .ramp, stops: [
                RGB(255, 61, 110), RGB(255, 122, 69), RGB(255, 209, 102),
            ])
        case "mint":
            return PaletteSpec(kind: .ramp, stops: [
                RGB(46, 196, 182), RGB(76, 201, 240), RGB(168, 230, 207),
            ])
        case "aurora":
            return PaletteSpec(kind: .ramp, stops: [
                RGB(45, 212, 191), RGB(56, 189, 248), RGB(129, 140, 248), RGB(168, 85, 247),
            ])
        case "ember":
            return PaletteSpec(kind: .ramp, stops: [
                RGB(255, 226, 168), RGB(255, 181, 107), RGB(255, 122, 89), RGB(255, 94, 122),
            ])
        default:
            return PaletteSpec(kind: .state, stops: [])
        }
    }

    private static func parseHex(_ value: String?) -> RGB? {
        guard let value else { return nil }
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy({ $0.isHexDigit }) else { return nil }
        guard let number = UInt32(text, radix: 16) else { return nil }
        return RGB(
            Double((number >> 16) & 0xff),
            Double((number >> 8) & 0xff),
            Double(number & 0xff)
        )
    }
}

private struct RGB {
    let r: Double
    let g: Double
    let b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    var components: [Double] { [r, g, b] }
}
