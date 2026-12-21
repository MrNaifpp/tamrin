import SwiftUI
import MapKit

/// Where a player is from, as small as he wants to say it: a village, a
/// town, a neighbourhood. The walkout's map lands on the place itself; the
/// region it falls in is only the small line under its name.
nonisolated struct Hometown: Codable, Equatable, Hashable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    /// The place's real border, looked up once when he picked it. Nil for a
    /// place saved before borders, or when the lookup found none: the
    /// walkout then lights his region, as it always did.
    var boundary: HometownBoundary? = nil

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    /// What the border is: `village`, `town`, `city`, `neighbourhood`,
    /// `governorate`…
    var boundaryKind: String? { boundary?.kind }

    /// The Saudi region it falls in (`sa-01`…), or nil outside the kingdom.
    var regionId: String? { SaudiRegionMap.shared.regionID(containing: self) }
}

/// A place's border from OpenStreetMap (© OpenStreetMap contributors, ODbL):
/// its own outline when it has one, else the governorate it is in.
nonisolated struct HometownBoundary: Codable, Equatable, Hashable, Sendable {
    /// OpenStreetMap's word for what the outline is (`village`, `town`,
    /// `city`, `neighbourhood`), or `governorate` when the place had no
    /// outline of its own.
    var kind: String
    /// The name the outline carries there («ذو عين», «محافظة الرس»), which
    /// need not be the one he typed.
    var name: String
    /// Polygons → rings (the outline first, then any holes) → `[lon, lat]`.
    /// A governorate with islands has one polygon per island.
    var polygons: [[[[Double]]]]

    init(kind: String, name: String, polygons: [[[[Double]]]]) {
        self.kind = kind
        self.name = name
        self.polygons = polygons
    }

    private enum CodingKeys: String, CodingKey { case kind, name, polygons }

    /// Never throws: a border that doesn't read is no border, and must not
    /// take the profile or the award it rides in down with it.
    init(from decoder: Decoder) throws {
        let c = try? decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c?.decode(String.self, forKey: .kind)) ?? "place"
        name = (try? c?.decode(String.self, forKey: .name)) ?? ""
        polygons = (try? c?.decode([[[[Double]]]].self, forKey: .polygons)) ?? []
    }

    var isEmpty: Bool { !polygons.contains { ($0.first?.count ?? 0) > 2 } }
}

extension SaudiRegionMap {
    /// The map's own Web Mercator position (0…1) for a place.
    static func point(for hometown: Hometown) -> CGPoint {
        project(longitude: hometown.longitude, latitude: hometown.latitude)
    }

    func regionID(containing hometown: Hometown) -> String? {
        let point = Self.point(for: hometown)
        return regions.first { region in
            region.bounds.insetBy(dx: -0.0001, dy: -0.0001).contains(point)
                && Self.contains(point, in: region.rings)
        }?.id
    }

    /// Even-odd across every ring, so islands count and holes don't.
    private static func contains(_ point: CGPoint, in rings: [[CGPoint]]) -> Bool {
        var inside = false
        for ring in rings where ring.count > 2 {
            var j = ring.count - 1
            for i in ring.indices {
                let a = ring[i], b = ring[j]
                if (a.y > point.y) != (b.y > point.y),
                   point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x {
                    inside.toggle()
                }
                j = i
            }
        }
        return inside
    }
}

// MARK: - Picker

/// Apple Maps' own suggestions, kept inside Saudi Arabia, so a player can
/// name the smallest place he is from and we still know where it is.
@MainActor @Observable
final class HometownSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        completer.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 23.9, longitude: 45.1),
            span: MKCoordinateSpan(latitudeDelta: 18, longitudeDelta: 22))
    }

    func search(_ query: String) {
        if query.isEmpty { results = [] } else { completer.queryFragment = query }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        Task { @MainActor in self.results = results }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {}

    /// Resolves a suggestion to a place with a coordinate. Its own title is the
    /// name, because that is the smallest thing the player typed toward.
    func resolve(_ completion: MKLocalSearchCompletion) async -> Hometown? {
        let response = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        guard let item = response?.mapItems.first else { return nil }
        let coordinate = item.location.coordinate
        let name = completion.title.components(separatedBy: "،").first?
            .components(separatedBy: ",").first?
            .trimmingCharacters(in: .whitespaces) ?? completion.title
        return Hometown(name: name.isEmpty ? completion.title : name,
                        latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

struct HometownPicker: View {
    let done: (Hometown) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = HometownSearch()
    @State private var query = ""
    @State private var resolving: String?
    @State private var outside = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            results
                .navigationTitle(String(localized: "من وين طال عمرك؟"))
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "اسم القرية أو المحافظة أو المدينة")
                .autocorrectionDisabled()
                .onChange(of: trimmed) { _, value in outside = false; search.search(value) }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("إلغاء", role: .cancel) { dismiss() }
                    }
                }
                .background(TamrinTheme.sheet)
        }
        .environment(\.layoutDirection, .tamrin)
    }

    @ViewBuilder
    private var results: some View {
        if search.results.isEmpty {
            ContentUnavailableView {
                Label("من وين طال عمرك؟", systemImage: "mappin.and.ellipse")
            } description: {
                Text("اكتب أصغر مكان أنت منه: القرية أو المحافظة أو المدينة. منه يبدأ إعلانك لو صرت رجل المباراة.")
            }
            .frame(maxHeight: .infinity)
        } else {
            List {
                if outside {
                    Text("اختر مكانًا داخل السعودية.")
                        .font(TamrinFont.footnote).foregroundStyle(.orange)
                }
                ForEach(search.results, id: \.self) { result in
                    Button { pick(result) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.title).font(TamrinFont.font(size: 16, weight: .medium))
                                if !result.subtitle.isEmpty {
                                    Text(result.subtitle).font(TamrinFont.footnote).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if resolving == result.title + result.subtitle { ProgressView() }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        guard resolving == nil else { return }
        resolving = result.title + result.subtitle
        Task {
            defer { resolving = nil }
            guard var place = await search.resolve(result) else { return }
            guard place.regionId != nil else { outside = true; return }
            // The border is looked up once, here. A lookup that fails or
            // finds nothing saves the place without one.
            place.boundary = await HometownBoundaryLookup.boundary(for: place)
            done(place)
            dismiss()
        }
    }
}
