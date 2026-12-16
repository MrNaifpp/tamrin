import SwiftUI

/// New-user / empty-state screens — the designer's WelcomeView + JoinTeamView
/// bound to HomeStore. Shown by DesignerHomeView when `feed.teams.isEmpty`
/// (fresh signup, or after deleting your last group): pick "create a group" or
/// "join by invite code". ProfileSetupView and ContactPicker from the designer's
/// OnboardingViews.swift are intentionally not ported here (the create-group
/// wizard invites by shareable link, not from contacts; profile setup isn't part
/// of this increment).
struct WelcomeView: View {
    @Bindable var feed: HomeStore
    @State private var showCreate: Bool
    @State private var showJoin = false
    @State private var showLogoutConfirm = false

    init(feed: HomeStore, startInCreateFlow: Bool = false) {
        self.feed = feed
        _showCreate = State(initialValue: startInCreateFlow)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackdrop()
                VStack(alignment: .leading, spacing: 0) {
                    HStack { BrandMark(size: 56); Spacer(); Text("تمرين").font(TamrinFont.headline) }.padding(.top, 12)
                    Spacer()
                    Text("حيّاك \(feed.profileName)")
                        .font(TamrinFont.display).tracking(-1)
                    Text("اختر كيف تبدأ، والباقي علينا.").font(TamrinFont.title3).foregroundStyle(.secondary).padding(.top, 8)
                    Spacer().frame(height: 34)
                    Button { showCreate = true } label: {
                        WelcomeChoiceCard(title: "أنشئ تمرينك", subtitle: "رتّب روتين اللعب وادعُ الربع", symbol: "sparkles", accent: TamrinTheme.success)
                    }.buttonStyle(SpringCardPressStyle())
                    Button { showJoin = true } label: {
                        WelcomeChoiceCard(title: "انضم لتمرين", subtitle: "ادخل برمز الدعوة ووفر مكانك", symbol: "link", accent: TamrinTheme.secondary)
                    }.buttonStyle(SpringCardPressStyle()).padding(.top, 12)
                    Spacer()
                    Text("تمارينك خاصة، ما يدخلها إلا بدعوة").font(TamrinFont.footnote).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity)
                    // A new account has no group yet, so Settings is out of
                    // reach; this is the only way back to the sign-in screen.
                    Button("تسجيل الخروج", role: .destructive) { showLogoutConfirm = true }
                        .font(TamrinFont.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }
                .padding(.horizontal, 22)
            }
            .fullScreenCover(isPresented: $showCreate) { CreateTeamFlow(feed: feed, isPresented: $showCreate) }
            .sheet(isPresented: $showJoin) { JoinTeamView(feed: feed, isPresented: $showJoin) }
            // Same centred confirmation as Settings.
            .alert("تسجيل الخروج؟", isPresented: $showLogoutConfirm) {
                Button("تسجيل الخروج", role: .destructive) { feed.onLogout?() }
                Button("تراجع", role: .cancel) {}
            }
        }
    }
}

/// Both choices sit on the same surface — the ranking between them is carried
/// by the accent behind the glyph, not by one card being a black slab. Two
/// competing surfaces read as two unrelated controls.
private struct WelcomeChoiceCard: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let symbol: String
    let accent: Color
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .bold))
                .frame(width: 50, height: 50)
                .background(accent, in: .circle)
                .foregroundStyle(accent == TamrinTheme.success ? Color.white : TamrinTheme.ink)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(TamrinFont.title3)
                Text(subtitle).font(TamrinFont.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.forward").font(.caption.bold()).opacity(0.55)
        }
        .foregroundStyle(.primary)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(TamrinTheme.glass, in: .rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.04), radius: 22, y: 10)
    }
}

struct JoinTeamView: View {
    @Bindable var feed: HomeStore
    @Binding var isPresented: Bool
    @State private var code = ""
    @State private var invalid = false
    @State private var joining = false
    @State private var preview: WorkspaceInvitePreview?
    /// My request on a group that asks for approval: with the admin, or
    /// answered with a no. Nil while the code can still simply be used.
    @State private var request: MyJoinRequestStatus?
    @State private var withdrawing = false
    @State private var withdrawError: String?

