//
//  JoinRequestViews.swift
//  Sirr
//
//  The admin's side of joining by approval, from the outside in: the tag on
//  the exercise's card on Home, the banner at the top of its page and the red
//  dot on its details button, the «طلبات الانضمام» section all three lead to,
//  and the one modifier that keeps the list fresh while the page is open.
//

import SwiftUI
import Combine

// MARK: - The dot

/// Something behind this control is waiting for an answer. A dot and not a
/// number: the count is one tap away, beside the section's title.
struct AttentionDot: View {
    var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(.red)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct AttentionDotModifier: ViewModifier {
    let isOn: Bool
    let onGlass: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                if isOn {
                    // The corner of a round button's frame is where its rim
                    // passes the diagonal: a 14 pt dot sits right on it.
                    AttentionDot(size: onGlass ? 14 : 10)
                        .offset(x: onGlass ? 0 : 6, y: onGlass ? 0 : -5)
                        // A scale of 1 is no scale: Reduce Motion gets the fade alone.
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.4)))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isOn)
    }
}

extension View {
    /// Puts the dot on the icon's corner. Apply it to the glyph, before the
    /// frame that makes the tap target. For a button the system draws in its
    /// own bar, where nothing can be laid over the button itself.
    func attentionDot(_ isOn: Bool) -> some View {
        modifier(AttentionDotModifier(isOn: isOn, onGlass: false))
    }

    /// Puts the dot on the rim of a round glass button. Apply it after the
    /// button style: anything inside the label is tinted by the glass, which
    /// washed the red out to a pale pink nobody noticed.
    func attentionDotOnGlass(_ isOn: Bool) -> some View {
        modifier(AttentionDotModifier(isOn: isOn, onGlass: true))
    }
}

// MARK: - From the outside

/// On the exercise's card on Home, in the same capsule as «مشرف» beside it:
/// there is something to answer in here.
struct JoinRequestsTag: View {
    let count: Int
    var artName: String?

    var body: some View {
        EventPosterTag(symbol: "person.fill.badge.plus", title: count.counted(.joinRequest), artName: artName)
            // The poster is one button and says this in its own value.
            .accessibilityHidden(true)
    }
}

/// At the top of the exercise page, under its title: people are waiting, and
/// this is the way to them. One of the page's own rows; being first and
/// carrying the dot is all it needs to be noticed.
struct JoinRequestsBanner: View {
    let feed: HomeStore
    let teamID: UUID?
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var count: Int { teamID.map(feed.pendingJoinRequestCount(for:)) ?? 0 }

    var body: some View {
        // The group stays when the banner goes, so its leaving is animated.
        Group {
            if count > 0 {
                Button {
                    Haptics.impact(.light)
                    action()
                } label: {
                    EventActionRow(symbol: "person.fill.badge.plus",
                                   title: String(localized: "عندك \(count.counted(.joinRequest))"),
                                   needsAttention: true)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("يفتح طلبات الانضمام")
                .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: count)
    }
}

// MARK: - Accept or reject

/// The round pair every request row ends in: reject first, accept after it,
/// the same two the seat requests on the exercise page use.
struct RequestDecisionButtons: View {
    let name: String
    var isDisabled = false
    let onReject: () -> Void
    let onAccept: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onReject) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.red)
                    .frame(width: 36, height: 36)
                    .background(.red.opacity(0.1), in: .circle)
            }
            .accessibilityLabel("رفض طلب \(name)")

            Button(action: onAccept) {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(TamrinTheme.success)
                    .frame(width: 36, height: 36)
                    .background(TamrinTheme.success.opacity(0.1), in: .circle)
            }
            .accessibilityLabel("قبول طلب \(name)")
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }
}

// MARK: - The section

/// «طلبات الانضمام» on the exercise's details page, above the members: the
/// people who opened the invite link of a group that asks for approval.
/// Draws nothing when nobody is waiting, so the page keeps its spacing.
struct JoinRequestsSection: View {
    let feed: HomeStore
    let teamID: UUID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Why the last answer did not go through. Shown under the list, where
    /// the row came back to, rather than in an alert over it.
    @State private var errorMessage: String?

    var body: some View {
        let waiting = feed.joinRequests(for: teamID)
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                header(count: waiting.count)

                VStack(spacing: 8) {
                    ForEach(waiting) { request in
                        row(request)
                            .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
                    }
                }

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(TamrinFont.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.blurReplace)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: errorMessage)
            .transition(.opacity)
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 8) {
            Text("طلبات الانضمام")
                .font(TamrinFont.font(size: 17, weight: .bold))
                .foregroundStyle(.white)
            Text(count.formatted(.number.locale(.tamrin)))
                .font(TamrinFont.font(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .padding(.horizontal, 6)
                .frame(minWidth: 20, minHeight: 20)
                .background(.white.opacity(0.22), in: .capsule)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Not tappable: he is not a member yet, so there is no player to open.
    private func row(_ request: FeedJoinRequest) -> some View {
        MemberRowCard(
            name: request.name,
            avatarImageUrl: request.avatarUrl,
            avatarTint: .white.opacity(0.28),
            avatarForeground: .white
        ) {
            RequestDecisionButtons(
                name: request.name,
                onReject: { respond(to: request, accept: false) },
                onAccept: { respond(to: request, accept: true) }
            )
        }
    }

    private func respond(to request: FeedJoinRequest, accept: Bool) {
        errorMessage = nil
        // The row leaves with the tap, so the tap is where the hand is told.
        if accept {
            Haptics.success()
        } else {
            Haptics.impact(.light)
        }
        Task {
            let message = await feed.respond(toJoin: request, accept: accept, teamID: teamID)
            guard let message else { return }
            Haptics.error()
            errorMessage = message
        }
    }
}

private struct JoinRequestsMotion: ViewModifier {
    let feed: HomeStore
    let teamID: UUID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(
            reduceMotion ? nil : .smooth(duration: 0.3),
            value: feed.joinRequests(for: teamID).map(\.id)
        )
    }
}

extension View {
    /// For the stack that holds `JoinRequestsSection`: a row that leaves, and
    /// the member it becomes below, move as one change.
    func animatesJoinRequests(feed: HomeStore, teamID: UUID) -> some View {
        modifier(JoinRequestsMotion(feed: feed, teamID: teamID))
    }
}

// MARK: - Keeping the list fresh

private struct JoinRequestsWatch: ViewModifier {
    let feed: HomeStore
    let teamID: UUID?

    func body(content: Content) -> some View {
        content
            .task(id: teamID) {
                guard let teamID else { return }
                await feed.reloadJoinRequestsIfExpected(teamID)
                #if DEBUG
                await feed.playJoinRequestArrivalIfAsked(teamID: teamID)
                #endif
            }
            // A push that lands while the page is open: the banner says a
            // request came, and the dot should not wait for the next launch.
            .onReceive(NotificationCenter.default.publisher(for: .eventPushReceived)) { _ in
                guard let teamID else { return }
                Task { await feed.reloadJoinRequests(teamID) }
            }
    }
}

extension View {
    /// For an exercise page: reads who is waiting to join the group behind it
    /// when the page opens and when a push arrives. Does nothing for a member.
    func watchesJoinRequests(feed: HomeStore, teamID: UUID?) -> some View {
        modifier(JoinRequestsWatch(feed: feed, teamID: teamID))
    }
}
