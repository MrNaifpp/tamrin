import SwiftUI
import PhotosUI

/// The player card flow. His photo goes to
/// the player-portrait Edge Function, which spends one of his three tries and
/// has OpenAI make a studio portrait. The page follows the job, cuts the player
/// out on the phone, lets him place it, saves it locally and publishes it for
/// teammates. A portrait that finished while the app was closed is picked up
/// the next time the page opens.
///
/// Every portrait made for him is kept (`PlayerCardAlbum`). With one or more
/// of them the page opens on `PlayerCardStudio`, where he picks between them
/// and places them, before the first save and at any time after it.
struct PlayerCardPage: View {
    @Bindable var feed: HomeStore
    /// The sport whose card this is. Nil is the selected group's. The portrait
    /// is the same in all of them; the position and the numbers are not.
    var sport: RatingSport? = nil
    /// Set where the card is one step of a longer flow. The page then does not
    /// stop to share the card, and moves on only once the server has it.
    var step: FlowStep? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.hasVerticalBar) private var hasVerticalBar
    @State private var stage: Stage = Self.initialStage
    /// Set when the generated portrait is in, while the wait resolves into it.
    @State private var revealsPortrait = false
    @State private var cardFinished = false
    @State private var summary: PlayerRatingSummary?
    @State private var photoItem: PhotosPickerItem?
    @State private var album = PlayerCardAlbum()
    /// The card's portrait as saved, placed and at full size.
    @State private var portrait: UIImage?
    @State private var showsPhotoPicker = false
    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var attemptsLeft: Int?
    @State private var isPublishing = false
    @State private var startedAt = Date()
    @State private var share: PlayerCardSharePayload?
    @State private var confirmsExit = false
    /// The portrait being made is the first he has ever had. Settled as the
    /// work starts: it joins the album before the page has moved on to it.
    @State private var isFirstPortrait = true
    /// Something here did not work, so a flow that keeps him in lets him out.
    @State private var hadTrouble = false
    private enum Stage { case photo, processing, result, saved }

    private var name: String { feed.profileName.isEmpty ? String(localized: "لاعب") : feed.profileName }
    private var cardSport: RatingSport { sport ?? feed.currentRatingSport }
    private var position: String {
        let value = summary?.position ?? ""
        return value.isEmpty ? feed.position(in: cardSport) ?? "" : value
    }
    private var service: any PlayerPortraitProviding { PlayerPortraits.service(for: feed.currentUserID) }
    private var overall: Int { summary?.averageOverall ?? LineupStrength.neutral }
    private var scores: PlayerRatingScores { summary?.average ?? .neutral }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 24) {
                Group {
                    switch stage {
                    case .photo: photoSelection
                    case .processing: processing
                    case .result: result
                    case .saved: savedPreview
                    }
                }.id(stage).transition(.opacity.combined(with: .scale(scale: 0.96)))
                if let errorMessage, stage != .result {
                    Text(errorMessage).font(TamrinFont.footnote)
                        .foregroundStyle(.orange).multilineTextAlignment(.center)
                }
            }.padding(.horizontal, 24).padding(.vertical, stage == .result ? 8 : stage == .saved ? 16 : 28).frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top) { topBar }
        // On iPhone Duo's cover screen the top bar's buttons would sit under
        // the camera, so they move here and the system places them in its
        // vertical bar. The title stays in the top bar.
        .toolbar {
            if hasVerticalBar {
                if showsBackButton {
                    ToolbarItem(placement: .navigation) { backButton }
                }
                if let step {
                    if showsWayOut { ToolbarItem(placement: .cancellationAction) { Button("بعدين", action: step.leave) } }
                } else {
                    ToolbarItem(placement: .cancellationAction) { closeButton }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if stage != .processing && !(isOutOfTries && step == nil) {
                VStack(spacing: 8) {
                    bottomAction
                    if stage == .photo, let attemptsLeft, attemptsLeft > 0 {
                        Text(String(localized: "المحاولات المتبقية: \(attemptsLeft.tamrinNumber)"))
                            .font(TamrinFont.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .environment(\.locale, .tamrin)
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(stage == .processing)
        .task { summary = try? await feed.myPlayerRating(in: cardSport) }
        .onAppear {
            openAlbum()
            if step == nil { MatchAwardNominee.shared.cardPageOpened() }
        }
        .onDisappear { if step == nil { MatchAwardNominee.shared.cardPageClosed() } }
        .onChange(of: errorMessage) { _, message in if message != nil { hadTrouble = true } }
        .task { await resumeUnsavedPortrait() }
        .photosPicker(isPresented: $showsPhotoPicker, selection: $photoItem, matching: .images)
        .task(id: photoItem) {
            guard let photoItem else { return }
            isImporting = true
            startedAt = Date()
            move(to: .processing)
            defer { if self.photoItem == photoItem { isImporting = false } }
            let jpeg: Data
            do {
                guard let data = try await photoItem.loadTransferable(type: Data.self),
                      let image = PlayerCardLibrary.decode(data),
                      let encoded = image.jpegData(compressionQuality: 0.85) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                jpeg = encoded
            } catch is CancellationError { return }
            catch {
                moveBack()
                errorMessage = String(localized: "تعذّر فتح الصورة. جرّب صورة أخرى أصغر من 25 ميجابايت.")
                self.photoItem = nil
                return
            }
            do {
                try Task.checkCancellation()
                switch try await service.start(jpeg: jpeg) {
                case .noAttempts:
                    attemptsLeft = 0
                    moveBack()
                    self.photoItem = nil
                case let .started(jobID, left):
                    attemptsLeft = left
                    try await follow(jobID)
                }
            } catch is CancellationError { }
            catch {
                moveBack()
                errorMessage = String(localized: "تعذّر إرسال الصورة. تأكد من الاتصال وحاول مرة ثانية.")
                self.photoItem = nil
            }
        }
        .sheet(item: $share) { PlayerCardShareSheet(payload: $0) }
        .confirmationDialog("إغلاق دون حفظ؟", isPresented: $confirmsExit, titleVisibility: .visible) {
            Button("إغلاق دون حفظ", role: .destructive) { dismiss() }
            Button("متابعة", role: .cancel) { }
        } message: {
            // Closing used to cost him the portrait. It no longer does, and
            // he should know before he saves one only to keep it.
            Text("صورك محفوظة وتلقاها هنا متى ما رجعت. بطاقتك ما تتغير إلا إذا حفظت.")
        }
    }

    private var topBar: some View {
        ZStack {
            VStack(spacing: 7) {
                Text(title)
                    .font(TamrinFont.font(size: 17, weight: .bold))
                if let step { FlowDots(step: step) }
            }
            if !hasVerticalBar {
                HStack {
                    if showsBackButton {
                        backButton
                            .buttonStyle(.glass).buttonBorderShape(.circle)
                    }
                    Spacer()
                    if let step {
                        if showsWayOut { FlowLaterButton(action: step.leave).transition(.opacity) }
                    } else {
                        closeButton
                            .buttonStyle(.glass).buttonBorderShape(.circle)
                    }
                }
            }
        }
        // In a flow the corners are often empty; the bar keeps its height, so
        // no step stands higher than another.
        .frame(minHeight: step == nil ? nil : 44)
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        .animation(.smooth(duration: 0.3), value: showsWayOut)
    }

    /// A flow keeps him until the card is done, unless nobody waits for it any
    /// more or it cannot be done now.
    private var showsWayOut: Bool { step.map { $0.isOptional || hadTrouble || isOutOfTries } ?? true }

    /// Nothing made and nothing left to make one with.
    private var isOutOfTries: Bool { stage == .photo && attemptsLeft == 0 }

    private var title: String {
        switch stage {
        case .photo: album.shots.isEmpty ? String(localized: "أنشئ بطاقتك") : String(localized: "صورة جديدة")
        case .processing: isFirstPortrait ? String(localized: "أنشئ بطاقتك") : String(localized: "صورة جديدة")
        // In a flow it is not saved until the server has it, so a save that
        // did not get through leaves the page saying what it said.
        case .result: album.savedID == nil || step != nil ? String(localized: "بطاقتك جاهزة") : String(localized: "تعديل البطاقة")
        case .saved: String(localized: "معاينة بطاقتك")
        }
    }

    /// Back always means the studio: from the saved card to place it again,
    /// and from the photo step when he has portraits to go back to.
    private var showsBackButton: Bool {
        !album.shots.isEmpty && (stage == .saved || stage == .photo)
    }

    private var backButton: some View {
        Button {
            move(to: .result)
        } label: { Image(systemName: "chevron.backward").frame(width: 28, height: 28) }
        .accessibilityLabel(String(localized: "العودة لتعديل البطاقة"))
        .accessibilityIdentifier("player-card-back")
    }

    private var closeButton: some View {
        Button {
            if stage == .result && album.hasChanges { confirmsExit = true } else { dismiss() }
        } label: { Image(systemName: "xmark").frame(width: 28, height: 28) }
        .accessibilityLabel("إغلاق")
    }

    private var photoSelection: some View {
        VStack(spacing: 24) {
            // Attempts left sit under the button; only the dead end, where
            // the button is gone, keeps a banner here.
            if attemptsLeft == 0 {
                Text(String(localized: "استخدمت كل محاولاتك."))
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.06), in: .capsule)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("تعليمات الصورة")
                    .font(TamrinFont.font(size: 16, weight: .bold))
                VStack(alignment: .leading, spacing: 2) {
                    photoInstruction(String(localized: "اختر صورة ملامح وجهك باينه فيها."))
                    photoInstruction(String(localized: "عادي صورة وأنت بثوب، أهم شيء تكون فيها ادرم/احسر/مفرع (منت لابس شماغ)."))
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 24))

            VStack(spacing: 12) {
                Text("مثال للصورة المناسبة")
                    .font(TamrinFont.font(size: 18, weight: .medium))
                // A fixed bundled example, never the user's selected portrait.
                if let example = UIImage(named: "PlayerPhotoExample") {
                    Image(uiImage: example)
                        .resizable().scaledToFit()
                        .frame(maxWidth: 260, maxHeight: 340)
                        .clipShape(.rect(cornerRadius: 24))
                } else {
                    RoundedRectangle(cornerRadius: 24)
                        .fill(.white.opacity(0.04))
                        .frame(width: 240, height: 300)
                        .overlay {
                            Text("ستُضاف الصورة التوضيحية هنا")
                                .font(TamrinFont.footnote).foregroundStyle(.secondary)
                        }
                }
            }
        }
    }

    private var processing: some View {
        VStack(spacing: 24) {
            PlayerCardAssembly(size: CGSize(width: 220, height: 220 / PlayerCardView.aspectRatio),
                               name: name, position: position, overall: overall, scores: scores,
                               change: summary?.change, sportHint: cardSport,
                               portrait: revealsPortrait ? portrait.map { Image(uiImage: $0) } : nil,
                               onFinished: { cardFinished = true })
            #if DEBUG
                .task { await debugReveal() }
            #endif
            Text("نجهّز بطاقتك").font(TamrinFont.font(size: 26, weight: .bold))
            TimelineView(.periodic(from: startedAt, by: 1)) { context in
                let elapsed = context.date.timeIntervalSince(startedAt)
                VStack(spacing: 12) {
                    Text(elapsed < 45 ? String(localized: "نصمّم صورتك بإضاءة الاستوديو…") : String(localized: "اللمسات الأخيرة…"))
                    Text("\(max(0, Int(elapsed))) ثانية · عادةً أقل من 10 ثواني")
                        .monospacedDigit().font(TamrinFont.footnote)
                    Text(step == nil ? String(localized: "تقدر تقفل الصفحة، وبتلقى صورتك هنا لما تفتحها.")
                         : String(localized: "تقدر تطلع من التطبيق، وبتلقى صورتك هنا لما ترجع."))
                        .font(TamrinFont.footnote)
                }.foregroundStyle(.secondary)
            }
        }.padding(.top, 35)
    }

    private var savedPreview: some View {
        VStack(spacing: 16) {
            // As large as the screen allows with the share row still in view.
            card.containerRelativeFrame(.vertical) { height, _ in
                min(320 / PlayerCardView.aspectRatio, max(300, height - 213))
            }
            if summary?.averageOverall == nil {
                Text("الأرقام مبدئية إلى أن يتوفر تقييم زملائك.")
                    .font(TamrinFont.footnote).foregroundStyle(.secondary)
            }
            Text("شاركها، وخلّ أصحابك يشوفونها.").font(TamrinFont.body).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(PlayerCardShareDestination.allCases) { destination in
                    Button { export(destination) } label: { PlayerCardShareTile(destination: destination) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(destination.title)
                }
            }
        }.multilineTextAlignment(.center)
    }

    private var result: some View {
        PlayerCardStudio(album: album, attemptsLeft: attemptsLeft ?? 0,
                         message: errorMessage,
                         makeAnother: { move(to: .photo) }) {
            studioCard
        }
        // The page's own padding is 8 above and below.
        .containerRelativeFrame(.vertical) { height, _ in max(height - 16, 430) }
    }

    /// The card with the portrait still free on it: moved by its frame and
    /// not drawn again for every click, so it glides from one to the next.
    private var studioCard: some View {
        PlayerCardView(name: name, position: position, overall: overall, scores: scores,
                       portrait: album.image.map { Image(uiImage: $0) }, change: summary?.change,
                       portraitRect: album.selected?.placement.adjustedRect, sportHint: cardSport,
                       portraitLayer: { [id = album.selectedID] in AnyView($0.id(id).transition(.opacity)) })
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: album.framing)
            // Its blurred layers reach past the card and would cover the field.
            .contentShape(.accessibility, .rect(cornerRadius: PlayerCardView.cornerRadius))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "بطاقتك"))
    }

    private var bottomAction: some View {
        TamrinActionButton(
            title: isOutOfTries ? String(localized: "متابعة") : stage == .photo ? String(localized: "اختر صورة") : stage == .result ? (isPublishing ? String(localized: "نحفظ…") : String(localized: "حفظ")) : String(localized: "تم"),
            isLoading: isPublishing,
            tint: .white,
            labelColor: .black
        ) {
            switch stage {
            case .photo:
                // Only a flow shows the button here with no tries left.
                if isOutOfTries, let step { Task { await step.finished() } } else { requestPhoto() }
            case .result: finish()
            case .saved: dismiss()
            case .processing: break
            }
        }
    }

    private func requestPhoto() {
        showsPhotoPicker = true
    }

    /// The portraits on this phone, read before the page is first seen, so a
    /// saved card opens on itself and not on the photo tips.
    private func openAlbum() {
        guard let id = feed.currentUserID, album.shots.isEmpty, stage == .photo else { return }
        _ = service // The demo server clears its portraits as it starts.
        album.open(for: id)
        if !album.shots.isEmpty { stage = .result }
    }

    /// Picks up a card job that is still running, or finished but never seen,
    /// so a closed app or a dropped connection never wastes a try. Then brings
    /// in whatever else he has that this phone does not.
    private func resumeUnsavedPortrait() async {
        guard let id = feed.currentUserID else { return }
        await adoptSavedCard(id)
        await service.expireStaleJobs()
        attemptsLeft = try? await service.attemptsLeft()
        if let pending = try? await service.latestUnsavedJob(userId: id), !album.contains(pending.id) {
            await pickUp(pending)
        }
        await restorePortraits(id)
    }

    /// A card saved before the portraits were kept: the finished card is all
    /// that is left of it, and it can still be moved.
    private func adoptSavedCard(_ id: UUID) async {
        guard album.shots.isEmpty, let card = PlayerCardLibrary.shared.portrait(for: id),
              let draft = await PlayerCardShotDraft.canvas(card), stage == .photo else { return }
        try? album.add(draft, id: UUID(), madeAt: .distantPast, select: true, wearing: true)
        if !album.shots.isEmpty, !showsPhotoPicker { move(to: .result) }
    }

    /// The portraits the server still holds and this phone never had: made on
    /// another phone, or before the app was reinstalled.
    private func restorePortraits(_ id: UUID) async {
        let hadNone = album.shots.isEmpty
        for job in (try? await service.keptResults(userId: id)) ?? [] where !album.contains(job.id) {
            guard let data = try? await service.result(job),
                  let draft = await PlayerCardShotDraft.generated(data), !Task.isCancelled else { continue }
            try? album.add(draft, id: job.id, madeAt: job.finishedAt ?? .now, select: hadNone)
        }
        if album.shots.isEmpty, let data = try? await service.publishedCard(userId: id),
           let card = UIImage(data: data), let draft = await PlayerCardShotDraft.canvas(card) {
            try? album.add(draft, id: UUID(), madeAt: .distantPast, select: true, wearing: true)
        }
        // Not if he has already gone on to choose a photo.
        if hadNone, !album.shots.isEmpty, stage == .photo, !showsPhotoPicker { move(to: .result) }
    }

    private func pickUp(_ pending: PlayerPortraitJob) async {
        do {
            switch pending.status {
            case .running:
                startedAt = Date()
                move(to: .processing)
                try await follow(pending.id)
            case .done:
                try await show(pending)
            case .failed:
                break
            }
        } catch is CancellationError { }
        catch {
            moveBack()
            errorMessage = String(localized: "تعذّر تحميل صورتك. تأكد من الاتصال وحاول مرة ثانية.")
        }
    }

    /// Polls the job every few seconds until OpenAI is done or gave up. A
    /// failed poll (no signal, app in the background) just waits and asks
    /// again; after five minutes the server treats the job as lost and gives
    /// the try back, and so does the page.
    private func follow(_ jobID: UUID) async throws {
        let deadline = Date.now.addingTimeInterval(5 * 60 + 10)
        while true {
            if Date.now > deadline {
                await service.expireStaleJobs()
                attemptsLeft = try? await service.attemptsLeft()
                moveBack()
                errorMessage = String(localized: "ما قدرنا نجهّز صورتك، والمحاولة ما انحسبت. جرّب مرة ثانية.")
                photoItem = nil
                return
            }
            let current: PlayerPortraitJob
            do {
                current = try await service.job(jobID)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try await Task.sleep(for: .seconds(4))
                continue
            }
            switch current.status {
            case .running:
                try await Task.sleep(for: .seconds(4))
            case .done:
                try await show(current)
                return
            case .failed:
                attemptsLeft = try? await service.attemptsLeft()
                moveBack()
                errorMessage = String(localized: "ما قدرنا نجهّز صورتك، والمحاولة ما انحسبت. جرّب مرة ثانية.")
                photoItem = nil
                return
            }
        }
    }

    /// Downloads the generated portrait, lifts the player off its studio
    /// background, and opens the studio on it.
    private func show(_ finished: PlayerPortraitJob) async throws {
        let data = try await service.result(finished)
        guard let draft = await PlayerCardShotDraft.generated(data) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        try album.add(draft, id: finished.id, madeAt: finished.finishedAt ?? .now, select: true)
        try await present()
    }

    /// Moves on to the portrait that just joined the album. The card first
    /// finishes writing itself and its points close into the new portrait; a
    /// portrait picked up as the page opens has no card on screen to wait for.
    private func present() async throws {
        portrait = album.render(width: 480)
        if !reduceMotion, stage == .processing {
            cardFinished = false
            revealsPortrait = true
            while !cardFinished { try await Task.sleep(for: .milliseconds(100)) }
        }
        revealsPortrait = false
        photoItem = nil // The same photo can be picked again for another try.
        move(to: .result)
        Haptics.success()
    }

    private var card: some View {
        PlayerCardView(name: name, position: position, overall: overall, scores: scores,
                       portrait: portrait.map { Image(uiImage: $0) }, change: summary?.change,
                       sportHint: cardSport)
    }
    private func photoInstruction(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("•")
                .font(TamrinFont.font(size: 18, weight: .medium))
            Text(text).multilineTextAlignment(.leading)
        }
        .font(TamrinFont.font(size: 14, weight: .medium, brandAlternates: false))
    }

    private func move(to value: Stage) {
        errorMessage = nil
        if value == .processing { isFirstPortrait = album.shots.isEmpty }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { stage = value }
    }
    /// Where a try that came to nothing leaves him: with the portraits he has,
    /// or at the first step if he has none.
    private func moveBack() { move(to: album.shots.isEmpty ? .photo : .result) }

    private func finish() {
        guard let id = feed.currentUserID, let finalPortrait = album.render() else {
            errorMessage = String(localized: "تعذّر تحديد الحساب لحفظ البطاقة. حاول مرة أخرى."); return
        }
        do {
            try PlayerCardLibrary.shared.save(finalPortrait, for: id)
            try album.commit()
            portrait = finalPortrait
            feed.cardWasSaved()
            if let step { handOver(to: step, userId: id); return }
            Haptics.success()
            move(to: .saved)
            publish(userId: id)
        } catch { errorMessage = String(localized: "تعذّر حفظ البطاقة على الجهاز. حاول مرة ثانية.") }
    }

    /// In a flow somebody is waiting for this card, so the next step waits
    /// until the server has it. The saved card is safe on the phone meanwhile,
    /// and pressing save again sends it again.
    private func handOver(to step: FlowStep, userId: UUID) {
        guard let png = album.render(width: 800)?.pngData() else { return }
        isPublishing = true
        errorMessage = nil
        let service = service
        Task {
            defer { isPublishing = false }
            do {
                _ = try await within(seconds: 40) { try await service.publishCard(png: png, userId: userId) }
                Haptics.success()
                await step.finished()
            } catch {
                Haptics.error()
                errorMessage = String(localized: "تعذّر حفظ بطاقتك. تأكد من الاتصال وحاول مرة ثانية.")
            }
        }
    }

    /// Shares the saved card with teammates. 800 pt wide is sharp on any card
    /// they see and a fraction of the full canvas's download.
    private func publish(userId: UUID) {
        guard let png = album.render(width: 800)?.pngData() else { return }
        isPublishing = true
        Task {
            defer { isPublishing = false }
            do {
                try await service.publishCard(png: png, userId: userId)
            } catch {
                errorMessage = String(localized: "حُفظت البطاقة على جهازك، وبنشاركها مع فريقك لما تحفظها مرة ثانية والاتصال متوفر.")
            }
        }
    }
    private func export(_ destination: PlayerCardShareDestination) {
        guard let portrait else { return }
        let view = PlayerCardExportView(name: name, position: position, overall: overall, scores: scores,
                                        portrait: portrait, destination: destination, change: summary?.change,
                                        sportHint: cardSport)
        if let image = view.image() { share = PlayerCardSharePayload(image: image) }
        else { errorMessage = String(localized: "تعذّر تجهيز المشاركة. حاول مرة أخرى.") }
    }

    /// `-playerCardStage processing` opens the page on the wait, to see the
    /// assembly without generating anything. Debug builds only.
    private static var initialStage: Stage {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "playerCardStage") == "processing" { return .processing }
        #endif
        return .photo
    }

    #if DEBUG
    /// `-playerCardRevealAfter 40` with `-playerCardStage processing`: a demo
    /// cutout "arrives" after that many seconds, to watch the portrait come
    /// in and the page move on, the way a generated one does.
    private func debugReveal() async {
        let delay = UserDefaults.standard.double(forKey: "playerCardRevealAfter")
        guard delay > 0, let data = UIImage(named: "MatchAwardDemoAhmed")?.pngData() else { return }
        try? await Task.sleep(for: .seconds(delay))
        guard let draft = await PlayerCardShotDraft.generated(data) else { return }
        let demo = UUID(uuidString: "DE300000-0000-4000-8000-000000000099")!
        PlayerCardAlbum.erase(for: demo)
        album.open(for: demo)
        try? album.add(draft, id: demo, madeAt: .now, select: true)
        try? await present()
    }

    /// Deterministic Canvas states; these do not contact Supabase or a generation service.
    static func preview(_ screen: String, portrait: UIImage? = nil) -> PlayerCardPage {
        var page = PlayerCardPage(feed: .preview)
        page._stage = State(initialValue: screen == "saved" ? .saved : screen == "result" ? .result : screen == "processing" ? .processing : .photo)
        page._portrait = State(initialValue: portrait)
        return page
    }
    #endif
}

#if DEBUG
#Preview("البطاقة · اختيار الصورة") {
    PlayerCardPage.preview("photo").background(Color.black.opacity(0.85))
}

#Preview("البطاقة · الانتظار") {
    PlayerCardPage.preview("processing").background(Color.black.opacity(0.85))
}

#Preview("البطاقة · النتيجة") {
    PlayerCardPage.preview("result").background(Color.black.opacity(0.85))
}
#endif
