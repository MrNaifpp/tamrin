import SwiftUI
import UIKit

/// The wait while a portrait is generated, told as the card making itself.
///
/// A few points of light circle the middle. They double, then double again,
/// each time sooner than the last, spreading as they turn until they fill
/// the card's own shape. By then they are too many and too fine to tell
/// apart, and what is there is the card. It writes itself: the ratings count
/// up one after another, the overall, the position flicks and settles, the
/// name is typed. The portrait comes the same way: a few points turn in the
/// card until it is in, then multiply into it.
struct PlayerCardAssembly: View {
    let size: CGSize
    let name: String
    let position: String
    let overall: Int
    let scores: PlayerRatingScores
    var change: PlayerRatingChange? = nil
    /// The sport to letter the ratings for when the position can't say yet.
    var sportHint: RatingSport? = nil
    /// Nil while the portrait is being made.
    var portrait: Image?
    /// Called once the card is whole, with the real portrait in it.
    var onFinished: () -> Void = {}
    /// A fixed moment to show in place of the running clock, and when the
    /// portrait came in on it. For looking at one part of the story.
    var moment: Double? = nil
    var portraitMoment: Double = 0
    /// How far into the story to start, for a place that has less time to
    /// spend on the opening turns than the wait does.
    var lead: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = Date()
    private var origin: Date { appeared.addingTimeInterval(-lead) }
    @State private var readyAt: Date?
    /// The portrait, kept once it is in: the page takes its own copy back as
    /// it moves on, and the card should leave with its portrait still in it.
    @State private var arrived: Image?

