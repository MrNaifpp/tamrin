import SwiftUI

/// A page standing as one step of a longer flow: which step it is, and what
/// happens at the end of it. Such a page has no way out of its own. It shows
/// the flow's, and only where the flow allows one.
struct FlowStep {
    let number: Int
    let count: Int
    /// He may leave: nobody is waiting for him any more.
    var isOptional = false
    let leave: () -> Void
    /// The step is done. The page keeps its button busy until this returns, so
    /// nothing flashes back between one step and the next.
    let finished: () async -> Void
}

/// Which step of a flow he is on: the marks the announcements turn their
/// pages with. A flow of one step has nothing to count.
struct FlowDots: View {
    let step: FlowStep

    var body: some View {
        if step.count > 1 {
            HStack(spacing: 6) {
                ForEach(1...step.count, id: \.self) { number in
                    Capsule()
                        .fill(number == step.number ? .white : .white.opacity(0.18))
                        .frame(width: number == step.number ? 20 : 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(String(localized: "الخطوة \(step.number.tamrinNumber) من \(step.count.tamrinNumber)"))
        }
    }
}

/// The flow's way out, dressed as the announcements dress theirs.
struct FlowLaterButton: View {
    let action: () -> Void

    var body: some View {
        Button("بعدين", action: action)
            .font(TamrinFont.font(size: 15, weight: .bold))
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .accessibilityIdentifier("flow-later")
    }
}