    /// Case kept as pasted: invite codes mix upper and lower case
    /// (new_invite_code), and the server matches them exactly.
    private var normalized: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var actionTitle: String {
        if preview?.isMember == true { return String(localized: "أنت عضو بالفعل") }
        if request != nil { return String(localized: "إغلاق") }
        return preview?.needsApproval == true
            ? String(localized: "اطلب الانضمام")
            : String(localized: "الانضمام للتمرين")
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("ألصق رمز الدعوة الذي وصلك من مشرف التمرين.")
                    .font(TamrinFont.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("رمز الانضمام", text: $code)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(TamrinFont.font(size: 22, weight: .bold))
                .multilineTextAlignment(.center)
                .kerning(3)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(TamrinTheme.secondary, in: .rect(cornerRadius: 20, style: .continuous))
                .onChange(of: code) { _, _ in
                    invalid = false
                    withdrawError = nil
                }

            if let preview {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 15, style: .continuous).fill(TamrinTheme.ink)
                        Image(systemName: "figure.soccer").foregroundStyle(.white)
                    }
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(preview.name).font(TamrinFont.font(size: 16, weight: .bold))
                        Text(preview.memberCount.counted(.member) + (preview.ownerName.map { " · \($0)" } ?? ""))
                            .font(TamrinFont.font(size: 12, weight: .regular))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(TamrinTheme.card, in: .rect(cornerRadius: 22, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))

            }

            // Outside the preview on purpose: once a request is sent, where it
            // stands is said even if the group's card never loaded, or the
            // sheet would be left with a bare «إغلاق».
            if preview != nil || request != nil {
                JoinRequestNote(
                    needsApproval: preview?.needsApproval ?? true,
                    request: request,
                    isWithdrawing: withdrawing,
                    onWithdraw: preview == nil ? nil : { withdraw() }
                )
            }

            if let withdrawError {
                Label(withdrawError, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.blurReplace)
            }

            if invalid {
                Label("الرمز غير صحيح. تأكد منه وحاول مرة ثانية.", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }

            TamrinActionButton(title: actionTitle, isLoading: joining) {
                submit()
            }
            .disabled(normalized.isEmpty || joining)
            .padding(.top, 2)
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 18)
            // Measured before the expanding frame below, so the sheet's
            // detent follows the content rather than the NavigationStack.
            .sheetContentHeight()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .navigationTitle("انضم إلى تمرين")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إلغاء", role: .cancel) { isPresented = false }
                }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .animation(.smooth(duration: 0.3), value: preview != nil)
        .animation(.smooth(duration: 0.3), value: invalid)
        .animation(.smooth(duration: 0.3), value: request)
        .animation(.smooth(duration: 0.3), value: withdrawError)
        .task(id: normalized) {
            let loaded = await feed.invitePreview(code: normalized)
            preview = loaded
            request = loaded?.myRequest
        }
        .fittedSheet(includesNavigationBar: true)
    }

    private func submit() {
        // Asked already, or declined: the button is only the way out.
        guard request == nil || preview?.isMember == true else {
            isPresented = false
            return
        }
        joining = true
        withdrawError = nil
        Task {
            let outcome = await feed.join(code: normalized)
            joining = false
            switch outcome {
            case .some(.joined):
                isPresented = false
            case .some(.requested):
                // Nothing was joined. The sheet stays to say where it stands.
                Haptics.success()
                request = .pending
            case .some(.declined):
                Haptics.error()
                request = .declined
            case .none:
                invalid = true
            }
        }
    }

    private func withdraw() {
        guard !withdrawing, let preview else { return }
        withdrawing = true
        withdrawError = nil
        Task {
            let message = await feed.withdrawJoinRequest(workspaceID: preview.id)
            withdrawing = false
            if let message {
                Haptics.error()
                withdrawError = message
            } else {
                Haptics.impact(.light)
                request = nil
            }
        }
    }
}

/// Under the group's card in the pasted-code sheet: what using this code
/// leads to when the group asks for approval, and where my request stands
/// once it has been sent. Draws nothing for an open group.
private struct JoinRequestNote: View {
    let needsApproval: Bool
    let request: MyJoinRequestStatus?
    let isWithdrawing: Bool
    /// Nil when the group never loaded: there is no id to withdraw from.
    let onWithdraw: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch request {
        case .some(.pending):
            pendingCard
                // A scale of 1 is no scale: Reduce Motion gets the fade alone.
                .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
        case .some(.declined):
            line("المشرف ما قبل طلبك.", systemImage: "xmark.circle.fill")
        case .none:
            if needsApproval {
                line("الانضمام لهذه المجموعة بموافقة المشرف", systemImage: "person.badge.clock")
            }
        }
    }

    private var pendingCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "hourglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("طلبك عند المشرف")
                    .font(TamrinFont.font(size: 16, weight: .bold))
                Text("يوصلك تنبيه أول ما يرد عليك المشرف.")
                    .font(TamrinFont.font(size: 12, weight: .regular))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if isWithdrawing {
                ProgressView()
            } else if let onWithdraw {
                Button("اسحب الطلب", action: onWithdraw)
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .foregroundStyle(.red)
                    .buttonStyle(.plain)
                    .frame(minHeight: TamrinControlMetrics.touchTarget)
            }
        }
        .padding(14)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 22, style: .continuous))
    }

    private func line(_ text: LocalizedStringKey, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(TamrinFont.font(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 6)
    }
}
