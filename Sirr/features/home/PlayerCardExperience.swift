import SwiftUI
import UIKit
import ImageIO
import Observation

/// Test portraits are local, partitioned by account, and never sent to a provider.
@MainActor @Observable
final class PlayerCardLibrary {
    static let shared = PlayerCardLibrary()
    @ObservationIgnored private var portraits: [UUID: UIImage] = [:]
    @ObservationIgnored private var loaded: Set<UUID> = []
    private var revision = 0

    func portrait(for id: UUID?) -> UIImage? {
        _ = revision
        guard let id else { return nil }
        if !loaded.contains(id) {
            loaded.insert(id)
            if let url = try? fileURL(id), let data = try? Data(contentsOf: url) {
                portraits[id] = UIImage(data: data)
            } else if let url = try? fileURL(id, legacy: true),
                      let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                portraits[id] = PlayerPortraitLayout.migrateLegacy(image)
            }
            #if DEBUG
            if portraits[id] == nil { portraits[id] = HomeDebugMemberFixture.cardsPortrait(for: id) }
            #endif
        }
        return portraits[id]
    }

    func save(_ image: UIImage, for id: UUID) throws {
        guard let data = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: fileURL(id), options: [.atomic, .completeFileProtection])
        portraits[id] = image
        loaded.insert(id)
        revision += 1
    }

    #if DEBUG
    func erase(for id: UUID) {
        if let url = try? fileURL(id) { try? FileManager.default.removeItem(at: url) }
        portraits[id] = nil
        loaded.remove(id)
        revision += 1
    }
    #endif

    private func fileURL(_ id: UUID, legacy: Bool = false) throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PlayerCardPortraits", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(id.uuidString + (legacy ? "" : ".canvas")).appendingPathExtension("png")
    }

    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard data.count <= 25 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceCreateThumbnailWithTransform: true
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct PlayerCardThumbnail: View {
    let name: String
    let position: String
    var overall: Int = LineupStrength.neutral
    var scores: PlayerRatingScores = .neutral
    var portrait: UIImage?
    var showsScores: Bool = true
    var change: PlayerRatingChange? = nil
    /// The sport to letter the ratings for when the position can't say yet.
    var sportHint: RatingSport? = nil
    var create: (() -> Void)?
    /// The resting card's width. Wider where the screen has room for it.
    var width: CGFloat = 150
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
    @State private var hidesThumbnail = false

    private var card: PlayerCardView {
        PlayerCardView(name: name, position: position, overall: overall, scores: scores,
                       portrait: portrait.map { Image(uiImage: $0) }, showsScores: showsScores, change: change,
                       sportHint: sportHint)
    }

    var body: some View {
        VStack(spacing: 10) {
            Button {
                if portrait == nil, let create { create() } else { isExpanded = true }
            } label: {
                card
                    .frame(width: width, height: width / PlayerCardView.aspectRatio)
                    .modifier(PlayerCardIdleMotion(paused: isExpanded || reduceMotion, width: width))
                    .opacity(hidesThumbnail ? 0 : 1)
                    .transaction { $0.animation = nil }
            }
            .buttonStyle(.plain)
            .background {
                PlayerCardZoomPresenter(isPresented: $isExpanded, hidesThumbnail: $hidesThumbnail,
                                        card: card, reduceMotion: reduceMotion, edit: create)
            }
            .accessibilityLabel(portrait == nil && create != nil ? String(localized: "أنشئ بطاقتك") : String(localized: "تكبير بطاقة \(name)"))
            .accessibilityIdentifier("player-card-thumbnail")
            .contextMenu {
                if portrait != nil, let create {
                    Button("تعديل البطاقة", systemImage: "pencil", action: create)
                }
            }
            if portrait == nil, let create {
                Button("أنشئ بطاقتك", action: create).font(TamrinFont.font(size: 14, weight: .medium))
            }
        }
    }
}

private struct PlayerCardIdleMotion: ViewModifier {
    let paused: Bool
    var width: CGFloat = 150
    @State private var origin = Date()

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused)) { timeline in
            let t = paused ? 0 : timeline.date.timeIntervalSince(origin)
            content
                .overlay {
                    LinearGradient(colors: [.clear, .white.opacity(0.045 + 0.035 * sin(t * 0.65)), .clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .clipShape(.rect(cornerRadius: width * 46.3527 / PlayerCardView.designSize.width))
                        .allowsHitTesting(false)
                }
                .rotation3DEffect(.degrees(sin(t * 0.72) * 1.6), axis: (x: 1, y: 0, z: 0), perspective: 0.3)
                .rotation3DEffect(.degrees(sin(t * 0.51) * 2.2), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
        }
    }
}

