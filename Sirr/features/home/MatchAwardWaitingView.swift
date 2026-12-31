import SwiftUI

/// What the organizer sees between naming his three and the vote going out:
/// who is ready, what each of the others is missing, and how long it can last.
///
/// The three stand where they stood while he was choosing them. The list under
/// them has gone, and what is left is the answer to the only two questions he
/// has now: whom to call, and until when.
struct MatchAwardWaitingView: View {
    let players: [MatchAwardPlayer]
    let waiting: MatchAward.Waiting

    var body: some View {
        VStack(spacing: 40) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(players) { nominee($0) }
            }
            .padding(.horizontal, 20)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 6) {
                    Text(waiting.opensAt.countdown(at: context.date))
                        .font(TamrinFont.font(size: 56, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.smooth(duration: 0.3), value: Int(context.date.timeIntervalSince1970))
                    Text("أقصى انتظار، وبعدها ينزل التصويت حتى لو بقي أحد.")
                        .font(TamrinFont.font(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(context.date < waiting.deadline
                         ? String(localized: "بعد \(waiting.deadline.countdown(at: context.date)) ننبّهك باسم اللي ما كمّل عشان تكلّمه.")
                         : String(localized: "كلّم اللي باقي الآن عشان يلحق."))
                        .font(TamrinFont.font(size: 13, weight: .regular))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.5))
                }
                .multilineTextAlignment(.center)
                // The sentences wrap. Without this they were cut at one line.
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 24)
        }
    }

    private func nominee(_ player: MatchAwardPlayer) -> some View {
        let isReady = !player.isMissingSomething
        let state = player.missingText(isMe: MatchAwardNominee.shared.isMe(player)) ?? String(localized: "جاهز")
        return VStack(spacing: 8) {
            MemberAvatar(name: player.name, size: 76, imageUrl: player.avatarURL)
                .opacity(isReady ? 1 : 0.55)
                .padding(5)
                .overlay {
                    // Closed once he is ready, open while something is missing.
                    Circle().strokeBorder(.white.opacity(isReady ? 0.9 : 0.35),
                                          style: StrokeStyle(lineWidth: 2.5, dash: isReady ? [] : [5, 5]))
                }
            Text(player.name.components(separatedBy: " ").first ?? player.name)
                .font(TamrinFont.font(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(state)
                .font(TamrinFont.font(size: 13, weight: .medium))
                .foregroundStyle(isReady ? .white.opacity(0.9) : .white.opacity(0.6))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.4), value: isReady)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.name)
        .accessibilityValue(state)
    }
}

extension MatchAwardPlayer {
    /// «باقي بطاقته»: what a nominee has not finished, or nil when he is ready.
    func missingText(isMe: Bool) -> String? {
        switch (needsCard == true, needsPlace == true) {
        case (true, true): isMe ? String(localized: "باقي بطاقتك ومنطقتك") : String(localized: "باقي بطاقته ومنطقته")
        case (true, false): isMe ? String(localized: "باقي بطاقتك") : String(localized: "باقي بطاقته")
        case (false, true): isMe ? String(localized: "باقي منطقتك") : String(localized: "باقي منطقته")
        case (false, false): nil
        }
    }
}

extension Sequence where Element == MatchAwardPlayer {
    /// Whose details the vote waits for: «بيانات فهد وخالد», and «بياناتك» for
    /// my own. Nil when everyone is ready.
    @MainActor var missingDetails: String? {
        let missing = filter(\.isMissingSomething)
        let names = missing.filter { !MatchAwardNominee.shared.isMe($0) }
            .map { $0.name.components(separatedBy: " ").first ?? $0.name }
            .formatted(.list(type: .and).locale(.tamrin))
        let mine = missing.contains { MatchAwardNominee.shared.isMe($0) }
        return switch (mine, names.isEmpty) {
        case (true, true): String(localized: "بياناتك")
        case (true, false): String(localized: "بياناتك وبيانات \(names)")
        case (false, false): String(localized: "بيانات \(names)")
        case (false, true): nil
        }
    }
}
