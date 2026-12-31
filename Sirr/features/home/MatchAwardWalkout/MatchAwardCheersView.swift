import SwiftUI

/// What the cheers open over the page.
enum MatchAwardCheerSheet: String, Identifiable {
    case all, write
    var id: Self { self }
}

/// Under the landed card: who has cheered (tap for the list), your own emoji,
/// and the button to write to him. One cheer per person, WhatsApp-style:
/// tapping your emoji again takes it back.
struct MatchAwardCheersView: View {
    let award: MatchAward
    let model: MatchAwardModel
    let open: (MatchAwardCheerSheet) -> Void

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

    var body: some View {
        VStack(spacing: 10) {
            if let error = model.error {
                failure(error)
            } else if !cheers.isEmpty {
                summary
            }
            if award.canCheer == true {
                reactionBar
                writeButton
            }
        }
        .foregroundStyle(.white)
        .environment(\.layoutDirection, .tamrin)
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
                    Text("\(topEmoji.joined())  التهاني · \(cheers.count.tamrinNumber)")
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

    /// The one thing left to do on this page, so it is the filled button the
    /// app uses for that. A pencil at the end of the emoji was taken for a
    /// seventh one. Once he has written, it steps back among the rows.
    private var writeButton: some View {
        let hasWritten = award.myCheer?.note != nil
        return TamrinActionButton(
            title: hasWritten ? String(localized: "عدّل تهنئتك") : String(localized: "اكتب له تهنئة"),
            systemImage: "square.and.pencil",
            prominent: !hasWritten,
            tint: .white,
            labelColor: hasWritten ? nil : .black
        ) { open(.write) }
            .disabled(model.isSaving)
    }

    /// «خالد: استاهلها والله»: the name quiet, what he said in full, as in
    /// the list this opens.
    private static func line(from name: String, _ note: String) -> AttributedString {
        // The mark holds the line to the app's direction. Without it the name
        // landed after the words it introduces.
        let mark = LayoutDirection.tamrin == .rightToLeft ? "\u{200F}" : "\u{200E}"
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

    private var reactionBar: some View {
        HStack(spacing: 4) {
            ForEach(MatchAwardCheer.emoji, id: \.self) { emoji in
                let mine = award.myCheer?.emoji == emoji
                Button {
                    Task { await model.cheer(emoji: mine ? nil : emoji, note: award.myCheer?.note) }
                } label: {
                    Text(emoji)
                        .font(.system(size: 24))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(mine ? Color.white.opacity(0.18) : .clear, in: .circle)
                        .scaleEffect(mine ? 1.1 : 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji)
                .accessibilityAddTraits(mine ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.2), value: award.myCheer?.emoji)
        .disabled(model.isSaving)
    }
}

/// Writing to him. The sheet the lineup's thoughts are written in.
struct MatchAwardCheerComposer: View {
    let model: MatchAwardModel

    var body: some View {
        LineupThoughtComposer(
            existing: model.award?.myCheer?.note,
            title: String(localized: "تهنئتك"),
            placeholder: String(localized: "قل له كلمة"),
            deleteTitle: String(localized: "حذف تهنئتي"),
            suggestions: []
        ) { note in
            await model.cheer(emoji: model.award?.myCheer?.emoji, note: note)
        }
    }
}

/// Every cheer: who, their emoji, and what they said. What was said is what
/// the list is opened for, so it is the large line and the name the small one.
struct MatchAwardCheersList: View {
    let cheers: [MatchAwardCheer]
    @Environment(\.dismiss) private var dismiss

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
