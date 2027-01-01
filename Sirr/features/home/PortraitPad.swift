import SwiftUI

/// Moves the portrait on the card: a small field of points under the card, and
/// a knob the finger carries from one to the next.
///
/// The portrait moves a whole click at a time and each click is felt, so the
/// finger always knows how far it has gone. The knob itself follows the finger
/// freely and only lands on a point when let go. The points it passes swell
/// toward it and settle behind it. While the finger is down the field grows
/// and the two middle lines light up, because lining the face up with the
/// middle is most of what anyone comes here for. The ring is where the
/// portrait was placed for him: passing it is a firmer click than the rest. At
/// rest the field is small: the card is what he is looking at.
struct PortraitPad: View {
    @Binding var framing: PlayerCardFraming
    @Binding var isTracking: Bool
    let restSize: CGSize
    let grownSize: CGSize

    /// Height for width, so a click is as far up as it is across.
    static let aspect = PortraitPadField.across.height / PortraitPadField.across.width

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var touching = false
    @State private var field = PortraitPadField()
    @State private var grip: Grip?
    /// The points only need drawing while something is still moving.
    @State private var isLive = false

    /// Where the drag began: the finger, and the knob under it, in points of
    /// the field.
    private struct Grip { let finger: CGPoint; let knob: CGPoint }
    private struct Activity: Equatable { let touching: Bool; let framing: PlayerCardFraming }

    private var size: CGSize { isTracking && !reduceMotion ? grownSize : restSize }

    var body: some View {
        surface
            .frame(width: size.width, height: size.height)
            // The finger is measured in this frame, which does not grow with
            // the field, so the growing never moves the portrait by itself.
            .frame(width: grownSize.width, height: restSize.height, alignment: .top)
            // Only the field at rest takes a touch: the portraits stand where
            // it will grow.
            .contentShape([.interaction, .accessibility],
                          Rectangle().size(width: restSize.width + 16, height: restSize.height)
                            .offset(x: (grownSize.width - restSize.width - 16) / 2))
            .gesture(drag)
            .onChange(of: touching) { _, now in if !now { release() } }
            .task(id: Activity(touching: touching, framing: framing)) {
                isLive = true
                guard !touching else { return }
                try? await Task.sleep(for: .seconds(1.2))
                if !Task.isCancelled { isLive = false }
            }
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityElement()
            .accessibilityLabel("موضع الصورة")
            .accessibilityValue(spokenPosition)
            .accessibilityIdentifier("portrait-pad")
            .accessibilityAction(named: "أعلى") { nudge(0, -1) }
            .accessibilityAction(named: "أسفل") { nudge(0, 1) }
            .accessibilityAction(named: "يمين") { nudge(1, 0) }
            .accessibilityAction(named: "يسار") { nudge(-1, 0) }
    }

    /// Drawn past the field's edge, or the knob in the hand would be cut
    /// straight across at the outermost points.
    private static let spill: CGFloat = 40

    private var surface: some View {
        TimelineView(.animation(paused: !isLive)) { timeline in
            Canvas { context, size in
                field.advance(to: timeline.date, target: CGPoint(x: framing.column, y: framing.row),
                              tracking: isTracking, still: reduceMotion)
                var context = context
                context.translateBy(x: Self.spill, y: Self.spill)
                field.draw(in: context, size: CGSize(width: size.width - 2 * Self.spill,
                                                     height: size.height - 2 * Self.spill))
            }
            .padding(-Self.spill)
        }
        .background(TamrinCard.fill, in: .rect(cornerRadius: isTracking ? 28 : 21, style: .continuous))
    }

