//
//  JoinWorkspaceView.swift
//  Sirr
//
//  Invite-link join screen (sirr://join/{code} or https://<domain>/join/{code}).
//  Shows a preview (name, owner, member count) and one big join button.
//  Logged-out users get a login CTA; ContentView resumes the code post-login.
//
//  A group that asks for approval gets the same screen with a different end:
//  the button sends a request, and the screen stays to say it is with the
//  admin. Nothing was joined, so `onJoined` is not called and Home is left
//  where it is.
//

import SwiftUI

struct JoinWorkspaceView: View {
    let code: String
    var isLoggedIn: Bool
    var onDismiss: () -> Void
    var onRequestLogin: () -> Void
    /// Called with the workspace id after a successful join.
    var onJoined: (UUID) -> Void

    @State private var preview: WorkspaceInvitePreview?
    @State private var loadError: String?
    @State private var isJoining = false
    @State private var joinError: String?
    /// My request on a group that asks for approval. Read from the preview
    /// too, so opening the link again shows where the request stands.
    @State private var request: MyJoinRequestStatus?
    @State private var isWithdrawing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            LinearGradient(
                gradient: Gradient(colors: [
                    Color(red: 0.55, green: 0.23, blue: 0.36),
                    Color(red: 0.10, green: 0.30, blue: 0.23)
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            if let preview {
                VStack(spacing: 14) {
                    Spacer()
                    WorkspaceAvatar(name: preview.name, id: preview.id, size: 64)
                    Text(preview.name)
                        .font(.appTitle)
                        .foregroundStyle(.white)
                    Text(previewSubtitle(preview))
                        .font(.appBody)
                        .foregroundStyle(.white.opacity(0.9))
                    if preview.memberCount > 0 {
                        Text(preview.memberCount.counted(.member))
                            .font(.appCaption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    if let request {
                        requestStatus(request)
                            .padding(.top, 10)
                            .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
                    } else if preview.needsApproval {
                        approvalNotice
                    }
                    Spacer()
                    if request == nil {
                        joinButton(preview)
                    } else {
                        primaryButton(String(localized: "إغلاق"), isBusy: false) { onDismiss() }
                    }
                    if let joinError {
                        Text(joinError)
                            .font(.appCaption)
                            .foregroundStyle(.red)
                    }
                    secondaryAction
                        .font(.appBody)
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(minHeight: 24)
                        .padding(.bottom, 24)
                }
                .padding(.horizontal, 32)
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: request)
            } else if let loadError {
                VStack(spacing: 16) {
                    Text("🔗").font(.system(size: 48))
                    Text(loadError)
                        .font(.appBody)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Button("إغلاق") { onDismiss() }
                        .font(.appBody)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.horizontal, 32)
            } else {
                ProgressView().tint(.white)
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .task { await loadPreview() }
    }

    private func previewSubtitle(_ p: WorkspaceInvitePreview) -> String {
        if p.isMember { return String(localized: "أنت عضو في هذا التمرين") }
        if let owner = p.ownerName, !owner.isEmpty { return String(localized: "دعاك \(owner) للانضمام") }
        return String(localized: "دُعيت للانضمام")
    }

    /// Said before the button, so «اطلب الانضمام» is not a surprise.
    private var approvalNotice: some View {
        Label("الانضمام لهذه المجموعة بموافقة المشرف", systemImage: "person.badge.clock")
            .font(TamrinFont.font(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .padding(.top, 6)
    }

    /// Where my request stands: with the admin, or answered with a no. A
    /// declined request cannot be sent again, so that state offers nothing
    /// but a way out.
    private func requestStatus(_ status: MyJoinRequestStatus) -> some View {
        VStack(spacing: 6) {
            switch status {
            case .pending:
                HStack(spacing: 8) {
                    Image(systemName: "hourglass")
                        .foregroundStyle(.orange)
                    Text("طلبك عند المشرف")
                        .foregroundStyle(.white)
                }
                .font(TamrinFont.font(size: 17, weight: .bold))
                Text("يوصلك تنبيه أول ما يرد عليك المشرف.")
                    .font(TamrinFont.font(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.8))
            case .declined:
                Text("المشرف ما قبل طلبك.")
                    .font(TamrinFont.font(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.12), in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func joinTitle(_ p: WorkspaceInvitePreview) -> String {
        if p.isMember { return String(localized: "فتح التمرين") }
        guard isLoggedIn else { return String(localized: "سجّل الدخول للانضمام") }
        return p.needsApproval ? String(localized: "اطلب الانضمام") : String(localized: "انضمام")
    }

    private func joinButton(_ p: WorkspaceInvitePreview) -> some View {
        primaryButton(joinTitle(p), isBusy: isJoining) {
            if isLoggedIn { handleJoin() } else { onRequestLogin() }
        }
    }

    private func primaryButton(_ title: String, isBusy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().tint(.black)
                } else {
                    Text(title)
                        .font(TamrinFont.font(size: 17, weight: .bold))
                        .foregroundStyle(.black)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: TamrinControlMetrics.actionHeight)
            .background(RoundedRectangle(cornerRadius: 25, style: .continuous).fill(Color.white))
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    /// The quiet line under the button: a way out before asking, a way to
    /// take the request back while it waits.
    @ViewBuilder
    private var secondaryAction: some View {
        switch request {
        case .none:
            Button("ليس الآن") { onDismiss() }
        case .some(.pending):
            if isWithdrawing {
                ProgressView().tint(.white)
            } else {
                Button("اسحب الطلب") { withdraw() }
            }
        case .some(.declined):
            Color.clear.frame(height: 1)
        }
    }

    private func loadPreview() async {
        guard isLoggedIn else {
            // get_workspace_by_invite requires an authenticated session; show a
            // generic invite card prompting login instead of failing.
            loadError = nil
            // Minimal logged-out experience: straight to the login CTA.
            preview = WorkspaceInvitePreview(id: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!, name: String(localized: "دعوة إلى تمرين"), ownerName: nil, memberCount: 0, isMember: false)
            return
        }
        do {
            let loaded = try await WorkspaceService.shared.getInvitePreview(code: code)
            preview = loaded
            request = loaded.myRequest
        } catch {
            loadError = String(localized: "رابط الدعوة غير صالح أو مُبطَل.\nاطلب رابطًا جديدًا من صاحب التمرين.")
        }
    }

    private func handleJoin() {
        guard !isJoining else { return }
        joinError = nil
        isJoining = true
        Task {
            defer { isJoining = false }
            do {
                switch try await WorkspaceService.shared.joinWorkspace(code: code) {
                case .joined(let wsId):
                    onJoined(wsId)
                    onDismiss()
                case .requested:
                    // No group was joined, so there is none to hand to Home.
                    Haptics.success()
                    request = .pending
                case .declined:
                    Haptics.error()
                    request = .declined
                }
            } catch {
                Haptics.error()
                joinError = preview?.needsApproval == true
                    ? String(localized: "تعذر إرسال الطلب. حاول مرة أخرى.")
                    : String(localized: "تعذر الانضمام. حاول مرة أخرى.")
            }
        }
    }

    private func withdraw() {
        guard !isWithdrawing, let preview else { return }
        joinError = nil
        isWithdrawing = true
        Task {
            defer { isWithdrawing = false }
            do {
                try await WorkspaceService.shared.withdrawJoinRequest(workspaceId: preview.id)
                Haptics.impact(.light)
                request = nil
            } catch {
                Haptics.error()
                joinError = ServerErrorMessage.arabic(for: error)
            }
        }
    }
}
