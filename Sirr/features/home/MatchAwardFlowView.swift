import SwiftUI
import Combine

struct MatchAwardFlowView: View {
    @State private var model: MatchAwardModel
    @State private var nominated: [UUID] = []
    @State private var winnerCard: WinnerCard?
    @State private var walkout = WalkoutMoment.playing
    /// Held here, by the page, and not by the row that opens it: the row
    /// comes and goes with the reveal, and the award itself is replaced each
    /// time a cheer arrives. A sheet that lost the view it was opened from
    /// stayed on screen and answered nothing.
    @State private var cheerSheet: MatchAwardCheerSheet?
    /// He is writing to the winner, or choosing him a ready emoji. Either way
    /// the page steps back for it, and a tap on the page ends it.
    @State private var isWriting = false
    @State private var isPicking = false
    @State private var focusedID: UUID?
    @State private var isChangingVote = false
    @Namespace private var cardTransition
    @State private var confirmsNomination = false
    @State private var workspaceID: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    private let accent = Color.white
    private let artName: String

    init(eventID: UUID, model: MatchAwardModel? = nil, artName: String = "ExerciseArt1") {
        self.artName = artName
        #if DEBUG
        _model = State(initialValue: model ?? (eventID == HomeDebugMemberFixture.matchAwardEventID
            ? MatchAwardModel.scenarioModel : MatchAwardModel(eventID: eventID)))
        #else
        _model = State(initialValue: model ?? MatchAwardModel(eventID: eventID))
        #endif
    }

