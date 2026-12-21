import SwiftUI

/// What a player's page says about his rating before any number: who rated
/// him, and what is left for me to do about it.
///
/// One reading of the fetched summary, shared by the row under a card, the
/// panel of a player without one and the rate button, so the three never tell
/// different versions of the same state.
struct PlayerRatingStatus {
    enum Phase {
        case loading
        case failed
        case positionRequired
        /// Nobody has rated him yet.
        case unrated
        /// Others have, and their numbers stay closed until I rate him too.
        case locked
        case revealed
    }

    let phase: Phase
    let symbol: String
    /// How many players rated him, once there is a count worth stating. The
    /// row sets it as a figure of its own in place of the symbol.
    let raters: Int?
    /// The line everyone reads: for a rated player, how many people rated him.
    let title: String
    /// The quieter second line. Most states are said in one.
    let detail: String?
    /// The rate button's wording in this state. Whether there is a button at
    /// all is the page's decision, not this one's.
    let actionTitle: String
    let actionSymbol: String

    /// - Parameters:
    ///   - canSubmit: False on my own page, where nothing is asked of me and
    ///     so nothing is held back.
    ///   - reveals: Whether the group's numbers may be shown right now.
    init(rating: PlayerRatingSummary?, isLoading: Bool, loadFailed: Bool,
         canSubmit: Bool, positionRequired: Bool, reveals: Bool) {
        let hasRated = rating?.hasRated == true

        if let rating, reveals, !rating.isUnrated, let overall = rating.averageOverall {
            phase = .revealed
            symbol = "person.2.fill"
            raters = rating.ratingsCount
            title = Self.headline(raters: rating.ratingsCount, ofMe: !canSubmit)
            var words = [RatingBand.label(for: overall)]
            if canSubmit, let mine = rating.myOverall {
                words.append(String(localized: "تقييمك: \(mine.tamrinNumber)"))
            }
            detail = words.joined(separator: " · ")
        } else if isLoading {
            // Until the fetch lands, the page says nothing it might have to
            // take back: "nobody rated him" is a claim, not a placeholder.
            phase = .loading
            symbol = "person.2.fill"
            raters = nil
            title = String(localized: "التقييم")
            detail = String(localized: "نجيب تقييمه…")
        } else if rating == nil, loadFailed {
            // Says so rather than claiming nobody has rated him.
            phase = .failed
            symbol = "wifi.exclamationmark"
            raters = nil
            title = String(localized: "تعذّر جلب التقييم")
            detail = String(localized: "تحقق من اتصالك وحاول مرة ثانية.")
        } else if positionRequired {
            phase = .positionRequired
            symbol = "exclamationmark.circle.fill"
            raters = nil
            title = String(localized: "المركز مطلوب")
            detail = String(localized: "لازم يحدد اللاعب مركزه قبل ما يبدأ التقييم.")
        } else if rating?.isUnrated ?? true {
            phase = .unrated
            symbol = "person.2.slash.fill"
            raters = nil
            title = canSubmit
                ? String(localized: "ما قيّمه أحد، كن الأول")
                : String(localized: "باقي ما قُيم")
            detail = canSubmit
                ? nil
                : String(localized: "ما وصلك أي تقييم إلى الآن. تظهر النتيجة هنا بدون أسماء المقيمين.")
        } else {
            // Not "unavailable": it is there, and there is one thing to do
            // about it. The count says the first half and the button under it
            // says the second, so this state needs no sentence of its own.
            phase = .locked
            symbol = "lock.fill"
            raters = rating?.ratingsCount ?? 0
            title = Self.headline(raters: rating?.ratingsCount ?? 0, ofMe: false)
            detail = nil
        }

        if phase == .locked {
            actionTitle = String(localized: "قيّمه وتنفتح لك أرقامه")
            actionSymbol = "lock.open.fill"
        } else if hasRated {
            actionTitle = String(localized: "عدّل تقييمك")
            actionSymbol = "slider.horizontal.3"
        } else {
            actionTitle = String(localized: "قيّم اللاعب")
            actionSymbol = "star.fill"
        }
    }

    /// The words beside the figure: «4» then «لاعبين قيّموه». The figure is
    /// set apart in the row, so the sentence never has to carry a number,
    /// which is what made two read «قيّمه لاعبين» (the same word as the
    /// plural). One row per rater in a group, so ratings are people.
    private static func headline(raters: Int, ofMe: Bool) -> String {
        switch (raters, ofMe) {
        case (1, false): String(localized: "لاعب قيّمه")
        case (1, true): String(localized: "لاعب قيّمك")
        case (2...10, false): String(localized: "لاعبين قيّموه")
        case (2...10, true): String(localized: "لاعبين قيّموك")
        case (_, false): String(localized: "لاعب قيّموه")
        case (_, true): String(localized: "لاعب قيّموك")
        }
    }
}

/// The status in words: the headline, and under it the line only some states
/// have.
struct RatingStatusText: View {
    let status: PlayerRatingStatus
    /// The panels have a crest where the row has its figure, so there the
    /// count leads the headline instead: «4 لاعبين قيّموه».
    var includesCount = true

    private var headline: String {
        guard includesCount, let raters = status.raters else { return status.title }
        return "\(raters.tamrinNumber) \(status.title)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(headline)
                .font(TamrinFont.font(size: 17, weight: .bold))
                .foregroundStyle(.primary)
                // The count rolls when my own rating lands in it.
                .contentTransition(.numericText())
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)

            if let detail = status.detail {
                Text(detail)
                    .font(TamrinFont.font(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.blurReplace)
            }
        }
    }
}

/// Who rated him, as a row of its own directly under his card and above the
/// button. The count used to be half a caption under that button, where it
/// read as fine print; it is the reason to tap, so it is said first.
///
/// The anatomy is the option row's from the reminder sheet (icon well, a
/// headline over a quieter line, on a card), without the selection.
struct RatingStatusRow: View {
    let status: PlayerRatingStatus

    var body: some View {
        HStack(spacing: 13) {
            well

            RatingStatusText(status: status, includesCount: false)

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TamrinTheme.card, in: .rect(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The count, when there is one, is the figure in the well: it is the
    /// thing the owner wanted seen at a glance. The other states keep their
    /// symbol there.
    @ViewBuilder
    private var well: some View {
        Group {
            if let raters = status.raters {
                Text(raters.tamrinNumber)
                    .font(TamrinFont.font(size: 24, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(raters)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 4)
            } else {
                Image(systemName: status.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .frame(width: 52, height: 52)
        .background(TamrinTheme.secondary, in: .rect(cornerRadius: 17, style: .continuous))
    }
}