    // MARK: Finger

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if grip == nil { land(value.startLocation) }
                guard let grip else { return }
                let cell = PortraitPadField.cell(in: reduceMotion ? restSize : grownSize)
                move(to: CGPoint(x: grip.knob.x + (value.location.x - grip.finger.x) / cell,
                                 y: grip.knob.y + (value.location.y - grip.finger.y) / cell))
            }
    }

    /// Touching the knob, or near enough, picks it up where it is. Touching
    /// anywhere else brings it there.
    private func land(_ point: CGPoint) {
        Haptics.prepareClicks()
        let cell = PortraitPadField.cell(in: restSize)
        let aimed = CGPoint(x: (point.x - grownSize.width / 2) / cell, y: (point.y - restSize.height / 2) / cell)
        let knob = CGPoint(x: framing.column, y: framing.row)
        let holds = hypot(aimed.x - knob.x, aimed.y - knob.y) < 2
        grip = Grip(finger: point, knob: holds ? knob : aimed)
        withAnimation(.spring(duration: 0.34, bounce: 0.18)) { isTracking = true }
        if holds { Haptics.click(intensity: 0.45) }
    }

    private func move(to point: CGPoint) {
        let columns = CGFloat(PlayerCardFraming.columns), rows = CGFloat(PlayerCardFraming.rows)
        let point = CGPoint(x: min(max(point.x, -columns), columns), y: min(max(point.y, -rows), rows))
        field.finger = point
        var next = framing
        next.column = Self.stop(near: point.x, from: framing.column)
        next.row = Self.stop(near: point.y, from: framing.row)
        guard next != framing else { return }
        let lined = (next.column == 0 && framing.column != 0) || (next.row == 0 && framing.row != 0)
        Haptics.click(intensity: next.isCentered ? 1 : lined ? 0.8 : 0.5)
        framing = next
    }

    /// A little past halfway before it lets go of a point, so a finger resting
    /// between two of them does not chatter.
    private static func stop(near value: CGFloat, from current: Int) -> Int {
        abs(value - CGFloat(current)) > 0.6 ? Int(value.rounded()) : current
    }

    private func release() {
        grip = nil
        field.finger = nil
        guard isTracking else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.12)) { isTracking = false }
    }

    // MARK: VoiceOver

    private func nudge(_ columns: Int, _ rows: Int) {
        framing.column = min(max(framing.column + columns, -PlayerCardFraming.columns), PlayerCardFraming.columns)
        framing.row = min(max(framing.row + rows, -PlayerCardFraming.rows), PlayerCardFraming.rows)
        Haptics.click(intensity: framing.isCentered ? 1 : 0.5)
    }

    private var spokenPosition: Text {
        if framing.isCentered { return Text("في الموضع الأصلي") }
        var parts: [String] = []
        if framing.column != 0 {
            let side = framing.column > 0 ? String(localized: "يمين") : String(localized: "يسار")
            parts.append("\(side) \(abs(framing.column).tamrinNumber)")
        }
        if framing.row != 0 {
            let side = framing.row < 0 ? String(localized: "أعلى") : String(localized: "أسفل")
            parts.append("\(side) \(abs(framing.row).tamrinNumber)")
        }
        return Text(verbatim: parts.formatted(.list(type: .and).locale(.tamrin)))
    }
}

/// The points and the knob between frames. A class, so a finger moving inside
/// one point redraws the field alone and never the card above it.
///
/// Everything is measured in cells, the gap from one point to the next, so the
/// field draws the same at rest and grown.
private final class PortraitPadField {
    /// Where the finger holds the knob; nil once it is let go.
    var finger: CGPoint?

    private var knob: CGPoint?
    private var speed = CGPoint.zero
    /// 0 at rest, 1 in the hand.
    private var held: CGFloat = 0
    private var heldSpeed: CGFloat = 0
    private var swell = [CGFloat](repeating: 0, count: width * height)
    private var last: Date?

    private static let columns = PlayerCardFraming.columns, rows = PlayerCardFraming.rows
    private static let width = columns * 2 + 1, height = rows * 2 + 1

    /// Clear around the points, in cells. Close to the corner's radius, so the
    /// last point of a corner is as far from the curve as the others are from
    /// the straight edges.
    private static let margin: CGFloat = 1.5
    /// The whole field, in cells.
    static let across = CGSize(width: CGFloat(columns * 2) + 2 * margin, height: CGFloat(rows * 2) + 2 * margin)

    static func cell(in size: CGSize) -> CGFloat {
        min(size.width / across.width, size.height / across.height)
    }

    func advance(to date: Date, target: CGPoint, tracking: Bool, still: Bool) {
        let goal = finger ?? target
        guard var knob, let last, !still else {
            self.knob = goal
            held = tracking ? 1 : 0
            self.last = date
            return
        }
        // A pause between frames is a pause in the motion, not a leap.
        let dt = CGFloat(min(max(date.timeIntervalSince(last), 0), 1 / 30))
        self.last = date
        guard dt > 0 else { return }

        // In the hand the knob keeps up with the finger; let go, it drops onto
        // its point with a small give.
        let pull: CGFloat = finger == nil ? 420 : 1500, drag: CGFloat = finger == nil ? 28 : 74
        // Short steps: springs this stiff blow up on a 30 fps frame.
        let steps = max(1, Int((dt * 240).rounded(.up)))
        let slice = dt / CGFloat(steps)
        for _ in 0..<steps {
            speed.x += ((goal.x - knob.x) * pull - speed.x * drag) * slice
            speed.y += ((goal.y - knob.y) * pull - speed.y * drag) * slice
            knob.x += speed.x * slice
            knob.y += speed.y * slice
            heldSpeed += (((tracking ? 1 : 0) - held) * 380 - heldSpeed * 26) * slice
            held += heldSpeed * slice
        }
        self.knob = knob

        let rise = 1 - exp(-34 * dt), fall = 1 - exp(-6.5 * dt)
        for row in 0..<Self.height {
            for column in 0..<Self.width {
                let away = hypot(CGFloat(column - Self.columns) - knob.x, CGFloat(row - Self.rows) - knob.y)
                let near = tracking ? max(0, 1 - max(0, away - 1.1) / 2.1) : 0
                let index = row * Self.width + column
                swell[index] += (near - swell[index]) * (near > swell[index] ? rise : fall)
            }
        }
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        guard let knob else { return }
        let cell = Self.cell(in: size)
        let held = min(max(held, 0), 1.15), hand = min(held, 1)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: size.width / 2 + x * cell, y: size.height / 2 + y * cell)
        }
        func disc(_ centre: CGPoint, _ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        }
        // At rest the lines cross at the knob and say where it is. In the hand
        // they move to the middle and say where it could go.
        func onLine(_ value: CGFloat, _ knob: CGFloat) -> CGFloat {
            let here = max(0, 1 - abs(value - knob) * 1.6), middle: CGFloat = value == 0 ? 1 : 0
            return here * (1 - hand) + middle * hand
        }

        for row in 0..<Self.height {
            for column in 0..<Self.width {
                let x = CGFloat(column - Self.columns), y = CGFloat(row - Self.rows)
                let swell = swell[row * Self.width + column]
                let line = max(onLine(x, knob.x), onLine(y, knob.y))
                if x == 0, y == 0 {
                    context.stroke(disc(place(0, 0), cell * (0.3 + 0.12 * swell)),
                                   with: .color(.white.opacity(0.55 + 0.45 * hand)), lineWidth: max(1.5, cell * 0.12))
                    continue
                }
                context.fill(disc(place(x, y), cell * (0.115 + 0.045 * line + 0.27 * swell)),
                             with: .color(.white.opacity(min(1, 0.3 + 0.58 * line + 0.6 * swell))))
            }
        }

        let centre = place(knob.x, knob.y)
        if hand > 0.01 {
            let reach = cell * 3.4
            context.fill(disc(centre, reach), with: .radialGradient(
                Gradient(colors: [.white.opacity(0.42 * hand), .clear]),
                center: centre, startRadius: cell, endRadius: reach))
        }
        context.fill(disc(centre, cell * (0.62 + 0.98 * held)), with: .color(.white))
    }
}