    // The story, in seconds from the start.
    private static let gather = 2.4
    private static let multiply = 3.6
    private static var writeStart: Double { gather + multiply + 0.45 }
    private static let writeLength = 4.4
    private static var swarmStart: Double { writeStart + 0.3 }
    private static var photoStart: Double { writeStart + writeLength }
    private static let develop = 3.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || moment != nil)) { timeline in
            let t = moment ?? (reduceMotion ? 1000 : timeline.date.timeIntervalSince(origin))
            ZStack {
                glow(t)
                card(t)
            }
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: portrait != nil, initial: true) { _, ready in
            if ready, readyAt == nil { readyAt = .now }
            if let portrait { arrived = portrait }
        }
        .task(id: readyAt) {
            guard moment == nil, let start = developStart else { return }
            let end = origin.addingTimeInterval(start + Self.develop + 0.5)
            if !reduceMotion, end > .now {
                try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow))
            }
            guard !Task.isCancelled else { return }
            onFinished()
        }
        .accessibilityHidden(true)
    }

    /// When the portrait's points start to multiply: not before the card is
    /// written, and not before the portrait is in.
    private var developStart: Double? {
        let ready = moment == nil ? readyAt?.timeIntervalSince(origin) : portrait == nil ? nil : portraitMoment
        return ready.map { max(Self.photoStart, $0) }
    }

    private static func smooth(_ t: Double, _ a: Double, _ b: Double) -> Double {
        PlayerCardPoints.smooth(t, a, b)
    }

    private static func easeOut(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = min(max((t - a) / (b - a), 0), 1)
        return 1 - pow(1 - x, 3)
    }

    // MARK: The card

    /// The soft light the first points turn in; the card takes its place.
    private func glow(_ t: Double) -> some View {
        let level = PlayerCardPoints.level(t, from: Self.gather, over: Self.multiply)
        let pulse = 0.85 + 0.15 * sin(t * 1.8)
        return RadialGradient(colors: [.white.opacity(0.2 * pulse), .white.opacity(0.05), .clear],
                              center: .center, startRadius: 0, endRadius: size.width * 0.55)
            .frame(width: size.width * 1.3, height: size.width * 1.3)
            .blur(radius: 10)
            .opacity(Self.smooth(t, 0, 0.8) * (1 - Self.smooth(level, 0.8, 3.4)))
            .allowsHitTesting(false)
    }

    /// The card: seen through its points until they have closed up, then
    /// written, then waiting on its portrait.
    private func card(_ t: Double) -> some View {
        let level = PlayerCardPoints.level(t, from: Self.gather, over: Self.multiply)
        let state = written(at: t - Self.writeStart)
        let developing = developStart.map { PlayerCardPoints.level(t, from: $0, over: Self.develop) } ?? 0
        let developed = developing >= PlayerCardPoints.solid
        // Points that cannot turn are only specks, so with motion reduced
        // the portrait's place stays empty until the portrait is in.
        let waits = t >= Self.swarmStart && !developed && !reduceMotion
        let layer: ((AnyView) -> AnyView)? = waits ? { photo in portraitPoints(photo, t: t, level: developing) } : nil
        return PlayerCardView(name: state.name, position: state.position, overall: state.overall,
                              scores: state.scores, portrait: t >= Self.swarmStart ? portrait ?? arrived : nil,
                              change: developed ? change : nil, sportHint: sport,
                              lettering: Self.smooth(t, Self.writeStart, Self.writeStart + 0.25),
                              portraitLayer: layer)
            .frame(width: size.width, height: size.height)
            .mask {
                if level < PlayerCardPoints.solid {
                    PlayerCardPoints(size: size, centre: CGPoint(x: size.width / 2, y: size.height / 2),
                                     corner: PlayerCardView.cornerRadius * size.width / PlayerCardView.designSize.width,
                                     level: level,
                                     clock: PlayerCardPoints.turning(t, until: Self.gather, over: Self.multiply),
                                     time: t)
                        .opacity(Self.smooth(t, 0, 0.8))
                } else {
                    Rectangle()
                }
            }
    }

    /// The portrait's place in the card, in the card's design units: a few
    /// points turning while it is on its way, and then the portrait seen
    /// through them as they multiply.
    private func portraitPoints(_ photo: AnyView, t: Double, level: Double) -> AnyView {
        let design = PlayerCardView.designSize
        let since = t - Self.swarmStart
        let colour = Self.smooth(level, 0.3, 2.4)
        return AnyView(
            ZStack {
                Self.pointColour.opacity(1 - colour)
                photo.opacity(colour)
            }
            .frame(width: design.width, height: design.height)
            .mask {
                PlayerCardPoints(size: design, centre: CGPoint(x: design.width / 2, y: design.height * 0.446),
                                 unit: design.width / size.width, swarm: 0.62, dot: 0.8,
                                 level: level,
                                 clock: PlayerCardPoints.turning(since, until: developStart.map { $0 - Self.swarmStart },
                                                                 over: Self.develop),
                                 time: t)
            }
            .opacity(Self.smooth(since, 0, 1.2))
        )
    }

    /// The card's own gold, for the points that wait on the portrait.
    private static let pointColour = Color(hex: 0xAA9252)

    // MARK: Writing

    private struct Written {
        var name: String
        var position: String
        var overall: Int
        var scores: PlayerRatingScores
    }

    private var sport: RatingSport { PlayerPosition.exact(from: position)?.sport ?? sportHint ?? .football }

    private var attributes: [PlayerAttribute] {
        // Right to left, the top row and then the bottom, the way it reads.
        let columns = PlayerCardView.statColumns(for: sport).reversed()
        return columns.map(\.0) + columns.map(\.1)
    }

    /// What the card says `s` seconds into its writing: ratings first, one
    /// after another, then the overall, the position, and the name.
    private func written(at s: Double) -> Written {
        var counted = scores
        for (index, attribute) in attributes.enumerated() {
            let start = 0.3 + Double(index) * 0.22
            counted[attribute] = Int((Double(scores[attribute]) * Self.easeOut(s, start, start + 0.8)).rounded())
        }
        let overallStart = 0.3 + Double(attributes.count) * 0.22 + 0.2
        let shownOverall = Int((Double(overall) * Self.easeOut(s, overallStart, overallStart + 0.9)).rounded())

        let positionStart = overallStart + 0.6
        let options = sport.positions.map(\.rawValue)
        var shownPosition = ""
        if s >= positionStart {
            let flicks = Int((s - positionStart) / 0.12)
            shownPosition = flicks < 7 && !options.isEmpty ? options[flicks % options.count] : position
        }

        let nameStart = positionStart + 0.7
        let words = name.split(whereSeparator: \.isWhitespace).map(String.init)
        var typed: [String] = []
        var clock = nameStart
        for word in words {
            let letters = max(0, min(word.count, Int((s - clock) / 0.07)))
            if letters > 0 { typed.append(String(word.prefix(letters))) }
            clock += Double(word.count) * 0.07 + 0.2
        }
        return Written(name: typed.joined(separator: " "), position: shownPosition,
                       overall: shownOverall, scores: counted)
    }
}

