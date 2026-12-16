//
//  PlayerCardAnnouncement.swift
//  Sirr
//
//  Man of the match, announced once on the first launch after the update.
//
//  The feature is three things that only make sense together: every player
//  has a card, after each session the group votes for one of three, and the
//  winner's card turns green. Someone who met the card alone would take it
//  for a profile picture, and someone who met the vote alone would be voting
//  between names. So the announcement tells it backwards, from the moment
//  everyone wants to be in to the one step that gets him there: the winner,
//  then the vote, then his own card being made. That last card is not a
//  description. It is his card, with his name and numbers, missing only the
//  photo, and the button under it opens the photo step in the same cover.
//

import SwiftUI

enum PlayerCardAnnouncement {
    private static let key = "player-card.announcement.seen"

    static var hasSeen: Bool { UserDefaults.standard.bool(forKey: key) }
    static func markSeen() { UserDefaults.standard.set(true, forKey: key) }
}

/// What Home opens over itself on launch. One at a time: two announcements
/// in a row read as an app that will not let you in.
enum HomeLaunchIntro: Identifiable {
    case rating, playerCard
    var id: Self { self }
}

struct PlayerCardAnnouncementCover: View {
    @Bindable var feed: HomeStore
    let onDone: () -> Void

    /// Set by the last card. The cover itself turns into the card's first
    /// step, so nothing closes and reopens between the invitation and the
    /// thing invited to.
    @State private var createsCard = false

    var body: some View {
        ZStack {
            if createsCard {
                PlayerCardPage(feed: feed)
                    .verticalBarHost()
                    .transition(.opacity)
            } else {
                PlayerCardAnnouncementPages(feed: feed, onCreate: {
                    withAnimation(.smooth(duration: 0.45)) { createsCard = true }
                }, onDone: onDone)
                // Hosted here, so «تخطٍ» has a bar to move into on iPhone Duo.
                .verticalBarHost()
                .transition(.opacity)
            }
        }
        // The card page's own ground, there from the start so the pages can
        // fade off it rather than cut to it.
        .presentationBackground {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.3)
            }.environment(\.colorScheme, .dark)
        }
    }
}

private struct PlayerCardAnnouncementPages: View {
    @Bindable var feed: HomeStore
    let onCreate: () -> Void
    let onDone: () -> Void

    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @State private var step = Self.firstStep
    @State private var summary: PlayerRatingSummary?
    /// His saved card, if he made one before this was announced: the last
    /// page then shows it finished and has nothing to ask of him.
    @State private var ownPortrait: UIImage?

    private enum Page: Int, CaseIterable { case award, vote, card }

    private var isLast: Bool { step == Page.allCases.count - 1 }
    private var hasCard: Bool { ownPortrait != nil }

