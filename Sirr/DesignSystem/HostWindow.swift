import SwiftUI
import UIKit

/// The size and safe area of the window a view actually sits in.
///
/// On iPhone Duo the window changes size while the app runs (folded,
/// unfolded, rotated), and the scene's first window or its screen are not
/// necessarily this view's. Reading the hosting window keeps sheet sizing
/// tied to the space the view really has.
struct HostWindowMetrics: Equatable {
    var size: CGSize
    var safeArea: UIEdgeInsets
}

extension View {
    /// Reports the hosting window's metrics when the view joins a window and
    /// whenever that window's size or safe area changes.
    func onHostWindowChange(_ action: @escaping (HostWindowMetrics) -> Void) -> some View {
        background(HostWindowProbe(onChange: action).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct HostWindowProbe: UIViewRepresentable {
    var onChange: (HostWindowMetrics) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onChange = onChange
        view.report()
    }

    final class ProbeView: UIView {
        var onChange: ((HostWindowMetrics) -> Void)?
        private var last: HostWindowMetrics?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) {
                (view: ProbeView, _: UITraitCollection) in view.report()
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        func report() {
            guard let window else { return }
            let metrics = HostWindowMetrics(size: window.bounds.size, safeArea: window.safeAreaInsets)
            guard metrics != last else { return }
            last = metrics
            let onChange = onChange
            // Never write SwiftUI state from inside its own layout pass.
            DispatchQueue.main.async { onChange?(metrics) }
        }
    }
}
