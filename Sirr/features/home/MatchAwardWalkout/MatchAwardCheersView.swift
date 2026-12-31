import SwiftUI

/// What the cheers open over the page.
enum MatchAwardCheerSheet: String, Identifiable {
    case all, emoji
    var id: Self { self }
}

/// Under the landed card: who has cheered (tap for the list), a field to write
/// to him in, and an emoji beside it. One cheer per person: writing again
/// changes what was written, and the same emoji again takes it back.
struct MatchAwardCheersView: View {
    let award: MatchAward
    @Bindable var model: MatchAwardModel
    /// The keyboard is up. The page's, because it holds its scene still for
    /// it and a tap anywhere else puts it away.
    @Binding var isWriting: Bool
    /// The ready emoji are up.
    @Binding var isPicking: Bool
    let open: (MatchAwardCheerSheet) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @FocusState private var isFocused: Bool
    @State private var isSending = false

    private static let rowHeight: CGFloat = 52

    /// What he has already said to him.
    private var sent: String? { award.myCheer?.note }
    private var draft: String { model.cheerDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var cheers: [MatchAwardCheer] { award.cheers ?? [] }
    private var latestNote: MatchAwardCheer? { cheers.first { $0.note != nil } }
    /// The three most used. Equal ones stand in the order they arrived: left
    /// to the dictionary, they traded places every time the page was drawn.
    private var topEmoji: [String] {
        Dictionary(grouping: cheers.compactMap(\.emoji).enumerated(), by: \.element)
            .map { (emoji: $0.key, count: $0.value.count, first: $0.value[0].offset) }
            .sorted { ($1.count, $0.first) < ($0.count, $1.first) }
            .prefix(3).map(\.emoji)
    }

    /// On its side the phone has room for one row under the card.
    private var isShort: Bool { verticalSizeClass == .compact }
    /// Its place is the ready emoji's while they are up, and over the keyboard
    /// there is only room for what he is writing.
    private var hidesSummary: Bool { isWriting || (isPicking && !isShort) }
    /// Nothing over the field: nobody has cheered yet, or it is all one row.
    private var isBare: Bool { isShort || (cheers.isEmpty && model.error == nil) }

    var body: some View {
        let layout = isShort ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            if let error = model.error {
                failure(error)
            } else if !cheers.isEmpty, !(isShort && isWriting) {
                summary
                    .opacity(hidesSummary ? 0 : 1)
                    .allowsHitTesting(!hidesSummary)
                    .accessibilityHidden(hidesSummary)
            }
            if award.canCheer == true {
                HStack(alignment: .bottom, spacing: 8) {
                    field
                    ReactionButton(mine: award.myCheer?.emoji, ready: MatchAwardCheer.emoji, size: Self.rowHeight,
                                   isPicking: $isPicking) { emoji in
                        Task { await model.cheer(emoji: emoji, note: sent) }
                    } onBrowse: {
                        isFocused = false
                        open(.emoji)
                    }
                    .disabled(model.isSaving)
                }
            }
        }
        .padding(.top, isBare ? ReactionButton.roomAbove : 0)
        .foregroundStyle(.white)
        .environment(\.layoutDirection, .tamrin)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isPicking || isWriting)
        .onChange(of: isFocused) { _, focused in
            isWriting = focused
            if focused {
                isPicking = false
                // What he wrote before is his to change, not to write again.
                if draft.isEmpty, let sent { model.cheerDraft = sent }
            } else if !isSending, draft == sent {
                model.cheerDraft = ""
            }
        }
        .onChange(of: isWriting) { _, writing in if !writing { isFocused = false } }
        .onDisappear { isWriting = false; isPicking = false }
    }

    /// Where he writes. Nothing opens over the page for it: a tap, and he is
    /// writing. What he has typed waits here if he leaves it. It grows with
    /// his words, so he reads all of them before they go.
    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("تهنئتك", text: $model.cheerDraft,
                      prompt: Text(sent == nil ? "بارك له…" : "عدّل تهنئتك…").foregroundStyle(.white.opacity(0.62)),
                      axis: .vertical)
                .lineLimit(1...(isFocused ? 3 : 1))
                .font(TamrinFont.body)
                .multilineTextAlignment(.leading)
                .tint(.white)
                .focused($isFocused)
                .submitLabel(.send)
                .disabled(isSending)
                .onChange(of: model.cheerDraft) { old, text in
                    if text.contains(where: \.isNewline) {
                        // In a field that grows, the key that sends arrives as
                        // a new line. More than that was pasted.
                        let isKey = text.count == old.count + 1
                        model.cheerDraft = isKey ? old : text.split(whereSeparator: \.isNewline).joined(separator: " ")
                        if isKey { send() }
                    } else if text.count > MatchAwardCheer.maximumLength {
                        model.cheerDraft = String(text.prefix(MatchAwardCheer.maximumLength))
                    }
                }
                .accessibilityLabel("تهنئتك")
                .padding(.leading, 20)
                .padding(.vertical, 12)
                .frame(minHeight: Self.rowHeight)
                .overlay {
                    // The words are one line high. The whole field answers.
                    if !isFocused {
                        Color.clear.contentShape(.rect)
                            .onTapGesture { isFocused = true }
                            .accessibilityHidden(true)
                    }
                }
            if isFocused, MatchAwardCheer.maximumLength - model.cheerDraft.count <= 15 {
                // Only near the end, where it is about to stop him.
                Text((MatchAwardCheer.maximumLength - model.cheerDraft.count).tamrinNumber)
                    .font(TamrinFont.font(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(height: Self.rowHeight)
            }
            fieldButton.frame(height: Self.rowHeight)
        }
        .padding(.trailing, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: Self.rowHeight / 2, style: .continuous))
        .animation(.snappy(duration: 0.2), value: fieldAction)
    }

    private enum FieldAction { case none, send, delete, wait }

    private var fieldAction: FieldAction {
        if isSending { return .wait }
        if draft.isEmpty { return isFocused && sent != nil ? .delete : .none }
        return draft == sent ? .none : .send
    }

    @ViewBuilder
    private var fieldButton: some View {
        switch fieldAction {
        case .none: EmptyView()
        case .wait: ProgressView().tint(.white).frame(width: 36, height: 36)
        case .send:
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.black, .white)
                    .font(.system(size: 34))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("إرسال التهنئة")
            .transition(.scale(scale: 0.5).combined(with: .opacity))
        case .delete:
            // He emptied what he had sent: the way to take it back.
            Button(action: send) {
                Image(systemName: "trash.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
                    .font(.system(size: 34))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("حذف تهنئتي")
            .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    private func send() {
        let note = draft
        guard !isSending else { return }
        // Nothing new to send: the key only puts the keyboard away.
        guard note != (sent ?? "") else { isFocused = false; return }
        isSending = true
        isFocused = false
        Task {
            let failure = await model.cheer(emoji: award.myCheer?.emoji, note: note)
            isSending = false
            // What did not go out stays written, with why in the row above.
            if failure == nil { model.cheerDraft = "" } else { Haptics.error() }
        }
    }

    private var summary: some View {
        Button { open(.all) } label: {
            HStack(spacing: 10) {
                // Side by side with a hair of space, no ring: the faces are
                // glass, and overlapped they muddied each other.
                HStack(spacing: 3) {
                    ForEach(cheers.prefix(3)) { cheer in
                        MemberAvatar(name: cheer.name, size: 26, imageUrl: cheer.avatarURL)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    if let latestNote, let note = latestNote.note {
                        Text(Self.line(from: latestNote.name, note)).lineLimit(1)
                    }
                    Text("\(Self.mark + topEmoji.joined())  التهاني · \(cheers.count.tamrinNumber)")
                        .font(TamrinFont.font(size: 12, weight: .regular))
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityLabel(cheers.count.counted(.cheer))
        .accessibilityHint("يعرض كل التهاني")
    }

    /// Holds a line to the app's direction. Without it a name landed after the
    /// words it introduces, and the most used emoji was read last.
    private static let mark = LayoutDirection.tamrin == .rightToLeft ? "\u{200F}" : "\u{200E}"

    /// «خالد: استاهلها والله»: the name quiet, what he said in full, as in
    /// the list this opens.
    private static func line(from name: String, _ note: String) -> AttributedString {
        var who = AttributedString(mark + (name.split(separator: " ").first.map(String.init) ?? name) + ": ")
        who.font = TamrinFont.font(size: 13, weight: .regular)
        who.foregroundColor = .white.opacity(0.6)
        var said = AttributedString(note)
        said.font = TamrinFont.font(size: 13, weight: .bold)
        return who + said
    }

    /// In the summary's place and at its height, so the card's own words
    /// above are never covered. It gives the place back after a moment.
    private func failure(_ message: String) -> some View {
        Text(message)
            .font(TamrinFont.font(size: 13, weight: .medium))
            .foregroundStyle(.orange)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 52)
            .task {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                withAnimation(.smooth(duration: 0.25)) { model.error = nil }
            }
    }
}

/// Every cheer: who, their emoji, and what they said. What was said is what
/// the list is opened for, so it is the large line and the name the small one.
struct MatchAwardCheersList: View {
    let model: MatchAwardModel
    @Environment(\.dismiss) private var dismiss

    private var cheers: [MatchAwardCheer] { model.award?.cheers ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(cheers) { cheer in
                        HStack(spacing: 12) {
                            MemberAvatar(name: cheer.name, size: 40, imageUrl: cheer.avatarURL)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cheer.name).font(TamrinFont.font(size: 13, weight: .regular))
                                    .foregroundStyle(.secondary)
                                if let note = cheer.note {
                                    Text(note).font(TamrinFont.font(size: 17, weight: .bold))
                                }
                            }
                            Spacer(minLength: 0)
                            if let emoji = cheer.emoji { Text(emoji).font(.system(size: 24)) }
                        }
                        .padding(14)
                        .background(TamrinTheme.card, in: .rect(cornerRadius: 20, style: .continuous))
                        .accessibilityElement(children: .combine)
                        .contextMenu {
                            if cheer.userId == model.myID, model.award?.canCheer == true {
                                Button("حذف تهنئتي", systemImage: "trash", role: .destructive) {
                                    Task { await model.cheer(emoji: nil, note: nil) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(TamrinTheme.sheet)
            .sheetTitle(String(localized: "التهاني"), subtitle: String(localized: "\(cheers.count.tamrinNumber) من الفريق"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .presentationDetents([.medium, .large])
    }
}