/// The points the card and its portrait are made of, as a mask: opaque where
/// a point is. PlayerCardPoints.metal has how they multiply.
struct PlayerCardPoints: View {
    /// The space the points are drawn in, in its own units.
    var size: CGSize
    /// Where the first points circle.
    var centre: CGPoint
    /// That space's units to a point on screen.
    var unit: Double = 1
    /// The first circle's size and its points' size, against the page's own.
    var swarm: Double = 1
    var dot: Double = 1
    /// The corner the points keep inside, where they are the card's edge.
    var corner: Double? = nil
    /// How far the doubling has gone, from 0 to `solid`.
    var level: Double
    /// Seconds of turning so far, and seconds of everything else.
    var clock: Double
    var time: Double

    @Environment(\.displayScale) private var displayScale

    /// The level at which nothing is left between the points.
    static let solid = 7.0
    /// The points that circle before any other is there.
    private static let first = 38

    var body: some View {
        Rectangle().fill(.white).colorEffect(shader)
    }

    private var shader: Shader {
        let grain = swarm * unit
        let width = Double(size.width), height = Double(size.height)
        let middle = (x: Double(centre.x), y: Double(centre.y))
        // The circle the first points keep to, and how far it has opened
        // towards the furthest corner.
        let home = 84 * grain
        let far = hypot(max(middle.x, width - middle.x), max(middle.y, height - middle.y)) + 40 * unit
        let reach = home + (far - home) * Self.smooth(level, 0.2, 3.4)
        // Seen at a tilt at first, face on by the time it is the card.
        let tilt = 0.7 + 0.3 * Self.smooth(level, 0.4, 3.2)
        // Points shrink more slowly than they crowd, so they close up.
        let shrink = pow(2, -0.39 * level) * dot * unit
        let fine = pow(2, -level)
        let twinkle = 1 - Self.smooth(level, 2.5, 5)

        var seeds: [Float] = []
        seeds.reserveCapacity(Self.first * 5)
        for index in 0..<Self.first {
            let seed = Double(index)
            let angle = seed * 2.39996 + clock * (0.3 + Double(index % 5) * 0.025)
            let orbit = (12 + Double(index % 9) * 7 + sin(time * 0.7 + seed) * 12) * grain * reach / home
            let flicker = 0.35 + (sin(time + seed) + 1) * 0.3
            seeds += [Float(cos(angle) * orbit), Float(sin(angle) * orbit * tilt),
                      Float((1 + Double(index % 4) / 2) * shrink),
                      Float((index % 3 == 0 ? 3 : 0.5) * dot * unit * fine),
                      Float(flicker + (1 - flicker) * (1 - twinkle))]
        }
        return ShaderLibrary.playerCardPoints(
            .float2(size), .float2(centre),
            .float4(unit / Double(displayScale), corner ?? -1, 23 * grain, level),
            .float4(1.75 * shrink, 3 * dot * unit * fine, 0.15 * 23 * grain * fine, twinkle),
            .float4(clock * 0.35, 0.8 * Self.smooth(level, 0, 3.5), 60 * grain, tilt),
            .float4(reach, 30 * grain * (1 - 0.6 * Self.smooth(level, 2, 4)),
                    Self.smooth(level, Self.solid - 1, Self.solid), time),
            .floatArray(seeds)
        )
    }

