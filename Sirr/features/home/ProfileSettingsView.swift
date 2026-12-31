import SwiftUI
import PhotosUI

/// Account sheet. Deliberately narrow in scope — a photo, a name and a pitch
/// position — so it fits on screen in one piece instead of the old
/// overview-then-editor pair that needed two detents and a mode switch.
///
/// Signing out lives in `AppSettingsView` next to account deletion, so the two
/// session-ending actions sit together instead of one hiding behind an editor —
/// and that screen is pushed from here, since the profile photo is now the one
/// way into everything about you and your copy of the app.
struct ProfileSettingsView: View {
    @Bindable var feed: HomeStore
    /// True when pushed onto the settings sheet's navigation stack rather than
    /// presented as its own sheet. A pushed copy must not build a second
    /// NavigationStack or apply its own detent, and it drops إلغاء because the
    /// system back button is already the way out.
    var isPushed: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name = ""
    @State private var hometown: Hometown?
    @State private var showsHometownPicker = false
    @State private var position = ""
    /// The sport whose card and positions are showing. Football's choice is
    /// `position`; the others are drafts saved with the rest of the profile.
    @State private var sport: RatingSport = .football
    @State private var sportPositions: [RatingSport: String] = [:]
    @State private var photoItem: PhotosPickerItem?
    /// What this visit did to the picture. Shown at once, saved with the rest.
    @State private var photoEdit = HomeStore.AvatarEdit.unchanged
    @State private var showPhotoPicker = false
    @State private var showsCardCreation = false
    /// My rating in each sport on the profile, for the card of the one showing.
    @State private var cardSummaries: [RatingSport: PlayerRatingSummary] = [:]
    @FocusState private var nameFocused: Bool
    /// The window the sheet is shown in: its width decides how many position
    /// tags fit on a row, and its height caps the sheet.
    @State private var hostWindow: HostWindowMetrics?

    /// Stored values, sent to the server as-is. Shown through `positionLabel`.
    private let positions = PlayerPosition.football.map(\.rawValue)

    private func positionLabel(_ value: String) -> String {
        PlayerPosition(rawValue: value)?.title ?? value
    }

    /// The selected sport's choice, wherever it is kept.
    private var selectedPosition: Binding<String> {
        Binding(
            get: { sport == .football ? position : (sportPositions[sport] ?? "") },
            set: { if sport == .football { position = $0 } else { sportPositions[sport] = $0 } }
        )
    }

    /// The position on the card: the one picked here, saved or not. A position
    /// typed by hand long ago is not among the choices, so it comes from the
    /// profile until one of them replaces it.
    private var cardPosition: String {
        let picked = selectedPosition.wrappedValue
        return picked.isEmpty ? feed.position(in: sport) ?? "" : picked
    }

