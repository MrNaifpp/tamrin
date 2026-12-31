import SwiftUI

/// Every emoji, large, for picking one. The ones he uses most come first, then
/// the system keyboard's own groups in its own order.
struct EmojiPickerSheet: View {
    let title: String
    /// The one he has given already. Picking it again takes it back.
    let selected: String?
    let onPick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var position = ScrollPosition()
    @State private var current = EmojiGroup.favorites
    @State private var columns = 6
    private let groups: [Group]

    private struct Group: Identifiable {
        let id: EmojiGroup
        let emoji: [String]

        func rows(of columns: Int) -> [Row] {
            stride(from: 0, to: emoji.count, by: columns).map { start in
                Row(id: start, emoji: emoji[start..<min(start + columns, emoji.count)])
            }
        }
    }

    private struct Row: Identifiable { let id: Int; let emoji: ArraySlice<String> }

    private static let cell: CGFloat = 62
    private static let heading: CGFloat = 38
    private static let side: CGFloat = 14

    /// `offered` fills the first group until he has favourites of his own.
    init(title: String, offered: [String], selected: String?, onPick: @escaping (String?) -> Void) {
        self.title = title
        self.selected = selected
        self.onPick = onPick
        groups = [Group(id: .favorites, emoji: EmojiFavorites.list(offered: offered))]
            + EmojiGroup.fixed.map { Group(id: $0.group, emoji: $0.emoji) }
    }

    /// Every row is as high as the next, so where each group starts is a sum.
    private func height(of group: Group) -> CGFloat {
        CGFloat((group.emoji.count + columns - 1) / columns) * Self.cell
    }

    /// Where each group starts, from the top of the list.
    private var starts: [(group: EmojiGroup, y: CGFloat)] {
        var y: CGFloat = 0
        return groups.map { group in
            defer { y += Self.heading + height(of: group) }
            return (group.id, y)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Only the rows are lazy, a group at a time. In one lazy stack the
                // rows not laid out yet are guessed at, and going to the flags
                // landed a dozen rows into them.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        Text(group.id.title)
                            .font(TamrinFont.font(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .frame(height: Self.heading, alignment: .bottomLeading)
                            .accessibilityAddTraits(.isHeader)
                        LazyVStack(spacing: 0) {
                            ForEach(group.rows(of: columns)) { row($0.emoji) }
                        }
                        .frame(height: height(of: group), alignment: .top)
                    }
                }
                .padding(.horizontal, Self.side)
                .padding(.bottom, 12)
            }
            .scrollPosition($position)
            // The hard edge draws a line right under the title's second line,
            // through the feet of the emoji in it.
            .scrollEdgeEffectStyle(.soft, for: .top)
            .onScrollGeometryChange(for: EmojiGroup.self) { [starts] geometry in
                // A little below the top: a group is the one being looked at
                // once its name has come up there.
                let y = geometry.contentOffset.y + geometry.contentInsets.top + 24
                return starts.last { $0.y <= y }?.group ?? .favorites
            } action: { current = $1 }
            .onGeometryChange(for: Int.self) {
                max(6, Int(($0.size.width - 2 * Self.side) / 66))
            } action: { columns = $0 }
            .background(TamrinTheme.sheet)
            .safeAreaBar(edge: .bottom, spacing: 0) { groupBar }
            .sheetTitle(title, subtitle: selected.map { String(localized: "لحذف تفاعلك اضغط \($0) مرة ثانية") })
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("إغلاق", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, .tamrin)
        .presentationDetents([.medium, .large])
        // Browsing scrolls them where they are; the grabber makes it taller.
        .presentationContentInteraction(.scrolls)
        .presentationBackground(TamrinTheme.sheet)
        .presentationDragIndicator(.visible)
    }

