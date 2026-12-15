import SwiftUI
import UIKit
import UserNotifications

extension EnvironmentValues {
    @Entry var canPromptForNotifications = true
}

/// Keep the first system permission request. The reminder is only for an
/// existing denial, never a second question immediately after tapping Deny.
struct HomeNotificationPrompt: ViewModifier {
    let ready: Bool
    @Environment(\.canPromptForNotifications) private var allowed
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastStatus: UNAuthorizationStatus?
    @State private var presented = false
    @State private var offered = false

    func body(content: Content) -> some View {
        let active = ready && allowed && scenePhase == .active
        content
            .sheet(isPresented: $presented) { NotificationReminderSheet() }
            .onChange(of: allowed) { _, canPresent in
                if !canPresent { presented = false }
            }
            .task(id: active) {
                guard active else { return }
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                guard !Task.isCancelled else { return }
                let previous = lastStatus
                lastStatus = status
                if status == .denied {
                    guard !offered else { return }
                    offered = true
                    presented = previous != .notDetermined
                } else if previous == nil || previous == .denied {
                    presented = false
                    await PushManager.shared.requestAuthorizationAndRegister()
                }
            }
    }
}

struct NotificationReminderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var openingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NotificationBell()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 36)

            VStack(alignment: .leading, spacing: 10) {
                Text("لا يفوتك التمرين")
                    .font(TamrinFont.title)
                    .accessibilityAddTraits(.isHeader)
                Text("ننبّهك إذا فتح التسجيل وقبل موعد التمرين.")
                    .font(TamrinFont.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 28)

            TamrinActionButton(
                title: String(localized: "تفعيل التنبيهات"),
                isLoading: openingSettings,
                tint: .white,
                labelColor: .black
            ) {
                openingSettings = true
                Task { await openSettings() }
            }
            .accessibilityHint("يفتح إعدادات الإشعارات في النظام")
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .accessibilityLabel("إغلاق")
            .padding(20)
        }
        .environment(\.layoutDirection, .tamrin)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.height(500)])
        .presentationDragIndicator(.hidden)
        .presentationBackground {
            LinearGradient(
                stops: [
                    .init(color: Color(white: 0.64), location: 0),
                    .init(color: Color(white: 0.34), location: 0.22),
                    .init(color: Color(white: 0.095), location: 0.63)
                ],
                startPoint: .top, endPoint: .bottom
            )
            .overlay {
                RadialGradient(
                    colors: [.white.opacity(0.54), .white.opacity(0.13), .clear],
                    center: UnitPoint(x: 0.5, y: 0.29),
                    startRadius: 8, endRadius: 170
                )
            }
        }
    }

    private func openSettings() async {
        defer { openingSettings = false }
        for path in [UIApplication.openNotificationSettingsURLString, UIApplication.openSettingsURLString] {
            if let url = URL(string: path), await UIApplication.shared.open(url) {
                dismiss()
                return
            }
        }
    }
}

