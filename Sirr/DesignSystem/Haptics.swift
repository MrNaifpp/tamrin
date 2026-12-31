import UIKit

/// Single gate for every haptic in the app, so one settings toggle can switch
/// them all off. Call sites read the same as the raw generators they replaced.
@MainActor
enum Haptics {
    /// The settings sheet binds `@AppStorage` to this same key, so flipping the
    /// toggle is immediately visible here — no observation plumbing needed.
    static let enabledKey = "settings.hapticsEnabled"

    /// Absent means the toggle was never touched, and haptics ship on.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    // Reuse and prepare the generator so closely spaced beats remain crisp.
    private static let drumGenerator = UIImpactFeedbackGenerator(style: .rigid)

    static func drumRollPulse(intensity: CGFloat) {
        guard isEnabled else { return }
        drumGenerator.impactOccurred(intensity: intensity)
        drumGenerator.prepare()
    }

    /// One click of a control that is dragged across many stops. The same
    /// kept generator as the drum roll: a new one per click arrives late and
    /// soft once the finger moves quickly.
    static func click(intensity: CGFloat) {
        drumRollPulse(intensity: intensity)
    }

    /// Wakes the generator as the finger lands, so the first click is on time.
    static func prepareClicks() {
        guard isEnabled else { return }
        drumGenerator.prepare()
    }

    static func selection() {
        guard isEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success() {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func error() {
        guard isEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle, intensity: CGFloat? = nil) {
        guard isEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: style)
        if let intensity {
            generator.impactOccurred(intensity: intensity)
        } else {
            generator.impactOccurred()
        }
    }
}
