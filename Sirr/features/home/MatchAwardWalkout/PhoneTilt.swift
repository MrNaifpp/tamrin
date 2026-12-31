import CoreMotion
import SwiftUI

/// How far something on the screen leans with the phone it is on.
///
/// Turn the phone to the right and it leans to the right, tip the phone back
/// and it leans back: a few degrees, and right behind the hand, so that it is
/// plainly his to move. A hand that only holds the phone hardly stirs it. What
/// counts is the turning, not how the phone is held: once the hand is still,
/// whichever way that leaves it, it comes slowly back to facing him.
///
/// An object of its own, so a turn redraws what turns and nothing else.
@MainActor @Observable
final class PhoneTilt {
    /// Degrees away from facing him.
    struct Angle: Equatable {
        /// Positive turns the right edge away.
        var yaw = 0.0
        /// Positive turns the top edge away.
        var pitch = 0.0
    }

    private(set) var angle = Angle()

    /// Made on first use: a view's state is written out again each time the
    /// view is, and this is not free.
    @ObservationIgnored private lazy var sensor = CMMotionManager()
    /// How far the hand has turned the phone.
    @ObservationIgnored private var turned = Angle()
    /// Where the card is on its way there, and how fast it is going. `angle`
    /// is the last of this that was worth drawing.
    @ObservationIgnored private var leaning = Angle()
    @ObservationIgnored private var speed = Angle()
    @ObservationIgnored private var lastSample: TimeInterval?
    @ObservationIgnored private var isRunning = false

