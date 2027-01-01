import SwiftUI
import UIKit

/// A cover that comes up over the whole app, whatever the app is showing.
///
/// A `fullScreenCover` belongs to the view that asks for it. One asked for by
/// Home waits behind any page or sheet already open over Home, and goes down
/// with the page it was opened from. This one has a window of its own, so it
/// can come up over all of that and leaves it as it was. Inside, it is an
/// ordinary cover: it slides up, `dismiss` closes it, and its content can
/// present sheets and pickers.
@MainActor
final class OverAppCover {
    private var window: UIWindow?
    private weak var below: UIWindow?
    private let shown = Shown()

    @Observable
    fileprivate final class Shown {
        var isUp = false
    }

    /// `onGone` is called once the cover has finished leaving.
    /// Answers false when there is no window to stand over, as before the
    /// first scene is up.
    @discardableResult
    func present(onGone: @escaping () -> Void, @ViewBuilder content: @escaping () -> some View) -> Bool {
        guard window == nil else { return true }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
                ?? scenes.first(where: { $0.activationState == .foregroundInactive }) else { return false }
        below = scene.keyWindow
        // A keyboard left up in the window below would stay over this one.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)

        let host = UIHostingController(rootView: OverAppCoverRoot(shown: shown, content: content) { [weak self] in
            self?.takeDown()
            onGone()
        })
        host.view.backgroundColor = .clear
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.accessibilityViewIsModal = true
        // VoiceOver reads every visible window; the one below is covered.
        below?.accessibilityElementsHidden = true
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    /// Slides it down. `onGone` follows.
    func dismiss() { shown.isUp = false }

    private func takeDown() {
        below?.accessibilityElementsHidden = false
        below?.makeKey()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }
}

private struct OverAppCoverRoot<Content: View>: View {
    @Bindable var shown: OverAppCover.Shown
    @ViewBuilder let content: () -> Content
    let onGone: () -> Void

    init(shown: OverAppCover.Shown, @ViewBuilder content: @escaping () -> Content, onGone: @escaping () -> Void) {
        self.shown = shown
        self.content = content
        self.onGone = onGone
    }

    var body: some View {
        Color.clear
            .fullScreenCover(isPresented: $shown.isUp, onDismiss: onGone) {
                content()
                    // What `SirrApp` gives everything in the app's own window.
                    .applyAppFont()
                    .environment(\.locale, .tamrin)
                    .environment(\.layoutDirection, .tamrin)
            }
            .onAppear { shown.isUp = true }
    }
}