    var body: some View {
        NavigationStack {
            ZStack {
                backdrop
                if let award = model.award {
                    content(award)
                        // Only the list of players runs under the button. On
                        // the other pages the bar's edge would be a line
                        // across a picture.
                        .scrollEdgeEffectHidden(!isNaming(award), for: .bottom)
                        .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.85), value: chosenPlayer(award)?.id)
                } else if model.isLoading {
                    ProgressView().tint(accent)
                } else {
                    ContentUnavailableView {
                        Label("رجل المباراة", systemImage: "trophy")
                    } description: {
                        Text(model.error ?? String(localized: "تعذّر تحميل التصويت"))
                    } actions: {
                        Button("إعادة المحاولة") { Task { await model.load() } }
                    }
                }
                if isWriting || isPicking { veil }
            }
            // The page stands where it is while he writes, and only the field
            // comes up with the keyboard: the bar below is outside this.
            .ignoresSafeArea(.keyboard)
            .animation(.smooth(duration: 0.25), value: isWriting || isPicking)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق", systemImage: "xmark") { dismiss() }.tint(.white)
                }
                ToolbarItem(placement: .principal) {
                    Text(model.award?.title ?? String(localized: "رجل المباراة"))
                        .font(TamrinFont.font(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                        // It stands where the winner's light comes down.
                        .opacity(model.award?.winner != nil && walkout != .playing ? 0 : 1)
                }
                #if DEBUG
                if model.eventID == HomeDebugMemberFixture.matchAwardEventID {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if model.award?.status == .open {
                                Button("إنهاء التصويت التجريبي") { model.finishDemo() }
                            }
                            if model.demoIsWaiting {
                                Button("المرشحون كمّلوا بياناتهم") { withAnimation { model.demoOthersFinish() } }
                                Button("مرّت 15 دقيقة، ووصلني التنبيه") { withAnimation { model.demoQuarterPasses() } }
                                Button("مرّت 20 دقيقة، وينزل التصويت") { withAnimation { model.demoLastCallPasses() } }
                            }
                            Button("إعادة التجربة من البداية") {
                                nominated = []
                                isChangingVote = false
                                // The next result is a new reveal: it must
                                // not open with the last winner's rating or
                                // with the cheers already up.
                                walkout = .playing
                                winnerCard = nil
                                model.resetScenario()
                            }
                            Button("امسح بطاقتي ومنطقتي") {
                                HomeDebugMemberFixture.eraseMyCard()
                                MatchAwardNominee.shared.demoForgetMyPlace()
                                model.resetScenario()
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }.accessibilityLabel("خيارات التجربة")
                    }
                }
                #endif
                // The walkout carries its own replay; a second circular arrow there reads as the same button.
                if model.award?.winner == nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("تحديث", systemImage: "arrow.clockwise") { Task { await model.load() } }
                            .tint(accent).disabled(model.isLoading || model.isSaving)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .containerBackground(.clear, for: .navigation)
            // This bar is always shown, so only the flag is needed: the
            // walkout hands its floating control to it on iPhone Duo.
            .modifier(PublishesVerticalBar())
            // A bar, not an inset: the list of players then fades out under
            // it, where their names used to run through its small print.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if let award = model.award { bottomAction(award) }
            }
        }
        .sheet(item: $cheerSheet) { sheet in
            switch sheet {
            case .all: MatchAwardCheersList(model: model)
            case .emoji:
                EmojiPickerSheet(title: String(localized: "اختر تفاعلك"), offered: MatchAwardCheer.offered,
                                 selected: model.award?.myCheer?.emoji) { emoji in
                    Task { await model.cheer(emoji: emoji, note: model.award?.myCheer?.note) }
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, .tamrin)
        .task { await model.load() }
        .onAppear { MatchAwardNominee.shared.awardOnScreen = model.eventID }
        .onDisappear { MatchAwardNominee.shared.awardOnScreen = nil }
        .task(id: model.eventID) {
            guard !model.isDemo else { return }
            if let event = try? await EventService.shared.getEventById(model.eventID) {
                workspaceID = event.workspaceId
            }
        }
        .task(id: model.award?.closesAt) {
            guard !model.isDemo, let close = model.award?.closesAt, close > .now else { return }
            do { try await Task.sleep(for: .seconds(close.timeIntervalSinceNow + 0.2)) }
            catch { return }
            await model.load()
        }
        // The vote is over and the server is about to announce it; check
        // again every ten seconds until it's out.
        // Likewise while it waits for a nominee: whoever finishes last lets
        // the vote out, and nothing tells an organizer who did not play.
        .task(id: awaitsServer) {
            guard awaitsServer else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                await model.load()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .eventPushReceived)) { _ in
            Task { await model.load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .matchAwardNomineeFinished)) { _ in
            Task { await model.load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.load() } }
        }
        .onChange(of: model.award?.status) { _, _ in
            focusedID = model.award.flatMap { initialCardID($0) }
        }
        .confirmationDialog("نشر المرشحين الثلاثة؟", isPresented: $confirmsNomination, titleVisibility: .visible) {
            Button(missingDetails == nil ? String(localized: "نشر وفتح التصويت") : String(localized: "نشر الترشيح")) {
                Task {
                    await model.nominate(nominated)
                    // He named himself and has something to finish.
                    if model.award?.todo != nil { await MatchAwardNominee.shared.look(invited: true) }
                }
            }
        } message: {
            // Before he commits to them, not after: he may rather name someone
            // who is ready.
            if let missingDetails {
                Text("باقي \(missingDetails). نطلبها الآن، وينزل التصويت أول ما تكتمل أو بعد 20 دقيقة بالكثير. لا يمكن تغيير المرشحين بعد النشر.")
            } else {
                Text("سيصل تنبيه للاعبين المسجلين. يستمر التصويت ساعة، وينتهي قبلها إذا صوّت الجميع. لا يمكن تغيير المرشحين بعد النشر.")
            }
        }
        .task(id: "\(model.award?.winner?.id.uuidString ?? "")\(workspaceID?.uuidString ?? "")") {
            // The rating needs the workspace; wait for it so the walkout counts to the real number.
            guard let award = model.award, let winner = award.winner,
                  model.isDemo || workspaceID != nil else { return }
            // His numbers and his picture both, before the walkout starts: it
            // is drawn from them once, and a card can't change halfway down.
            async let stats = MatchAwardPlayerStats.load(for: winner, workspaceID: workspaceID, isDemo: model.isDemo)
            async let portrait = MatchAwardPortrait.image(for: winner, isDemo: model.isDemo)
            winnerCard = await WinnerCard(stats: stats, portrait: portrait)
        }
    }

    /// The list of players is up, and runs under the button at the bottom.
    private func isNaming(_ award: MatchAward) -> Bool { award.status == .nomination && award.canNominate }

    /// The next change is the server's to make, and it may not say so.
    private var awaitsServer: Bool {
        guard let award = model.award else { return false }
        return award.status == .announcing || award.waiting != nil || award.isNominated == true
    }

    /// Of the ones he has chosen, those the vote would wait for.
    private var missingDetails: String? {
        model.award?.players.filter { nominated.contains($0.id) }.missingDetails
    }

    @ViewBuilder
    private var backdrop: some View {
        if model.award?.status == .nomination {
            GeometryReader { proxy in
                ZStack {
                    Image(exerciseArt: artName)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .blur(radius: 26, opaque: true)
                    Color.black.opacity(0.46)
                }
            }
            .ignoresSafeArea()
            .accessibilityHidden(true)
        } else if model.award?.winner != nil {
            // The walkout plays over the page it was opened from, through
            // the cover's frosted ground (`overPageGround`), the way the
            // onboarding and the declined list do. Nothing is painted here, so
            // the winner's blurred card is not shown ahead of it either.
            Color.clear
                .ignoresSafeArea()
                .accessibilityHidden(true)
        } else {
            playerBackdrop
        }
    }

    /// Between the page and what he is doing over it.
    private var veil: some View {
        Color.black.opacity(isWriting ? 0.5 : 0.3)
            .ignoresSafeArea()
            .contentShape(.rect)
            .onTapGesture {
                isWriting = false
                isPicking = false
            }
            .transition(.opacity)
            .accessibilityLabel("إغلاق")
            .accessibilityAddTraits(.isButton)
    }

    private var playerBackdrop: some View {
        GeometryReader { proxy in
            ZStack {
                Color(white: 0.12)
                if let award = model.award,
                   let player = award.players.first(where: { $0.id == (chosenPlayer(award)?.id ?? frontCardID(award)) }) {
                    MatchAwardPlayerCard(player: player, isDemo: model.isDemo, backgroundOnly: true)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .blur(radius: 38)
                        .scaleEffect(1.15)
                        .id(player.id)
                        .transition(.opacity)
                }
                Color.black.opacity(0.56)
                LinearGradient(colors: [.black.opacity(0.12), .clear, .black.opacity(0.3)],
                               startPoint: .top, endPoint: .bottom)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: focusedID)
        }.ignoresSafeArea().accessibilityHidden(true)
    }

    @ViewBuilder
    private func content(_ award: MatchAward) -> some View {
        if let waiting = award.waiting {
            waitingRoom(award, waiting)
        } else if award.status == .nomination {
            nomination(award)
        } else if award.status == .announcing {
            // Never the walkout here: it plays once per phone, and there is no
            // winner to show yet.
            VStack(spacing: 24) {
                heading(String(localized: "نعلن رجل المباراة…"),
                        subtitle: String(localized: "انتهى التصويت، وتظهر النتيجة خلال لحظات."))
                ProgressView().tint(accent).controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let player = chosenPlayer(award) {
            chosenCard(player)
        } else if let winner = award.winner {
            if let winnerCard {
                MatchAwardWalkoutView(
                    player: winner, stats: winnerCard.stats, portrait: winnerCard.portrait,
                    isDemo: model.isDemo, startsRevealed: hasSeenWalkout(award),
                    // Nor under the keyboard: a scene drawn thirty times a
                    // second is what used to hold up his typing.
                    isCovered: cheerSheet != nil || isWriting,
                    onMoment: { moment in
                        // The cheers arrive with the landed card, so they
                        // leave while it plays again: the place's name is
                        // set where they sit.
                        withAnimation(.smooth(duration: 0.5)) { walkout = moment }
                        if moment == .revealed { markWalkoutSeen(award) }
                    })
                .id(winner.id)
            } else {
                ProgressView().tint(accent)
            }
        } else if award.status == .open || award.status == .closed {
            ballot(award)
        } else {
            ContentUnavailableView("التصويت غير متاح", systemImage: "trophy",
                description: Text("يبدأ الترشيح بعد نهاية التمرين."))
        }
    }

    private func heading(_ title: String, subtitle: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "trophy.fill").font(.system(size: 28)).foregroundStyle(accent)
            Text(title).font(TamrinFont.font(size: 32, weight: .bold))
                .foregroundStyle(.white).multilineTextAlignment(.center)
            Text(subtitle).font(TamrinFont.font(size: 14, weight: .regular))
                .foregroundStyle(.white.opacity(0.58)).multilineTextAlignment(.center)
        }.padding(.horizontal, 24).padding(.top, 12)
    }

    private func waitingRoom(_ award: MatchAward, _ waiting: MatchAward.Waiting) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    heading(String(localized: "ننتظر المرشحين"),
                            subtitle: String(localized: "ينزل التصويت للفريق أول ما تكتمل بياناتهم."))
                    Spacer(minLength: 36)
                    MatchAwardWaitingView(players: award.players, waiting: waiting)
                    Spacer(minLength: 36)
                }
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func nomination(_ award: MatchAward) -> some View {
        ScrollView {
            VStack(spacing: 26) {
                if award.isNominated == true {
                    heading(String(localized: "أنت مرشّح لرجل المباراة"), subtitle: award.todo == nil
                        ? String(localized: "ينزل التصويت أول ما يكمّل بقية المرشحين.")
                        : String(localized: "كمّل بياناتك عشان ينزل التصويت."))
                } else {
                    heading(String(localized: "من صنع الفارق؟"), subtitle: award.canNominate
                        ? String(localized: "رشّح ثلاثة لاعبين، وخلّ الاختيار للفريق.")
                        : String(localized: "بانتظار ترشيحات المشرف. يلزم وجود ثلاثة لاعبين مسجلين على الأقل."))
                }
                if award.canNominate {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(0..<3) { index in
                            let player = nominated.indices.contains(index)
                                ? award.players.first { $0.id == nominated[index] } : nil
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle().strokeBorder(accent.opacity(0.18), lineWidth: 3)
                                    if let player {
                                        MemberAvatar(name: player.name, size: 56, imageUrl: player.avatarURL)
                                    } else {
                                        Text("\(index + 1)").font(TamrinFont.font(size: 22, weight: .medium)).foregroundStyle(accent)
                                    }
                                }.frame(width: 64, height: 64)
                                Text(player?.name.components(separatedBy: " ").first ?? String(localized: "مرشّح"))
                                    .font(TamrinFont.font(size: 12, weight: .medium)).lineLimit(1)
                                // Its line is kept while it is empty, so the
                                // list below stays under his finger.
                                Label(player?.placeLabel ?? " ", systemImage: "mappin")
                                    .labelStyle(.titleAndIcon)
                                    .font(TamrinFont.font(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .lineLimit(1).minimumScaleFactor(0.7)
                                    .opacity(player?.placeLabel == nil ? 0 : 1)
                                    .accessibilityHidden(player?.placeLabel == nil)
                            }.frame(maxWidth: .infinity, alignment: .top)
                        }
                    }.padding(.horizontal, 24)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(award.players) { player in nominationTile(player) }
                    }.padding(.horizontal, 20)
                }
            }.padding(.bottom, 20)
        }
    }

    private func hasSeenWalkout(_ award: MatchAward) -> Bool {
        UserDefaults.standard.bool(forKey: "matchAward.walkoutSeen.\(award.eventId)")
    }

    private func markWalkoutSeen(_ award: MatchAward) {
        #if DEBUG
        guard !model.isDemo else { return }
        #endif
        UserDefaults.standard.set(true, forKey: "matchAward.walkoutSeen.\(award.eventId)")
    }

    private func nominationTile(_ player: MatchAwardPlayer) -> some View {
        let selected = nominated.contains(player.id)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                if selected { nominated.removeAll { $0 == player.id } }
                else if nominated.count < 3 { nominated.append(player.id) }
            }
            Haptics.selection()
        } label: {
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? accent : .white.opacity(0.25))
                    Spacer()
                    Text(PlayerCardView.positionTitle(player.position)).font(TamrinFont.font(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
                MemberAvatar(name: player.name, size: 70, imageUrl: player.avatarURL)
                Text(player.name).font(TamrinFont.font(size: 15, weight: .bold))
                    .foregroundStyle(.white).lineLimit(2).frame(height: 42)
            }
            .padding(14).frame(maxWidth: .infinity)
            .background(selected ? accent.opacity(0.12) : .white.opacity(0.04), in: .rect(cornerRadius: 24))
            .scaleEffect(selected && !reduceMotion ? 0.97 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!selected && nominated.count == 3)
        .accessibilityLabel(player.name)
        .accessibilityValue(selected ? String(localized: "مرشّح") : String(localized: "غير محدد"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func chosenPlayer(_ award: MatchAward) -> MatchAwardPlayer? {
        guard award.status == .open, !isChangingVote, let votedID = award.myVoteId else { return nil }
        return award.players.first { $0.id == votedID }
    }

    // Figma 624:23186: two centered lines, 28 bold / 20 medium, 8pt gap.
    private func votingHeading(_ title: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(TamrinFont.font(size: 28, weight: .bold))
                .foregroundStyle(.white)
            Text("لرجل المباراة")
                .font(TamrinFont.font(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private func chosenCard(_ player: MatchAwardPlayer) -> some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 18) {
                    votingHeading(String(localized: "تصويتك")).padding(.top, 20)
                    Spacer(minLength: 12)
                    let width = min(280, proxy.size.width * 0.72, max(180, (proxy.size.height - 245) * PlayerCardView.aspectRatio))
                    MatchAwardPlayerCard(player: player, workspaceID: workspaceID, isDemo: model.isDemo)
                        .frame(width: width, height: width / PlayerCardView.aspectRatio)
                        .matchedGeometryEffect(id: player.id, in: cardTransition)
                        .shadow(color: .white.opacity(0.12), radius: 32)
                    VStack(spacing: 10) {
                        Text(player.name)
                            .font(TamrinFont.font(size: 24, weight: .bold))
                        Label("تصويتك · بانتظار النتائج", systemImage: "checkmark.circle")
                            .font(TamrinFont.font(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(.top, 8)
                    Spacer(minLength: 16)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .padding(.bottom, 12)
            }.scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
    }

    private func ballot(_ award: MatchAward) -> some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 18) {
                    Group {
                        if award.status == .closed {
                            Text(resultTitle(award))
                                .font(TamrinFont.font(size: 26, weight: .bold)).foregroundStyle(.white)
                        } else {
                            votingHeading(String(localized: "صوت"))
                        }
                    }.padding(.top, 16)
                    Spacer(minLength: 20)
                    let cardWidth = min(240, proxy.size.width * 0.60)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 16) {
                            ForEach(award.players) { player in
                                VStack(spacing: 12) {
                                    MatchAwardPlayerCard(player: player, workspaceID: workspaceID, isDemo: model.isDemo)
                                        .frame(width: cardWidth, height: cardWidth / PlayerCardView.aspectRatio)
                                        .matchedGeometryEffect(id: player.id, in: cardTransition)
                                    if let votes = player.votes, award.status == .closed {
                                        Text("\(votes) أصوات").font(TamrinFont.font(size: 15, weight: .bold)).foregroundStyle(accent)
                                    }
                                }
                                .frame(width: cardWidth)
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(reduceMotion ? 1 : (phase.isIdentity ? 1 : 0.833))
                                        .opacity(phase.isIdentity ? 1 : 0.4)
                                        .rotation3DEffect(.degrees(reduceMotion ? 0 : phase.value * -9), axis: (x: 0, y: 1, z: 0))
                                }
                                .id(player.id)
                            }
                        }.scrollTargetLayout().padding(.vertical, 14)
                    }
                    .contentMargins(.horizontal, (proxy.size.width - cardWidth) / 2, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $focusedID, anchor: .center)
                    // Physical swipe geometry is LTR; each card keeps its own Arabic typography.
                    .environment(\.layoutDirection, .leftToRight)
                    .onAppear { if focusedID == nil { focusedID = initialCardID(award) } }
                    // A tick for each card he swipes to, not for the one it opens on.
                    .onChange(of: focusedID) { old, _ in if old != nil { Haptics.selection() } }
                    HStack(spacing: 7) {
                        ForEach(award.players) { player in
                            let isFront = player.id == frontCardID(award)
                            Capsule().fill(isFront ? accent : .white.opacity(0.2))
                                .frame(width: isFront ? 22 : 6, height: 6)
                        }
                    }.environment(\.layoutDirection, .leftToRight).accessibilityHidden(true)
                    if award.status == .open, let closes = award.closesAt {
                        votingProgress(award, closes: closes)
                    }
                    Spacer(minLength: 24)
                }.frame(minHeight: proxy.size.height).padding(.bottom, 16)
            }.scrollIndicators(.hidden)
        }
    }

    /// Who has voted so far, never for whom. The poll ends at the hour or at the last ballot.
    private func votingProgress(_ award: MatchAward, closes: Date) -> some View {
        VStack(spacing: 8) {
            if let voted = award.votedCount, let voters = award.voterCount, voters > 0 {
                ProgressView(value: Double(voted), total: Double(voters))
                    .tint(accent)
                    .frame(width: 160)
                Text("صوّت \(voted.tamrinNumber) من \(voters.tamrinNumber)")
                    .font(TamrinFont.font(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 5) {
                Text("ينتهي")
                Text(closes, style: .relative)
            }.font(TamrinFont.font(size: 12, weight: .regular)).foregroundStyle(.white.opacity(0.45))
        }
    }

    /// The card in front: the one his vote goes to.
    private func frontCardID(_ award: MatchAward) -> UUID? { focusedID ?? initialCardID(award) }

    /// The card the carousel opens on. `focusedID` has to be nil until the
    /// carousel is up: one set earlier is not scrolled to, and the first card
    /// stood there with the button naming another player.
    private func initialCardID(_ award: MatchAward) -> UUID? {
        if award.status == .nomination { return nil }
        if let voted = award.myVoteId { return voted }
        if let winner = award.winner { return winner.id }
        return award.players.count > 1 ? award.players[1].id : award.players.first?.id
    }

    private func resultTitle(_ award: MatchAward) -> String {
        award.winner == nil ? String(localized: "انتهى التصويت") : String(localized: "نجمها باختياركم")
    }

    private func bottomAction(_ award: MatchAward) -> some View {
        VStack(spacing: 10) {
            // Under the winner's card the cheers say it, in a row of their own.
            if let error = model.error, award.winner == nil {
                Text(error).font(TamrinFont.font(size: 12, weight: .medium)).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            if let message = model.confirmation, award.status == .nomination {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(TamrinFont.font(size: 12, weight: .medium)).foregroundStyle(accent)
            }
            if award.todo != nil {
                // The vote waits for him, organizer or not: his own part comes first.
                actionButton(String(localized: "كمّل بياناتك")) {
                    Task { await MatchAwardNominee.shared.look(invited: true) }
                }
            } else if award.waiting != nil {
                actionButton(String(localized: "تم")) { dismiss() }
            } else if award.canNominate {
                actionButton(String(localized: "نشر المرشحين · \("\(nominated.count.tamrinNumber)/3")"),
                             disabled: nominated.count != 3) { confirmsNomination = true }
                Text(String(localized: "التصويت سرّي ومدته ساعة، وينتهي قبلها إذا صوّت الجميع.")).font(TamrinFont.font(size: 12, weight: .regular)).foregroundStyle(.white.opacity(0.5))
            } else if chosenPlayer(award) != nil {
                actionButton(String(localized: "تم")) { dismiss() }
                if award.canVote {
                    Button("تغيير اختياري") {
                        // The carousel opens on his vote once it is up.
                        focusedID = nil
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
                            isChangingVote = true
                        }
                    }
                    .font(TamrinFont.font(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.vertical, 6)
                }
            } else if award.status == .open {
                let player = award.players.first { $0.id == frontCardID(award) } ?? award.players.first
                let alreadySelected = award.myVoteId == player?.id
                let playerName = player?.name ?? String(localized: "اللاعب")
                actionButton(
                    alreadySelected ? String(localized: "تصويتك ✓") : String(localized: "صوّت لـ \(playerName)"),
                    disabled: !award.canVote || alreadySelected || player == nil
                ) {
                    if let player {
                        Task {
                            if await model.vote(player.id) {
                                focusedID = player.id
                                withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.85)) {
                                    isChangingVote = false
                                }
                            }
                        }
                    }
                }
                .id(player?.id)
                if isChangingVote {
                    Button("الاحتفاظ باختياري السابق") {
                        focusedID = award.myVoteId
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { isChangingVote = false }
                    }
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .disabled(model.isSaving)
                }
                if !award.canVote {
                    Text("التصويت للمسجلين في الموعد فقط")
                        .font(TamrinFont.font(size: 12, weight: .regular)).foregroundStyle(.secondary)
                }
            } else if award.winner != nil {
                if walkout == .revealed {
                    MatchAwardCheersView(award: award, model: model, isWriting: $isWriting,
                                         isPicking: $isPicking) { cheerSheet = $0 }
                        .padding(.horizontal, -4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            } else if award.status == .closed {
                Text(award.totalVotes == 0 ? String(localized: "لم تُسجّل أصوات هذه المرة.") : String(localized: "\(award.totalVotes ?? 0) أصوات · شكرًا لكل من شارك"))
                    .font(TamrinFont.font(size: 14, weight: .medium)).foregroundStyle(accent)
                actionButton(String(localized: "تم")) { dismiss() }
            }
            #if DEBUG
            if model.isDemo, award.status == .open, chosenPlayer(award) == nil {
                Button("تجربة: إنهاء التصويت وعرض النتيجة") { withAnimation { model.finishDemo() } }
                    .font(TamrinFont.font(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            }
            #endif
        }.multilineTextAlignment(.center)
            .padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 12)
            .frame(maxWidth: .infinity)
    }

    private func actionButton(_ title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        TamrinActionButton(title: title, isLoading: model.isSaving,
                           prominent: false, action: action)
            .disabled(disabled || model.isSaving)
    }
}

/// What the winner's card is drawn from.
private struct WinnerCard {
    let stats: MatchAwardPlayerStats
    let portrait: UIImage?
}

/// Publishes `hasVerticalBar` inside a navigation stack whose bar is already
/// visible, without touching that bar the way `verticalBarAware()` does.
private struct PublishesVerticalBar: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.modifier(SystemEdge())
        } else {
            content
        }
    }

    @available(iOS 27.1, *)
    private struct SystemEdge: ViewModifier {
        /// Nil wherever the system never uses a vertical bar.
        @Environment(\.toolbarVerticalEdge) private var edge

        func body(content: Content) -> some View {
            content.environment(\.hasVerticalBar, edge != nil)
        }
    }
}