/// How large the player stands on the card: a tap for one click, or a finger
/// along the marks. It grows the way the language reads, as the rating ruler
/// does: larger is on the left in Arabic and on the right in English. The
/// field above it moves a picture, so there left is left in both.
struct PortraitSizeControl: View {
    @Binding var zoom: Int
    @Environment(\.layoutDirection) private var direction

    private static let range = -PlayerCardFraming.zooms...PlayerCardFraming.zooms
    @GestureState private var touching = false

    var body: some View {
        HStack(spacing: 6) {
            step("minus", -1)
                .accessibilityHidden(true)
            marks
            step("plus", 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("حجم اللاعب")
        .accessibilityValue(Text(verbatim: "\(Int((PlayerCardFraming(zoom: zoom).scale * 100).rounded()).tamrinNumber)%"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(zoom + 1)
            case .decrement: set(zoom - 1)
            default: break
            }
        }
        .accessibilityIdentifier("portrait-size")
    }

    private func step(_ symbol: String, _ change: Int) -> some View {
        Button { set(zoom + change) } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .opacity(Self.range.contains(zoom + change) ? 1 : 0.3)
    }

    private var marks: some View {
        GeometryReader { geo in
            let gap = geo.size.width / CGFloat(Self.range.count)
            PortraitSizeMarks(place: CGFloat(zoom), range: Self.range, gap: gap)
                .animation(.spring(duration: 0.26, bounce: 0.24), value: zoom)
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($touching) { _, state, _ in state = true }
                        .onChanged { touch in
                            // Counted from the left; the marks start on the right
                            // in Arabic.
                            let place = Int((touch.location.x / gap).rounded(.down))
                            set(direction == .rightToLeft ? Self.range.upperBound - place : Self.range.lowerBound + place)
                        }
                )
                .onChange(of: touching) { _, now in if now { Haptics.prepareClicks() } }
        }
        .frame(height: 44)
    }

    private func set(_ value: Int) {
        let value = min(max(value, Self.range.lowerBound), Self.range.upperBound)
        guard value != zoom else { return }
        Haptics.click(intensity: value == 0 ? 1 : 0.5)
        zoom = value
    }
}

/// The marks of the size, raised around one place.
///
/// A new size moves the place, and the chosen mark and the rise beside it are
/// both read from where it is. So the mark stays in the middle of its rise on
/// the way there too, instead of lighting up under the finger while the rise
/// is still sinking where the finger came from.
@Animatable
private struct PortraitSizeMarks: View {
    /// The chosen size, or somewhere on the way to it.
    var place: CGFloat
    @AnimatableIgnored let range: ClosedRange<Int>
    @AnimatableIgnored let gap: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(range, id: \.self) { mark in
                let past = place - CGFloat(mark)
                let near = max(0, 1 - abs(past) / 4), chosen = max(0, 1 - abs(past))
                // The marks up to the place are filled in, the rest are not.
                let filled = 0.22 + 0.4 * min(max(past + 1, 0), 1)
                Capsule()
                    .fill(.white.opacity(filled + (1 - filled) * chosen))
                    .frame(width: 3 + chosen, height: 10 + 16 * near * near)
                    .frame(width: gap)
            }
        }
    }
}