    /// The server weighs the Overall for the saved position. While another is
    /// being tried, the same six numbers are weighed for that one here.
    private var cardOverall: Int {
        guard let summary = cardSummaries[sport] else { return LineupStrength.neutral }
        if cardPosition != summary.position, let average = summary.average,
           let tried = PlayerPosition.exact(from: cardPosition) {
            return average.overall(for: tried)
        }
        return summary.averageOverall ?? LineupStrength.neutral
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if isPushed {
                form
            } else {
                NavigationStack {
                    ScrollView { form }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .presentationDetents([.height(initialSheetHeight)])
                .onHostWindowChange { hostWindow = $0 }
                .presentationBackground(TamrinTheme.sheet)
                .presentationDragIndicator(.visible)
                .sheetPresentationHaptic()
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .fullScreenCover(isPresented: $showsCardCreation) {
            PlayerCardPage(feed: feed, sport: sport)
                .verticalBarHost()
                .presentationBackground {
                    ZStack {
                        Rectangle().fill(.ultraThinMaterial)
                        Color.black.opacity(0.3)
                    }.environment(\.colorScheme, .dark)
                }
        }
        .task(id: feed.profileSports) {
            // All of them up front, so moving between sports never waits. The
            // one the sheet opens on comes first.
            let first = feed.currentRatingSport
            for item in [first] + feed.profileSports.filter({ $0 != first }) where cardSummaries[item] == nil {
                cardSummaries[item] = try? await feed.myPlayerRating(in: item)
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .task(id: photoItem) {
            guard let photoItem, let data = await photoItem.loadAvatarData() else { return }
            photoEdit = .replaced(data)
        }
        .task { await feed.loadCardPhoto() }
        .onAppear {
            sport = feed.currentRatingSport
            name = feed.profileName
            hometown = feed.hometown
            // Dismissing without saving abandons the edit. This view is also
            // pushed inside the settings stack, where its state outlives a pop,
            // so a stale one would delete the photo on an unrelated later save.
            photoEdit = .unchanged
            // A position stored before the four became the only choices —
            // anything typed by hand — is simply not preselected, so saving
            // replaces it with one of the four.
            let saved = feed.playerPosition
            if positions.contains(saved) { position = saved }
            for other in RatingSport.allCases where other != .football {
                if let saved = feed.position(in: other) { sportPositions[other] = saved }
            }
        }
    }

    // Resolve the initial detent before presentation. Measuring the expanding
    // NavigationStack after it appears made the sheet open tall, then shrink.
    private var initialSheetHeight: CGFloat {
        let width = hostWindow?.size.width ?? 402
        let columns = max(1, Int((width - 44 + 8) / (88 + 8)))
        let rows = CGFloat((positions.count + columns - 1) / columns)
        let labelHeight = TamrinFont.uiFont(size: 13, weight: .medium).lineHeight
        let nameHeight = labelHeight + 8 + 56
        let hometownHeight = labelHeight + 8 + 56 + 20
        // The sport tags, then the selected sport's positions. Volleyball's six
        // fill the same two rows as football's four.
        let positionHeight = 36 + 14 + labelHeight + 10 + rows * 44 + (rows - 1) * 8
        let settingsHeight = max(28, TamrinFont.uiFont(size: 17, weight: .medium).lineHeight) + 30
        let createHeight: CGFloat = PlayerCardLibrary.shared.portrait(for: feed.currentUserID) == nil
            ? TamrinFont.uiFont(size: 14, weight: .medium).lineHeight + 10 : 0
        let contentHeight = 150 / PlayerCardView.aspectRatio + createHeight
            + nameHeight + hometownHeight + positionHeight + settingsHeight + 60 + 30
        let navigationHeight = UINavigationBar().sizeThatFits(CGSize(width: width, height: 100)).height
        return min(contentHeight + navigationHeight, (hostWindow?.size.height ?? 874) * 0.92)
    }

    private var form: some View {
        VStack(spacing: 20) {
            PlayerCardThumbnail(
                name: feed.profileName.isEmpty ? String(localized: "لاعب") : feed.profileName,
                // Each sport has a card of its own, on the one portrait.
                position: cardPosition,
                overall: cardOverall,
                scores: cardSummaries[sport]?.average ?? .neutral,
                portrait: PlayerCardLibrary.shared.portrait(for: feed.currentUserID),
                sportHint: sport,
                create: { showsCardCreation = true }
            )
            .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: sport)
            nameField
            hometownField
            positionPicker
            // Settings live behind the profile photo, one level in: how the app
            // behaves is a rarer errand than fixing your own name, and it has
            // no other door now that the group drawer is gone.
            if !isPushed { settingsLink }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 18)
        // Measured before the expanding frame below, so the sheet's detent
        // follows the content rather than the NavigationStack. Still wanted when
        // pushed: the settings sheet reduces these heights with max() and allows
        // expansion, so it grows to fit this form and shrinks back on pop.
        .sheetContentHeight()
        .frame(maxWidth: .infinity, alignment: .top)
        .navigationTitle("حسابي")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Pushed, the system back button already returns to الإعدادات, and a
            // second affordance beside it would read as cancelling the whole
            // sheet rather than going back one level.
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء", role: .cancel) { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("حفظ") { save() }
                    .disabled(trimmedName.isEmpty)
                    .fontWeight(.semibold)
            }
        }
    }

    private var settingsLink: some View {
        NavigationLink {
            AppSettingsView(feed: feed, isPushed: true)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "gearshape")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28)

                Text("الإعدادات")
                    .font(TamrinFont.font(size: 17, weight: .medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Image(systemName: "chevron.forward")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity)
            .background(TamrinTheme.card, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityHint("التنبيهات والهابتك وتسجيل الخروج")
    }

    /// The picture as it will be once saved: held in memory, or at its address.
    private var photo: (data: Data?, url: String?) {
        switch photoEdit {
        case .unchanged: (feed.avatarData, feed.avatarUrl)
        case .replaced(let data), .card(let data): (data, nil)
        case .removed: (nil, nil)
        }
    }

    private var hasPhoto: Bool { photo.data != nil || photo.url != nil }

    private var showsCardPhoto: Bool {
        switch photoEdit {
        case .unchanged: feed.wearsCardPhoto
        case .card: true
        case .replaced, .removed: false
        }
    }

    /// What removing the picture on screen leaves. Behind one of his own is
    /// the card's, unless he has turned that down; behind the card's, nothing.
    private var photoRemoval: HomeStore.AvatarEdit {
        if !showsCardPhoto, !feed.turnedDownCardPhoto, let cardPhoto = feed.cardPhoto { return .card(cardPhoto) }
        return .removed(cardToo: showsCardPhoto || feed.cardPhoto != nil)
    }

    private func editPhoto(_ edit: HomeStore.AvatarEdit) {
        withAnimation(.snappy(duration: 0.2)) {
            photoItem = nil
            photoEdit = edit
        }
    }

    /// With a photo on screen, or one his card offers, there is more than one
    /// thing to do, so the tap opens a menu. With neither there is only one, and
    /// a dropdown of a single item is a worse way to say "pick a photo" than the
    /// picker itself.
    @ViewBuilder
    private var avatarPicker: some View {
        if hasPhoto || feed.cardPhoto != nil {
            Menu {
                Button("اختر صورة", systemImage: "photo") { showPhotoPicker = true }
                if let cardPhoto = feed.cardPhoto, !showsCardPhoto {
                    Button("استخدم صورة البطاقة", systemImage: "person.crop.rectangle") { editPhoto(.card(cardPhoto)) }
                }
                if hasPhoto {
                    Button("حذف الصورة", systemImage: "trash", role: .destructive) { editPhoto(photoRemoval) }
                }
            } label: {
                avatarLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasPhoto ? "صورة الحساب" : "إضافة صورة الحساب")
            .accessibilityHint(hasPhoto ? "يفتح خيارات تغيير الصورة أو حذفها" : "")
        } else {
            Button {
                showPhotoPicker = true
            } label: {
                avatarLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إضافة صورة الحساب")
        }
    }

    private var avatarLabel: some View {
        ZStack(alignment: .bottomTrailing) {
                Group {
                    if let image = photo.data.flatMap(UIImage.init(data:)) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else if let url = photo.url.flatMap(URL.init(string:)) {
                        // Nothing picked this session, but a photo is already on
                        // the profile — show it rather than falling back to the
                        // initial the user thought they had replaced.
                        AsyncImage(url: url) { phase in
                            if case .success(let image) = phase {
                                image.resizable().scaledToFill()
                            } else {
                                Circle().fill(TamrinTheme.secondary)
                            }
                        }
                    } else {
                        Circle()
                            .fill(TamrinTheme.secondary)
                            .overlay {
                                Text(trimmedName.isEmpty ? "" : String(trimmedName.prefix(1)))
                                    .font(TamrinFont.font(size: 22, weight: .bold))
                                    .foregroundStyle(.primary)
                            }
                            .overlay {
                                if trimmedName.isEmpty {
                                    Image(systemName: "person.fill")
                                        .font(.system(size: 21, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                    }
                }
                // The name field's own height, so the two stand as one row.
                .frame(width: 56, height: 56)
                .clipShape(.circle)

                Image(systemName: "camera.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(TamrinTheme.ink, in: .circle)
                    .padding(2)
                    .background(TamrinTheme.sheet, in: .circle)
                    .offset(x: 4, y: 4)
        }
        .contentShape(.circle)
    }

    /// The profile photo and the name together: what teammates see of him in
    /// every list. The card above is a different picture, with its own editor.
    private var nameField: some View {
        HStack(spacing: 12) {
            avatarPicker

            // Untitled: a name beside a face says what it is, and an empty
            // field says it in its placeholder.
            TextField("الاسم", text: $name)
                .font(TamrinFont.font(size: 18, weight: .bold))
                .focused($nameFocused)
                .submitLabel(.done)
                .padding(.horizontal, 20)
                .frame(height: 56)
                .background(TamrinTheme.secondary, in: .capsule)
                .accessibilityLabel("الاسم")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The smallest place he is from. The man-of-the-match walkout flies in
    /// on it, so it is his to say, not the organizer's.
    private var hometownField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("من وين طال عمرك؟")
                .font(TamrinFont.font(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            Button { showsHometownPicker = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: hometown == nil ? "mappin.and.ellipse" : "mappin")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(hometown?.name ?? String(localized: "القرية أو المحافظة أو المدينة"))
                        .font(TamrinFont.font(size: 18, weight: hometown == nil ? .medium : .bold))
                        .foregroundStyle(hometown == nil ? .secondary : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let region = SaudiRegionMap.label(for: hometown?.regionId) {
                        Text(region)
                            .font(TamrinFont.font(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 20)
                .frame(height: 56)
                .background(TamrinTheme.secondary, in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .contextMenu {
                if hometown != nil {
                    Button("إزالة", systemImage: "xmark", role: .destructive) { hometown = nil }
                }
            }
            .accessibilityLabel("من وين طال عمرك؟")
            .accessibilityValue(hometown?.name ?? String(localized: "غير محدد"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $showsHometownPicker) {
            HometownPicker { hometown = $0 }
        }
    }

    private var positionPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            sportTags
                .padding(.bottom, 4)

            Text(sport.positionPrompt)
                .font(TamrinFont.font(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], spacing: 8) {
                ForEach(sport.positions.map(\.rawValue), id: \.self) { value in
                    let position = selectedPosition.wrappedValue
                    Button {
                        selectedPosition.wrappedValue = value
                        Haptics.selection()
                    } label: {
                        Text(positionLabel(value))
                            .font(TamrinFont.font(size: 14, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(position == value ? .white : .primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            // Accent, not `ink`: an ink chip is darker than the
                            // sheet in dark mode and reads as recessed.
                            .background(
                                position == value ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(TamrinTheme.secondary),
                                in: .capsule
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(position == value ? .isSelected : [])
                }
            }

        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy(duration: 0.22), value: selectedPosition.wrappedValue)
        .animation(.snappy(duration: 0.22), value: sport)
    }

    /// One tag per sport I play, then «إضافة رياضة» for the ones I don't yet.
    private var sportTags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(feed.profileSports) { item in
                    sportTag(item)
                }
                if !feed.addableSports.isEmpty {
                    Menu {
                        ForEach(feed.addableSports) { item in
                            Button(item.title, systemImage: item.symbol) {
                                feed.addSport(item)
                                sport = item
                                Haptics.selection()
                            }
                        }
                    } label: {
                        Label("إضافة رياضة", systemImage: "plus")
                            .font(TamrinFont.font(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .frame(height: 36)
                            .overlay(Capsule().strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func sportTag(_ item: RatingSport) -> some View {
        let selected = sport == item
        return Button {
            sport = item
            Haptics.selection()
        } label: {
            Label(item.title, systemImage: item.symbol)
                .font(TamrinFont.font(size: 14, weight: .bold))
                .foregroundStyle(selected ? .white : .primary)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(selected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(TamrinTheme.secondary),
                            in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            // A sport I play through a group stays while I am in it.
            if !feed.playsThroughGroup(item) {
                Button("إزالة الرياضة", systemImage: "minus.circle", role: .destructive) {
                    feed.removeSport(item)
                    sportPositions[item] = nil
                    if sport == item { sport = .football }
                }
            }
        }
    }

    private func save() {
        feed.saveProfile(
            name: trimmedName,
            avatar: photoEdit,
            playerPosition: position
        )
        feed.saveHometown(hometown)
        for (other, value) in sportPositions where feed.profileSports.contains(other) && !value.isEmpty {
            if value != feed.position(in: other) { feed.saveSportPosition(other, position: value) }
        }
        Haptics.success()
        dismiss()
    }
}
