import SwiftUI

/// Asked once per account, before the first photo leaves the phone. App Review
/// 5.1.2(i): say who receives personal data for AI processing and get consent.
enum PlayerPortraitConsent {
    private static func key(_ userId: UUID) -> String { "playerPortraitConsent.\(userId.uuidString)" }
    static func isGiven(for userId: UUID) -> Bool { UserDefaults.standard.bool(forKey: key(userId)) }
    static func give(for userId: UUID) { UserDefaults.standard.set(true, forKey: key(userId)) }
}

struct PlayerPortraitConsentView: View {
    let onAgree: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "person.crop.square.badge.camera")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.secondary)
            Text("قبل ما نرسل صورتك")
                .font(TamrinFont.font(size: 26, weight: .bold))
            VStack(alignment: .leading, spacing: 12) {
                point(String(localized: "نرسل صورتك إلى OpenAI لتصميم صورة بطاقتك بأسلوب صور اللاعبين الرسمية."))
                point(String(localized: "تمرين لا يحتفظ بصورتك الأصلية. نحفظ صورة البطاقة فقط بعد ما توافق عليها."))
                point(String(localized: "صورة بطاقتك تظهر لزملائك في مساحة العمل."))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 24))

            VStack(spacing: 12) {
                Button(action: onAgree) {
                    Text("موافق، أكمل")
                        .font(TamrinFont.font(size: 17, weight: .medium))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(.white, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                Button("ليس الآن", action: onCancel)
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(24)
        .environment(\.layoutDirection, .tamrin)
        .environment(\.locale, .tamrin)
        .environment(\.colorScheme, .dark)
    }

    private func point(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("•").font(TamrinFont.font(size: 18, weight: .medium))
            Text(text).font(TamrinFont.font(size: 14, weight: .medium))
        }
        .foregroundStyle(.secondary)
    }
}

#Preview {
    PlayerPortraitConsentView(onAgree: {}, onCancel: {}).background(.black)
}