    var body: some View {
        // The system pager, like the rating and registration cards: a swipe
        // moves both ways and «التالي» moves the same selection.
        TabView(selection: $step) {
            ForEach(Page.allCases, id: \.rawValue) { page in
                self.page(page).tag(page.rawValue)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) { controls }
        .background(TamrinTheme.page.ignoresSafeArea())
        .toolbar {
            // On iPhone Duo's cover screen the way out would sit under the
            // camera, so it moves to the system's vertical bar.
            if hasVerticalBar, showsWayOut {
                ToolbarItem(placement: .cancellationAction) { wayOut }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .environment(\.colorScheme, .dark)
        .task {
            ownPortrait = PlayerCardLibrary.shared.portrait(for: feed.currentUserID)
            summary = try? await feed.myPlayerRating()
        }
    }

    /// The last page's button starts something instead of ending the
    /// announcement, so that page keeps a way out too, named for what it is:
    /// the card can be made later from the profile. Only someone who already
    /// has a card gets a last page with nothing to leave.
    private var showsWayOut: Bool { !(isLast && hasCard) }

    private var wayOut: some View {
        Button(isLast ? String(localized: "بعدين") : String(localized: "تخطٍ")) { finish() }
    }

    /// Keeps its height on every page, so the titles do not move when the
    /// way out goes.
    private var topBar: some View {
        HStack {
            Spacer()
            if !hasVerticalBar, showsWayOut {
                wayOut
                    .buttonStyle(.plain)
                    .font(TamrinFont.font(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
        }
        .frame(height: 44)
        .padding(.horizontal, 22)
    }

    private func page(_ page: Page) -> some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                VStack(spacing: 12) {
                    Text(title(page))
                        .font(TamrinFont.font(size: 27, weight: .bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    Text(detail(page))
                        .font(TamrinFont.font(size: 16, weight: .regular))
                        .foregroundStyle(.white.opacity(0.66))
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                }
                .padding(.horizontal, 28)

                Spacer(minLength: 0)

                // Cards stand taller than the symbols the other announcements
                // carry, so the art takes more of the page than half.
                let band = CGSize(width: proxy.size.width, height: proxy.size.height * 0.62)
                art(page, in: band)
                    .frame(width: band.width, height: band.height)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Built only while its page is the one on screen. The pager keeps the
    /// neighbours alive, and each of these tells its story once, from the
    /// start, to someone who is looking.
    @ViewBuilder
    private func art(_ page: Page, in band: CGSize) -> some View {
        if step == page.rawValue {
            switch page {
            case .award:
                AnnouncementAwardArt(height: min(band.height - 36, 400))
            case .vote:
                AnnouncementVoteArt(band: band)
            case .card:
                let width = min(260, (band.height - 28) * PlayerCardView.aspectRatio)
                PlayerCardAssembly(size: CGSize(width: width, height: width / PlayerCardView.aspectRatio),
                                   name: name, position: position, overall: overall, scores: scores,
                                   change: summary?.change,
                                   portrait: ownPortrait.map { Image(uiImage: $0) },
                                   lead: 1.3)
                    .accessibilityElement()
                    .accessibilityLabel(String(localized: "بطاقتك"))
            }
        }
    }

    // His own card, read the way the card page reads it.
    private var name: String { feed.profileName.isEmpty ? String(localized: "لاعب") : feed.profileName }
    private var position: String {
        let value = summary?.position ?? ""
        return value.isEmpty ? feed.playerPosition : value
    }
    private var overall: Int { summary?.averageOverall ?? LineupStrength.neutral }
    private var scores: PlayerRatingScores { summary?.average ?? .neutral }

    private func title(_ page: Page) -> String {
        switch page {
        case .award: String(localized: "ميزة جديدة، رجل المباراة ✨")
        case .vote: String(localized: "من صنع الفارق؟")
        case .card: String(localized: "والبداية من بطاقتك")
        }
    }

    private func detail(_ page: Page) -> String {
        switch page {
        case .award: String(localized: "بعد كل تمرين يختار الفريق نجمه، وتنقلب بطاقته خضراء.")
        case .vote: String(localized: "المشرف يرشّح ثلاثة والفريق يصوّت. التصويت سرّي ومدته ساعة.")
        case .card:
            hasCard ? String(localized: "بطاقتك جاهزة، وأرقامها من تقييم زملائك.")
                    : String(localized: "صورة منك تصير صورة استوديو، وأرقامك من تقييم زملائك.")
        }
    }

    private var controls: some View {
        VStack(spacing: 16) {
            progress

            // The card page's own button, in its place and at its size: when
            // the cover turns into that page, «سوّ بطاقتك» becomes «اختر
            // صورة» without moving.
            TamrinActionButton(
                title: !isLast ? String(localized: "التالي")
                    : hasCard ? String(localized: "تم") : String(localized: "سوّ بطاقتك"),
                tint: .white,
                labelColor: .black
            ) {
                forward()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background {
            // The art runs behind this, so the controls keep the page under them.
            LinearGradient(colors: [TamrinTheme.page.opacity(0), TamrinTheme.page],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(Page.allCases, id: \.rawValue) { page in
                Capsule()
                    .fill(page.rawValue == step ? .white : .white.opacity(0.18))
                    .frame(width: page.rawValue == step ? 20 : 6, height: 6)
            }
        }
        .animation(.snappy(duration: 0.3), value: step)
        .accessibilityHidden(true)
    }

    private func forward() {
        guard isLast else {
            Haptics.impact(.light)
            withAnimation(.smooth(duration: 0.4)) { step += 1 }
            return
        }
        // Seen either way: he has been told, whether or not he goes on.
        PlayerCardAnnouncement.markSeen()
        if hasCard { onDone() } else { onCreate() }
    }

    private func finish() {
        PlayerCardAnnouncement.markSeen()
        onDone()
    }

    /// `-cardAnnouncementStep 2` opens on a later page. Debug builds only.
    private static var firstStep: Int {
        #if DEBUG
        return min(max(UserDefaults.standard.integer(forKey: "cardAnnouncementStep"), 0), Page.allCases.count - 1)
        #else
        return 0
        #endif
    }
}

// MARK: - The players in the pictures

/// Three made-up teammates, so the announcement shows cards with faces on
/// them to someone whose group has not made any yet.
private struct AnnouncementPlayer {
    let name: String
    let position: String
    let scores: PlayerRatingScores
    let asset: String

    var overall: Int {
        PlayerPosition.exact(from: position).map { scores.overall(for: $0) } ?? LineupStrength.neutral
    }
    var portrait: Image? { UIImage(named: asset).map { Image(uiImage: $0) } }
    /// Where a cutout stands on a card, the same place the walkout gives it.
    static let slot = CGRect(x: 0.1, y: 0.045, width: 0.8, height: 0.875)

    static let winner = AnnouncementPlayer(
        name: "لؤي الزهراني", position: "هجوم",
        scores: PlayerRatingScores(pace: 81, passing: 86, shooting: 91, stamina: 77, defending: 62, awareness: 85),
        asset: "MatchAwardDemoLoai")
    /// In the order they stand, the one voted for in the middle.
    static let nominees = [
        AnnouncementPlayer(
            name: "أحمد رشوان", position: "دفاع",
            scores: PlayerRatingScores(pace: 71, passing: 61, shooting: 63, stamina: 78, defending: 89, awareness: 63),
            asset: "MatchAwardDemoAhmed"),
        winner,
        AnnouncementPlayer(
            name: "مراد الجهني", position: "وسط",
            scores: PlayerRatingScores(pace: 90, passing: 82, shooting: 84, stamina: 81, defending: 71, awareness: 83),
            asset: "MatchAwardDemoMorad")
    ]
}

private func eased(_ t: Double, _ from: Double, _ to: Double) -> Double {
    let x = min(max((t - from) / (to - from), 0), 1)
    return 1 - pow(1 - x, 3)
}

// MARK: - The winner

/// The walkout in one breath: the dark back rises, gathers its light, and
/// turns over into the green card, which then rests the way the landed one
/// does. The back, the glow off its edges and the pose are the walkout's own
/// pieces (`MatchAwardCardStage`), so the two can never look different.
private struct AnnouncementAwardArt: View {
    let height: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    private static let turn = 1.05
    private static let flipDuration = 0.65

    var body: some View {
        let width = height * MatchAwardCardView.aspectRatio
        let corner = width * MatchAwardCardView.cornerRatio
        let player = AnnouncementPlayer.winner
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 60 : timeline.date.timeIntervalSince(start)
            let rise = eased(t, 0, 0.7)
            let charge = eased(t, 0.25, Self.turn)
            let flip = eased(t, Self.turn, Self.turn + Self.flipDuration)
            let angle = flip * 180
            // Seconds since the turn ended. The pose and the glow's breath
            // run on it; before that it is negative and both stay at rest.
            let landed = t - Self.turn - Self.flipDuration
            // The light gathers behind the back and reaches its resting
            // level as the face comes round.
            let glow = 0.5 * charge + 0.5 * flip

            ZStack {
                if angle < 90 {
                    AwardCardBack(charge: charge)
                } else {
                    MatchAwardCardView(name: player.name, position: player.position, overall: player.overall,
                                       scores: player.scores, portrait: player.portrait,
                                       portraitRect: AnnouncementPlayer.slot)
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                }
            }
            .frame(width: width, height: height)
            // Behind the card and inside its turn, as in the walkout.
            .background {
                AwardCardShadow(corner: corner).opacity(rise)
                AwardCardHalation(corner: corner, level: glow,
                                  breathing: reduceMotion ? nil : max(0, landed))
            }
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .modifier(AwardCardDrift(time: landed, isStill: reduceMotion))
            .scaleEffect(0.8 + 0.2 * rise)
            .offset(y: (1 - rise) * 60)
            .opacity(min(1, rise * 2.5))
        }
        // The pose has a side: the screen-left edge falls away in Arabic
        // and in English alike.
        .environment(\.layoutDirection, .leftToRight)
        .task {
            // The one beat worth feeling: the card turning over.
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(Self.turn + 0.3))
            guard !Task.isCancelled else { return }
            Haptics.impact(.medium)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "بطاقة رجل المباراة"))
    }
}

// MARK: - The vote

/// Three cards dealt side by side, then a vote lands on the middle one: it
/// steps forward and the other two step back.
private struct AnnouncementVoteArt: View {
    let band: CGSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dealt = false
    @State private var voted = false

    var body: some View {
        // Sized from the width first: three across is the tight direction.
        let width = min(band.width * 0.47, (band.height - 60) * PlayerCardView.aspectRatio)
        let height = width / PlayerCardView.aspectRatio
        ZStack {
            ForEach(AnnouncementPlayer.nominees.indices, id: \.self) { index in
                let player = AnnouncementPlayer.nominees[index]
                let side = CGFloat(index - 1)
                let chosen = index == 1
                PlayerCardView(name: player.name, position: player.position, overall: player.overall,
                               scores: player.scores, portrait: player.portrait,
                               portraitRect: AnnouncementPlayer.slot)
                    .frame(width: width, height: height)
                    .overlay(alignment: .bottom) {
                        if chosen, voted { mark.offset(y: 15).transition(.scale(scale: 0.4).combined(with: .opacity)) }
                    }
                    .brightness(voted && !chosen ? -0.32 : 0)
                    .scaleEffect(chosen ? (voted ? 1.04 : 0.94) : (voted ? 0.82 : 0.88))
                    .rotationEffect(.degrees(Double(side) * 7))
                    .offset(x: side * width * 0.52, y: abs(side) * 16 + (dealt ? 0 : 70))
                    .opacity(dealt ? 1 : 0)
                    .zIndex(chosen ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.22).delay(Double(index) * 0.11),
                               value: dealt)
            }
        }
        // Cards are artwork with a fixed hand; the row itself should not
        // mirror who stands where.
        .environment(\.layoutDirection, .leftToRight)
        .task {
            dealt = true
            guard !reduceMotion else { voted = true; return }
            try? await Task.sleep(for: .seconds(1.45))
            guard !Task.isCancelled else { return }
            Haptics.selection()
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { voted = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "ثلاث بطاقات لمرشحين، وصوتك على واحدة منها"))
    }

    private var mark: some View {
        Label(String(localized: "صوتك"), systemImage: "checkmark")
            .font(TamrinFont.font(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(TamrinTheme.success, in: .capsule)
            .environment(\.layoutDirection, .tamrin)
    }
}