/// The opening is a projected circle. Tilting the bell changes its visible
/// depth and which part of the swinging clapper the front lip occludes.
private struct NotificationBell: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || scenePhase != .active)) { timeline in
            let seconds = reduceMotion ? 0.0 : timeline.date.timeIntervalSince(start)
            Canvas { context, size in
                let phase = seconds * 2 * Double.pi / 4.6
                let swing = 0.32 * sin(phase * 2 + 0.45) * (0.65 + 0.35 * cos(phase))
                let tilt = 0.13 + 0.25 * cos(phase * 2 - 0.7)
                let scale = min(1.08, size.width / 310, size.height / 265)
                context.translateBy(x: size.width / 2, y: size.height / 2 + 8 * scale * sin(phase))
                context.scaleBy(x: scale, y: scale)

                context.translateBy(x: 0, y: -72)
                context.rotate(by: .radians(swing))
                context.translateBy(x: 0, y: 72)
                Self.draw(in: &context, tilt: tilt, swing: swing, phase: phase)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private static func draw(in context: inout GraphicsContext, tilt: Double, swing: Double, phase: Double) {
        let lip = 61 * cos(tilt)
        let depth = 92 * sin(tilt)
        let top = -76 * cos(tilt)
        let light = -18 + 52 * swing
        let knob = CGRect(x: -14, y: top - 15, width: 28, height: 25)
        context.fill(Path(ellipseIn: knob), with: .radialGradient(
            Gradient(colors: [.white, Color(white: 0.46)]),
            center: CGPoint(x: -4, y: top - 12), startRadius: 1, endRadius: 20
        ))

        if depth > 0 {
            let opening = Path(ellipseIn: CGRect(x: -92, y: lip - depth, width: 184, height: 2 * depth))
            context.fill(opening, with: .linearGradient(
                Gradient(colors: [Color(white: 0.20), Color(white: 0.36), Color(white: 0.52)]),
                startPoint: CGPoint(x: -4, y: lip - depth), endPoint: CGPoint(x: 6, y: lip + depth)
            ))
        }

        // The clapper lags behind the shell and hangs from an internal pivot.
        let lag = -swing + 0.19 * sin(2 * phase - 0.9)
        let ball = CGPoint(x: 85 * sin(lag), y: lip - 77 + 85 * cos(lag) - 23 * sin(tilt))
        var stem = Path()
        stem.move(to: CGPoint(x: 0, y: lip - 77))
        stem.addLine(to: ball)
        context.stroke(stem, with: .color(Color(white: 0.54)), lineWidth: 10)
        context.fill(Path(ellipseIn: CGRect(x: ball.x - 25, y: ball.y - 25, width: 50, height: 50)),
                     with: .radialGradient(Gradient(colors: [Color(white: 0.81), Color(white: 0.61), Color(white: 0.32)]),
                                           center: CGPoint(x: ball.x - 5, y: ball.y + 14),
                                           startRadius: 1, endRadius: 42))

        var shell = Path()
        shell.move(to: CGPoint(x: -92, y: lip))
        shell.addCurve(to: CGPoint(x: -65, y: 5),
                       control1: CGPoint(x: -90, y: lip - 24), control2: CGPoint(x: -70, y: lip - 24))
        shell.addCurve(to: CGPoint(x: 0, y: top),
                       control1: CGPoint(x: -58, y: top + 30), control2: CGPoint(x: -38, y: top))
        shell.addCurve(to: CGPoint(x: 65, y: 5),
                       control1: CGPoint(x: 38, y: top), control2: CGPoint(x: 58, y: top + 30))
        shell.addCurve(to: CGPoint(x: 92, y: lip),
                       control1: CGPoint(x: 70, y: lip - 24), control2: CGPoint(x: 90, y: lip - 24))
        shell.addCurve(to: CGPoint(x: 0, y: lip - depth),
                       control1: CGPoint(x: 92, y: lip - 0.5523 * depth),
                       control2: CGPoint(x: 50.81, y: lip - depth))
        shell.addCurve(to: CGPoint(x: -92, y: lip),
                       control1: CGPoint(x: -50.81, y: lip - depth),
                       control2: CGPoint(x: -92, y: lip - 0.5523 * depth))
        shell.closeSubpath()
        context.fill(shell, with: .radialGradient(
            Gradient(colors: [.white, Color(white: 0.85), Color(white: 0.64), Color(white: 0.48)]),
            center: CGPoint(x: light, y: top + 25), startRadius: 2, endRadius: 147
        ))
        context.fill(shell, with: .linearGradient(
            Gradient(colors: [.white.opacity(0.38), .clear, .black.opacity(0.06), .white.opacity(0.34)]),
            startPoint: CGPoint(x: -77, y: 0), endPoint: CGPoint(x: 75, y: 0)
        ))
        context.fill(shell, with: .linearGradient(
            Gradient(colors: [.clear, .white.opacity(0.29), .white.opacity(0.08)]),
            startPoint: CGPoint(x: 0, y: lip - depth - 27), endPoint: CGPoint(x: 0, y: lip - depth)
        ))
    }
}

#Preview {
    Color.gray.sheet(isPresented: .constant(true)) {
        NotificationReminderSheet()
    }
}