    static func smooth(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let x = min(max((t - a) / (b - a), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// How far the doubling has gone `length` seconds after `start`. Every
    /// level is four times the points, and each takes less time than the last.
    static func level(_ t: Double, from start: Double, over length: Double) -> Double {
        let x = min(max((t - start) / length, 0), 1)
        return solid * (exp(1.6 * x) - 1) / (exp(1.6) - 1)
    }

    /// Seconds of turning by `t`: steady while the points only circle, a
    /// little quicker once they multiply, and still before the last and
    /// finest of them land, so that those close up on a surface at rest.
    static func turning(_ t: Double, until start: Double?, over length: Double) -> Double {
        guard let start, t > start else { return t }
        let span = length * 0.9
        let x = min((t - start) / span, 1)
        return start + span * (x + x * x - x * x * x)
    }
}

#if DEBUG
extension PlayerCardAssembly {
    /// A stand-in portrait, placed the way a generated one is.
    static let demoPortrait: UIImage? = {
        guard let cutout = UIImage(named: "MatchAwardDemoAhmed") else { return nil }
        let canvas = PlayerPortraitLayout.size
        let slot = CGRect(x: canvas.width * 0.1, y: canvas.height * 0.045,
                          width: canvas.width * 0.8, height: canvas.height * 0.875)
        let scale = min(slot.width / cutout.size.width, slot.height / cutout.size.height)
        let fitted = CGSize(width: cutout.size.width * scale, height: cutout.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 0.5
        return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            cutout.draw(in: CGRect(x: slot.midX - fitted.width / 2, y: slot.midY - fitted.height / 2,
                                   width: fitted.width, height: fitted.height))
        }
    }()
}

/// `-demoPlayerCardStrip`: the assembly held at a row of moments, to look at
/// any part of it without waiting for it. `-stripFrom 4 -stripStep 0.25`
/// picks the moments, `-stripColumns 1` shows them full size, and
/// `-stripPortraitAt 14` has the portrait come in at that second.
struct PlayerCardAssemblyStrip: View {
    var body: some View {
        let defaults = UserDefaults.standard
        let from = defaults.double(forKey: "stripFrom")
        let step = defaults.object(forKey: "stripStep") == nil ? 0.5 : defaults.double(forKey: "stripStep")
        let columns = defaults.object(forKey: "stripColumns") == nil ? 3 : max(defaults.integer(forKey: "stripColumns"), 1)
        let rows = columns == 1 ? 2 : 4
        let arrives = defaults.object(forKey: "stripPortraitAt") == nil ? nil : defaults.double(forKey: "stripPortraitAt")
        let width = columns == 1 ? 220.0 : 116.0
        let card = CGSize(width: 220, height: 220 / PlayerCardView.aspectRatio)
        VStack(spacing: 6) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(0..<columns, id: \.self) { column in
                        let moment = from + step * Double(row * columns + column)
                        VStack(spacing: 2) {
                            PlayerCardAssembly(size: card, name: "فارس أبومالح", position: "وسط", overall: 84,
                                               scores: PlayerRatingScores(pace: 81, passing: 86, shooting: 79,
                                                                          stamina: 74, defending: 68, awareness: 88),
                                               portrait: arrives.flatMap { moment >= $0 ? Self.portrait : nil },
                                               moment: moment, portraitMoment: arrives ?? 0)
                                .scaleEffect(width / card.width)
                                .frame(width: width, height: width / PlayerCardView.aspectRatio)
                            Text(String(format: "%.2f", moment))
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.4).ignoresSafeArea())
    }

    private static let portrait = PlayerCardAssembly.demoPortrait.map { Image(uiImage: $0) }
}
#endif
