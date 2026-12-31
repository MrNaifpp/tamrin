import SwiftUI

/// The last look before the players who still owe are asked for their share of
/// a session that has ended. There is one reminder left to send by then, so
/// there is nothing to pick: who it reaches, and the button that sends it.
struct PaymentRequestSheet: View {
    /// Players who have not paid: whoever paid never hears this.
    let recipients: Int
    /// What nobody left to ask means: they all paid, or nobody registered.
    let everyonePaid: Bool
    let share: Double
    /// Nil once it has gone out, or why it did not.
    let onSend: @MainActor () async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var isSending = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 13) {
                    Image(systemName: recipients == 0 && everyonePaid ? "checkmark" : "bell.badge.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(TamrinTheme.ink, in: .rect(cornerRadius: 15, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(headline)
                            .font(TamrinFont.headline)
                            .foregroundStyle(.primary)
                        if recipients > 0 {
                            Text("للي ما دفعوا قطتهم بس. قطة الواحد \(share.cleanAmount) ر.س")
                                .font(TamrinFont.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(TamrinTheme.card, in: .rect(cornerRadius: 22, style: .continuous))
                .accessibilityElement(children: .combine)

                if recipients > 0 {
                    Text("بعد الإرسال تقدر ترسل غيره بعد 60 دقيقة.")
                        .font(TamrinFont.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(TamrinFont.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                        .transition(.blurReplace)
                }

                TamrinActionButton(title: String(localized: "إرسال التنبيه"), isLoading: isSending) {
                    Task { await send() }
                }
                .disabled(recipients == 0 || isSending)
                .padding(.top, 12)
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .sheetContentHeight()
            .frame(maxHeight: .infinity, alignment: .top)
            .background(TamrinTheme.sheet)
            .animation(.smooth(duration: 0.26), value: errorMessage)
            .navigationTitle("طلب القطة")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء", role: .cancel) { dismiss() }
                        .disabled(isSending)
                }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .fittedSheet(minHeight: 240, includesNavigationBar: true)
        .interactiveDismissDisabled(isSending)
    }

    private var headline: LocalizedStringKey {
        if recipients > 0 { return "يوصل تنبيه بدفع القطة إلى \(recipients.counted(.player))" }
        return everyonePaid ? "كل المسجلين دفعوا قطتهم." : "ما فيه لاعبين مسجلين لتذكيرهم."
    }

    private func send() async {
        guard !isSending else { return }
        isSending = true
        errorMessage = nil
        let failure = await onSend()
        isSending = false
        if let failure {
            Haptics.error()
            errorMessage = failure
        } else {
            Haptics.success()
            dismiss()
        }
    }
}

/// «طلب القطة» among the organizer's tiles on a session that has ended. Once
/// a request is out the tile counts down to when the next one may go, the
/// same hour the server holds.
struct PaymentRequestTile: View {
    let lastSentAt: Date?
    let action: () -> Void

    static let cooldown: TimeInterval = 3600

    var body: some View {
        // Its own clock: a page that ticked every second would redraw the
        // whole roster to move two digits.
        TimelineView(Countdown(end: lastSentAt?.addingTimeInterval(Self.cooldown))) { timeline in
            let left = max((lastSentAt?.addingTimeInterval(Self.cooldown).timeIntervalSince(timeline.date)) ?? 0, 0)
            let isWaiting = left > 0
            Button(action: action) {
                EventActionTile(
                    symbol: isWaiting ? "bell.fill" : "bell.badge.fill",
                    title: isWaiting ? Self.clock(left) : String(localized: "طلب القطة")
                )
                .monospacedDigit()
                .opacity(isWaiting ? 0.8 : 1)
            }
            // Not `.plain`, which fades a disabled label: the time left is
            // the thing to read here.
            .buttonStyle(SpringCardPressStyle())
            .disabled(isWaiting)
            .accessibilityLabel("طلب القطة")
            .accessibilityValue(isWaiting ? Text("أُرسل. الزر يفتح بعد \(Self.clock(left))") : Text(verbatim: ""))
            .accessibilityHint(isWaiting ? "" : String(localized: "يرسل تنبيهًا بدفع القطة للي ما دفعوها"))
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// A beat every second until the hour is up, and none after it.
    private struct Countdown: TimelineSchedule {
        let end: Date?

        func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
            var next: Date? = start
            return AnyIterator {
                guard let now = next else { return nil }
                next = end.flatMap { end in now < end ? min(now.addingTimeInterval(1), end) : nil }
                return now
            }
        }
    }
}

#Preview {
    Color.black
        .sheet(isPresented: .constant(true)) {
            PaymentRequestSheet(recipients: 4, everyonePaid: true, share: 45) { nil }
        }
}