    private func row(_ emoji: ArraySlice<String>) -> some View {
        HStack(spacing: 0) {
            ForEach(emoji, id: \.self) { emoji in
                let isMine = emoji == selected
                Button {
                    EmojiFavorites.picked(emoji)
                    onPick(isMine ? nil : emoji)
                    dismiss()
                } label: {
                    Text(emoji)
                        .font(.system(size: 42))
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.cell)
                        .background { if isMine { Circle().fill(Color.primary.opacity(0.14)) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isMine ? .isSelected : [])
            }
            // A short row keeps its emoji under the ones above them.
            ForEach(emoji.count..<max(columns, emoji.count), id: \.self) { _ in
                Color.clear.frame(maxWidth: .infinity).frame(height: Self.cell)
            }
        }
    }

    @ViewBuilder
    private func icon(of group: EmojiGroup) -> some View {
        if let symbol = group.symbol {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
        } else {
            SmilingFace(size: 19)
        }
    }

    /// The groups, as at the foot of the system's keyboard.
    private var groupBar: some View {
        HStack(spacing: 0) {
            ForEach(groups) { group in
                let isCurrent = group.id == current
                Button {
                    Haptics.selection()
                    position.scrollTo(y: starts.first { $0.group == group.id }?.y ?? 0)
                } label: {
                    icon(of: group.id)
                        .foregroundStyle(isCurrent ? .primary : .secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if isCurrent { Circle().fill(Color.primary.opacity(0.1)).padding(4) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(group.id.title)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .animation(.snappy(duration: 0.2), value: current)
    }
}

/// The emoji he picks most, kept on this phone.
enum EmojiFavorites {
    private static let key = "emoji.picked"
    /// How many picks back it looks, so a favourite of last season gives way.
    private static let memory = 80
    /// Three rows.
    private static let limit = 18

    static func picked(_ emoji: String) {
        let past = UserDefaults.standard.stringArray(forKey: key) ?? []
        UserDefaults.standard.set(Array(([emoji] + past).prefix(memory)), forKey: key)
    }

    /// His own, the most picked first and the latest of equals; then the
    /// offered ones in the places left.
    static func list(offered: [String]) -> [String] {
        let past = UserDefaults.standard.stringArray(forKey: key) ?? []
        let mine = Dictionary(grouping: past.enumerated(), by: \.element)
            .map { (emoji: $0.key, times: $0.value.count, latest: $0.value[0].offset) }
            .sorted { ($1.times, $0.latest) < ($0.times, $1.latest) }
            .map(\.emoji)
        return Array((mine + offered.filter { !mine.contains($0) }).prefix(limit))
    }
}

/// A button that gives an emoji. Tapped, it opens all of them. Held, the ready
/// ones rise out of it: slide onto one and let go, or let go and tap it.
struct ReactionButton: View {
    /// The one he has given.
    let mine: String?
    let ready: [String]
    let size: CGFloat
    /// The ready ones are up. The page's, so a tap anywhere else closes them.
    @Binding var isPicking: Bool
    let onPick: (String?) -> Void
    let onBrowse: () -> Void

    /// What the ready ones stand in, over the button. A bar at the edge of the
    /// screen answers only inside its own bounds: one holding this button
    /// keeps the room, or a tap on an emoji lands on the page behind it.
    static let roomAbove: CGFloat = ReadyEmojiBar.height + 10

    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isPressed = false
    @State private var hold: Task<Void, Never>?
    /// This press is the one that brought them up.
    @State private var hasOpened = false
    /// The one under a finger that has not been lifted yet, or the count of
    /// them for the plus at the end.
    @State private var aimed: Int?
    @State private var bar = CGRect.zero

    /// One of his own that is not among the ready ones takes the last place,
    /// so what he gave is always there to take back.
    private var choices: [String] {
        guard let mine, !ready.contains(mine) else { return ready }
        return ready.dropLast() + [mine]
    }

    var body: some View {
        face
            .frame(width: size, height: size)
            // In the glass itself: it gives under the finger, and a disc laid
            // on it stayed behind.
            .glassEffect(.regular.tint(mine == nil ? nil : .white.opacity(0.2)).interactive(), in: .circle)
            .contentShape(.circle)
            .gesture(press)
            .onChange(of: isPressed) { _, pressed in
                hold?.cancel()
                guard pressed else { return }
                hasOpened = false
                aimed = nil
                guard !isPicking else { return }
                hold = Task {
                    do { try await Task.sleep(for: .seconds(0.28)) } catch { return }
                    hasOpened = true
                    Haptics.impact(.medium)
                    isPicking = true
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(mine.map { String(localized: "تفاعلك \($0)") } ?? String(localized: "تفاعل بإيموجي"))
            .accessibilityHint("يعرض كل الإيموجي")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onBrowse() }
            .accessibilityAction(named: "الإيموجي الجاهزة") { isPicking = true }
            .overlay(alignment: .topTrailing) {
                if isPicking {
                    ReadyEmojiBar(choices: choices, mine: mine, aimed: aimed, onPick: pick) {
                        isPicking = false
                        onBrowse()
                    }
                    .fixedSize()
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bar = $0 }
                    // Standing over the button. Its place in the layout is the
                    // button's own, so that is where it grows from.
                    .offset(y: -Self.roomAbove)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.3, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.32, bounce: 0.28), value: isPicking)
            .animation(.spring(duration: 0.35, bounce: 0.4), value: mine)
    }

    @ViewBuilder
    private var face: some View {
        if let mine {
            Text(mine)
                .font(.system(size: size * 0.54))
                .id(mine)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        } else {
            SmilingFace(size: size * 0.52, hasPlus: true)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }

    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isPressed) { _, pressed, _ in pressed = true }
            .onChanged { touch in
                if hasOpened {
                    aim(at: touch.location)
                } else if hypot(touch.translation.width, touch.translation.height) > 16 {
                    hold?.cancel()
                }
            }
            .onEnded { touch in
                if hasOpened {
                    // Let go on nothing, they stay up to be tapped.
                    guard let aimed else { return }
                    self.aimed = nil
                    if aimed < choices.count {
                        pick(choices[aimed])
                    } else {
                        isPicking = false
                        onBrowse()
                    }
                } else if hypot(touch.translation.width, touch.translation.height) <= 16 {
                    if isPicking { isPicking = false } else { onBrowse() }
                }
            }
    }

    private func aim(at finger: CGPoint) {
        var next: Int?
        // The finger covers what it is on, so the row answers to one held
        // well above it or below it too, short of the button itself.
        if bar.insetBy(dx: -8, dy: 0).contains(CGPoint(x: finger.x, y: bar.midY)),
           finger.y > bar.minY - 70, finger.y < bar.maxY + 8 {
            let along = direction == .rightToLeft ? bar.maxX - finger.x : finger.x - bar.minX
            let place = Int(((along - ReadyEmojiBar.inset) / ReadyEmojiBar.cell).rounded(.down))
            next = min(max(place, 0), choices.count)
        }
        guard next != aimed else { return }
        aimed = next
        if next != nil { Haptics.selection() }
    }

    private func pick(_ emoji: String) {
        EmojiFavorites.picked(emoji)
        isPicking = false
        onPick(emoji == mine ? nil : emoji)
    }
}

/// The ready ones in a row, and a plus for the rest of them.
private struct ReadyEmojiBar: View {
    let choices: [String]
    let mine: String?
    let aimed: Int?
    let onPick: (String) -> Void
    let onBrowse: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasRisen = false

    static let cell: CGFloat = 46
    static let height: CGFloat = 54
    static let inset: CGFloat = 7

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.element) { index, emoji in
                Button { onPick(emoji) } label: {
                    Text(emoji)
                        .font(.system(size: 30))
                        .frame(width: Self.cell, height: Self.height)
                        .background { if mine == emoji { Circle().fill(.white.opacity(0.22)).padding(3) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mine == emoji ? .isSelected : [])
                .modifier(rise(of: index))
            }
            Button(action: onBrowse) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: .circle)
                    .frame(width: Self.cell, height: Self.height)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("كل الإيموجي")
            .modifier(rise(of: choices.count))
        }
        .padding(.horizontal, Self.inset)
        .glassEffect(.regular.interactive(), in: .capsule)
        .onAppear { hasRisen = true }
        .accessibilityElement(children: .contain)
    }

    /// One after another, from the button they come out of.
    private func rise(of index: Int) -> some ViewModifier {
        EmojiRise(isUp: hasRisen || reduceMotion, isAimed: aimed == index,
                  delay: Double(choices.count - index) * 0.022)
    }
}

private struct EmojiRise: ViewModifier {
    let isUp: Bool
    let isAimed: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(isUp ? 1 : 0.2)
            .offset(y: isUp ? 0 : 18)
            .animation(.spring(duration: 0.36, bounce: 0.42).delay(delay), value: isUp)
            .scaleEffect(isAimed ? 1.45 : 1, anchor: .bottom)
            .offset(y: isAimed ? -8 : 0)
            .animation(.spring(duration: 0.22, bounce: 0.3), value: isAimed)
    }
}

/// A smiling face in outline, and with a plus at its corner when it is there
/// to add one. Drawn here because the system's own `face.smiling` comes out as
/// a solid disc on a dark ground. The plus is on the right in both languages,
/// like the badges of the system's symbols.
struct SmilingFace: View {
    let size: CGFloat
    var hasPlus = false

    var body: some View {
        ZStack {
            Outline(hasPlus: hasPlus)
                .stroke(style: StrokeStyle(lineWidth: size * 0.082, lineCap: .round, lineJoin: .round))
            Eyes(hasPlus: hasPlus).fill()
        }
        .frame(width: size, height: size)
        // A shape is mirrored in Arabic unless told otherwise.
        .environment(\.layoutDirection, .leftToRight)
    }

    /// Where the face stands in the square: it gives up the corner to the plus.
    private static func face(in rect: CGRect, hasPlus: Bool) -> (centre: CGPoint, radius: CGFloat) {
        hasPlus
            ? (CGPoint(x: rect.minX + rect.width * 0.45, y: rect.minY + rect.height * 0.55), rect.width * 0.39)
            : (CGPoint(x: rect.midX, y: rect.midY), rect.width * 0.44)
    }

    private struct Outline: Shape {
        let hasPlus: Bool

        func path(in rect: CGRect) -> Path {
            let (centre, radius) = SmilingFace.face(in: rect, hasPlus: hasPlus)
            var path = Path()
            if hasPlus {
                // Open at the corner, where the plus stands clear of it.
                path.addArc(center: centre, radius: radius, startAngle: .degrees(-9), endAngle: .degrees(-81), clockwise: false)
                let plus = CGPoint(x: rect.minX + rect.width * 0.865, y: rect.minY + rect.height * 0.135), arm = rect.width * 0.135
                path.move(to: CGPoint(x: plus.x - arm, y: plus.y))
                path.addLine(to: CGPoint(x: plus.x + arm, y: plus.y))
                path.move(to: CGPoint(x: plus.x, y: plus.y - arm))
                path.addLine(to: CGPoint(x: plus.x, y: plus.y + arm))
            } else {
                path.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            }
            // The smile.
            path.move(to: CGPoint(x: centre.x - radius * 0.44, y: centre.y + radius * 0.24))
            path.addQuadCurve(to: CGPoint(x: centre.x + radius * 0.44, y: centre.y + radius * 0.24),
                              control: CGPoint(x: centre.x, y: centre.y + radius * 0.76))
            return path
        }
    }

    private struct Eyes: Shape {
        let hasPlus: Bool

        func path(in rect: CGRect) -> Path {
            let (centre, radius) = SmilingFace.face(in: rect, hasPlus: hasPlus)
            let eye = CGSize(width: radius * 0.24, height: radius * 0.32)
            var path = Path()
            for side in [-1.0, 1.0] {
                path.addEllipse(in: CGRect(x: centre.x + side * radius * 0.34 - eye.width / 2,
                                           y: centre.y - radius * 0.22 - eye.height / 2,
                                           width: eye.width, height: eye.height))
            }
            return path
        }
    }
}