    /// Its part of a turn. More than all of it, and it swung about with every
    /// move of the wrist. A third of it, and it only showed once the phone was
    /// turned too far to see the screen.
    private static let share = 0.55
    /// As far as it leans, and it gets harder on the way there.
    private static let limit = 5.5
    /// Degrees of turning that are only a hand holding a phone. They all but
    /// vanish, and a small turn he means gets through.
    private static let quiet = 1.0
    /// Degrees past which more turning changes nothing, so that turning back
    /// is answered at once.
    private static let furthest = 30.0
    /// Seconds until most of a turn is forgotten.
    private static let memory = 4.0
    /// How quickly it follows, per second. A tenth of a second behind the
    /// hand: enough to give it some weight. At a third of a second nobody
    /// could tell that it was their hand moving it.
    private static let pace = 16.0

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastSample = nil
        speed = Angle()
        #if DEBUG && targetEnvironment(simulator)
        startStandIn()
        #else
        guard sensor.isDeviceMotionAvailable else { return }
        sensor.deviceMotionUpdateInterval = 1 / 60
        sensor.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            follow(motion)
        }
        #endif
    }

    /// It stays as it was turned, for whoever left it to come back to.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        #if DEBUG && targetEnvironment(simulator)
        standIn?.cancel()
        #else
        sensor.stopDeviceMotionUpdates()
        #endif
    }

    func face() {
        turned = Angle()
        leaning = Angle()
        speed = Angle()
        angle = Angle()
    }

    private func follow(_ motion: CMDeviceMotion) {
        defer { lastSample = motion.timestamp }
        guard let lastSample else { return }
        // A gap in the readings is a gap, not one long turn.
        let time = min(max(motion.timestamp - lastSample, 0), 0.05)
        let rate = Self.onScreen(motion.rotationRate, in: Self.orientation)
        turn(right: rate.up * time * 180 / .pi, back: -rate.across * time * 180 / .pi, over: time)
    }

    /// The phone has turned this many degrees since the last time.
    private func turn(right: Double, back: Double, over time: Double) {
        let kept = exp(-time / Self.memory)
        turned.yaw = min(max((turned.yaw + right) * kept, -Self.furthest), Self.furthest)
        turned.pitch = min(max((turned.pitch + back) * kept, -Self.furthest), Self.furthest)
        // The same way the hand went, and as far whichever way that is.
        let hand = hypot(turned.yaw, turned.pitch)
        let lean = Self.limit * tanh((hypot(hand, Self.quiet) - Self.quiet) * Self.share / Self.limit)
        let part = hand > 0 ? lean / hand : 0
        Self.settle(&leaning.yaw, &speed.yaw, on: turned.yaw * part, over: time)
        Self.settle(&leaning.pitch, &speed.pitch, on: turned.pitch * part, over: time)
        // Lying on a table it is not redrawn for nothing.
        guard abs(leaning.yaw - angle.yaw) + abs(leaning.pitch - angle.pitch) > 0.01 else { return }
        angle = leaning
    }

    /// A spring that never swings past: it sets off gently, and it comes to
    /// rest gently.
    private static func settle(_ place: inout Double, _ speed: inout Double, on aim: Double, over time: Double) {
        let off = place - aim, push = (speed + pace * off) * time, kept = exp(-pace * time)
        place = aim + (off + push) * kept
        speed = (speed - pace * push) * kept
    }

    /// The sensor counts around the phone's own sides, whichever way up the
    /// page stands on it. `across` is around the line from the page's left to
    /// its right, and positive brings the top edge nearer. `up` is around the
    /// line from its foot to its head, and positive takes the right edge away.
    private static func onScreen(_ rate: CMRotationRate, in orientation: UIInterfaceOrientation) -> (across: Double, up: Double) {
        switch orientation {
        case .landscapeRight: (-rate.y, rate.x)
        case .landscapeLeft: (rate.y, -rate.x)
        case .portraitUpsideDown: (-rate.x, -rate.y)
        default: (rate.x, rate.y)
        }
    }

    private static var orientation: UIInterfaceOrientation {
        UIApplication.shared.connectedScenes.lazy
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .effectiveGeometry.interfaceOrientation ?? .portrait
    }

    #if DEBUG && targetEnvironment(simulator)
    // The simulator has nothing to turn. A finger across the page stands in
    // for the hand: to the right turns the phone to the right, up tips its top
    // away. It goes through the same arithmetic as the sensor's readings.
    @ObservationIgnored private var standIn: Task<Void, Never>?
    @ObservationIgnored private var finger = CGSize.zero
    @ObservationIgnored private var answered = CGSize.zero

    func drag(to finger: CGSize) {
        // A new drag starts from nothing.
        if abs(finger.width) + abs(finger.height) < abs(answered.width) + abs(answered.height) - 40 { answered = .zero }
        self.finger = finger
    }

    private func startStandIn() {
        standIn = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.0 / 60))
                guard let self else { return }
                turn(right: (finger.width - answered.width) * 0.2, back: -(finger.height - answered.height) * 0.2, over: 1.0 / 60)
                answered = finger
            }
        }
    }
    #endif
}

extension View {
    /// In the simulator, where there is no phone to turn, a finger across the
    /// view does it. Nothing at all anywhere else.
    @ViewBuilder
    func turnsPhoneInSimulator(_ tilt: PhoneTilt) -> some View {
        #if DEBUG && targetEnvironment(simulator)
        contentShape(.rect)
            .simultaneousGesture(DragGesture().onChanged { tilt.drag(to: $0.translation) })
        #else
        self
        #endif
    }
}

/// Turns the card with the phone. Only this is drawn again for a turn: the
/// card, its light and its shadow are given to it finished.
struct TurnsWithPhone: ViewModifier {
    /// Nil where nothing should move it.
    let tilt: PhoneTilt?

    func body(content: Content) -> some View {
        let angle = tilt?.angle ?? PhoneTilt.Angle()
        // Small turns add like vectors, so the two make one rotation with
        // one perspective instead of two stacked effects with one each.
        let amount = hypot(angle.yaw, angle.pitch)
        let axis: (x: CGFloat, y: CGFloat, z: CGFloat) = amount > 0
            ? (x: angle.pitch / amount, y: angle.yaw / amount, z: 0)
            : (x: 0, y: 1, z: 0)
        content.rotation3DEffect(.degrees(amount), axis: axis, perspective: 0.6)
    }
}
