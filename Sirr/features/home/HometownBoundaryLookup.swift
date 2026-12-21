import Foundation

/// Finds the real border of the place a player picked, from OpenStreetMap's
/// Nominatim (© OpenStreetMap contributors, ODbL). It runs once, when he
/// confirms a place in `HometownPicker`; the typing suggestions stay with
/// MapKit, as Nominatim's usage policy asks.
///
/// The rule, nothing guessed:
/// 1. Search the name he picked, first near where he picked it (~0.3°
///    around it), then anywhere in the kingdom if nothing there qualifies.
///    Only places and boundaries count, and only one that holds his point or
///    lies within 5 km of it. The closest name wins, then the nearest, then
///    the smallest. If it has an outline of its own, that is the border.
/// 2. Otherwise the governorate his point is in (reverse lookup at zoom 8).
/// 3. Otherwise nothing: the walkout lights his region, as before.
nonisolated enum HometownBoundaryLookup {
    /// What a border may weigh, all parts together, once simplified.
    static let maximumPoints = 400

    static func boundary(for place: Hometown) async -> HometownBoundary? {
        await Task.detached(priority: .userInitiated) { await resolve(place) }.value
    }

    private static func resolve(_ place: Hometown) async -> HometownBoundary? {
        let query = clean(place.name)
        guard !query.isEmpty else { return nil }
        let lat = place.latitude, lon = place.longitude
        // Riyadh's neighbourhoods are mapped as «السويدي», not «حي السويدي».
        let bare = query.replacingOccurrences(of: #"^(حي|قرية) "#, with: "", options: .regularExpression)
        let box = [lon - 0.3, lat + 0.3, lon + 0.3, lat - 0.3].map { String($0) }.joined(separator: ",")

        var candidates = (try? await search([
            URLQueryItem(name: "q", value: bare),
            URLQueryItem(name: "viewbox", value: box),
            URLQueryItem(name: "bounded", value: "1")])) ?? []
        if best(of: candidates, for: place) == nil {
            candidates += (try? await search([URLQueryItem(name: "q", value: query)])) ?? []
        }
        if let chosen = best(of: candidates, for: place) {
            if let polygons = chosen.geojson?.polygons, !polygons.isEmpty,
               let border = make(kind: kind(of: chosen), name: chosen.name ?? place.name, polygons: polygons) {
                return border
            }
        }

        guard let around = try? await reverse(latitude: lat, longitude: lon),
              around.category == "boundary",
              let polygons = around.geojson?.polygons, !polygons.isEmpty,
              Geometry.contains(polygons, longitude: lon, latitude: lat) else { return nil }
        return make(kind: "governorate", name: around.name ?? "", polygons: polygons)
    }

    // MARK: Choosing

    private static func best(of candidates: [Place], for place: Hometown) -> Place? {
        let wanted = normalized(place.name)
        typealias Score = (name: Int, distance: Double, area: Double)
        var chosen: (place: Place, score: Score)?
        for candidate in candidates {
            guard candidate.category == "place" || candidate.category == "boundary" else { continue }
            let polygons = candidate.geojson?.polygons ?? []
            let distance: Double
            if !polygons.isEmpty {
                distance = Geometry.distanceKm(from: polygons, latitude: place.latitude, longitude: place.longitude)
            } else if let lat = candidate.lat.flatMap(Double.init), let lon = candidate.lon.flatMap(Double.init) {
                distance = Geometry.haversineKm(place.latitude, place.longitude, lat, lon)
            } else {
                continue
            }
            guard distance <= 5 else { continue }
            let name = normalized(candidate.name ?? "")
            let nameRank = name == wanted ? 0 : (!name.isEmpty && (name.contains(wanted) || wanted.contains(name)) ? 1 : 2)
            let score: Score = (nameRank, (distance * 10).rounded() / 10, Geometry.area(polygons))
            if let current = chosen?.score, (current.name, current.distance, current.area) <= (score.name, score.distance, score.area) {
                continue
            }
            chosen = (candidate, score)
        }
        return chosen?.place
    }

    private static func kind(of place: Place) -> String {
        let word = place.addresstype ?? place.type ?? "place"
        return ["province", "county", "state_district"].contains(word) ? "governorate" : word
    }

    private static func make(kind: String, name: String, polygons: [[[[Double]]]]) -> HometownBoundary? {
        let simplified = Geometry.simplify(polygons, maximumPoints: maximumPoints)
        guard !simplified.isEmpty else { return nil }
        return HometownBoundary(kind: kind, name: name, polygons: simplified)
    }

    // MARK: Names

    private static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "[\u{064B}-\u{0652}\u{0670}\u{0640}]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// «ذي عين» and «ذو عين», «العُلا» and «العلا», «حي السويدي» and
    /// «السويدي» are each one name.
    private static func normalized(_ name: String) -> String {
        var s = clean(name)
            .replacingOccurrences(of: "[أإآ]", with: "ا", options: .regularExpression)
            .replacingOccurrences(of: "ة", with: "ه")
            .replacingOccurrences(of: "ى", with: "ي")
        s = s.replacingOccurrences(of: #"^(ذي|ذا) "#, with: "ذو ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(حي|قرية) "#, with: "", options: .regularExpression)
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Nominatim

    private nonisolated struct Place: Decodable {
        let category: String?
        let type: String?
        let addresstype: String?
        let name: String?
        let lat: String?
        let lon: String?
        let geojson: Shape?
    }

    /// Only outlines are kept; a point or a line reads as none.
    private nonisolated struct Shape: Decodable {
        let polygons: [[[[Double]]]]
        private enum Keys: String, CodingKey { case type, coordinates }
        init(from decoder: Decoder) throws {
            let c = try? decoder.container(keyedBy: Keys.self)
            switch (try? c?.decode(String.self, forKey: .type)) ?? "" {
            case "Polygon":
                polygons = (try? c?.decode([[[Double]]].self, forKey: .coordinates)).map { [$0] } ?? []
            case "MultiPolygon":
                polygons = (try? c?.decode([[[[Double]]]].self, forKey: .coordinates)) ?? []
            default:
                polygons = []
            }
        }
    }

    private static func search(_ items: [URLQueryItem]) async throws -> [Place] {
        let data = try await get("/search", items + [
            URLQueryItem(name: "countrycodes", value: "sa"),
            URLQueryItem(name: "limit", value: "8")])
        return try JSONDecoder().decode([Place].self, from: data)
    }

    private static func reverse(latitude: Double, longitude: Double) async throws -> Place {
        let data = try await get("/reverse", [
            URLQueryItem(name: "lat", value: String(latitude)),
            URLQueryItem(name: "lon", value: String(longitude)),
            URLQueryItem(name: "zoom", value: "8")])
        return try JSONDecoder().decode(Place.self, from: data)
    }

    private static let gate = Gate()

    private static func get(_ path: String, _ items: [URLQueryItem]) async throws -> Data {
        guard var components = URLComponents(string: "https://nominatim.openstreetmap.org" + path) else {
            throw URLError(.badURL)
        }
        components.queryItems = items + [
            URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "polygon_geojson", value: "1"),
            URLQueryItem(name: "accept-language", value: "ar")]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Tamrin iOS (hometown picker)", forHTTPHeaderField: "User-Agent")
        await gate.wait()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// At most one request a second, as Nominatim's usage policy asks.
    private actor Gate {
        private var next = Date.distantPast

        func wait() async {
            let slot = max(Date(), next)
            next = slot.addingTimeInterval(1.1)
            let delay = slot.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
        }
    }
}

extension HometownBoundary {
    /// Whether this border is really his place's: it holds the point, or
    /// lies within `km` of it. A border saved for another place is not drawn.
    func belongs(toLatitude latitude: Double, longitude: Double, withinKm km: Double = 5) -> Bool {
        !isEmpty && Geometry.distanceKm(from: polygons, latitude: latitude, longitude: longitude) <= km
    }
}

/// Plain geometry on `[lon, lat]` polygons.
private nonisolated enum Geometry {
    typealias Vertex = (x: Double, y: Double, lon: Double, lat: Double)

    static func haversineKm(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * 6371 * asin(min(1, sqrt(a)))
    }

    /// Even-odd across every ring, so islands count and holes don't.
    static func contains(_ polygons: [[[[Double]]]], longitude: Double, latitude: Double) -> Bool {
        var inside = false
        for ring in polygons.joined() where ring.count > 2 {
            var j = ring.count - 1
            for i in ring.indices {
                let a = ring[i], b = ring[j]
                guard a.count > 1, b.count > 1 else { j = i; continue }
                if (a[1] > latitude) != (b[1] > latitude),
                   longitude < (b[0] - a[0]) * (latitude - a[1]) / (b[1] - a[1]) + a[0] {
                    inside.toggle()
                }
                j = i
            }
        }
        return inside
    }

    /// Zero inside; else to the nearest corner of an outline.
    static func distanceKm(from polygons: [[[[Double]]]], latitude: Double, longitude: Double) -> Double {
        if contains(polygons, longitude: longitude, latitude: latitude) { return 0 }
        var nearest = Double.infinity
        for polygon in polygons {
            for point in polygon.first ?? [] where point.count > 1 {
                nearest = min(nearest, haversineKm(latitude, longitude, point[1], point[0]))
            }
        }
        return nearest
    }

    static func project(_ point: [Double]) -> (x: Double, y: Double) {
        let lat = min(max(point[1], -85.05), 85.05) * .pi / 180
        return ((point[0] + 180) / 360, (1 - log(tan(lat) + 1 / cos(lat)) / .pi) / 2)
    }

    /// In the map's own (Web Mercator) units.
    static func ringArea(_ ring: [[Double]]) -> Double {
        let points = ring.filter { $0.count > 1 }.map(project)
        guard points.count > 2 else { return 0 }
        var sum = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    static func area(_ polygons: [[[[Double]]]]) -> Double {
        polygons.reduce(0) { $0 + ringArea($1.first ?? []) }
    }

    /// Douglas–Peucker in map units, as coarse as it has to be to come in
    /// under `maximumPoints` and no coarser. Parts under 1% of the largest
    /// are dropped (a governorate's rocks), the islands that matter kept.
    static func simplify(_ polygons: [[[[Double]]]], maximumPoints: Int) -> [[[[Double]]]] {
        let areas = polygons.map { ringArea($0.first ?? []) }
        guard let largest = areas.max(), largest > 0 else { return [] }
        let kept = zip(polygons, areas).filter { $0.1 >= largest * 0.01 }.map(\.0)
        let projected: [[[Vertex]]] = kept.map { polygon in
            polygon.map { ring in
                ring.filter { $0.count > 1 }.map { point in
                    let p = project(point)
                    return (p.x, p.y, point[0], point[1])
                }
            }
        }

        func run(_ epsilon: Double) -> [[[[Double]]]] {
            var out: [[[[Double]]]] = []
            for polygon in projected {
                var rings: [[[Double]]] = []
                var lost = false
                for (index, ring) in polygon.enumerated() {
                    let simple = douglasPeucker(ring, epsilon)
                    guard simple.count >= 4 else {
                        if index == 0 { lost = true; break }
                        continue
                    }
                    rings.append(simple.map { [round5($0.lon), round5($0.lat)] })
                }
                if !lost, !rings.isEmpty { out.append(rings) }
            }
            return out
        }
        func total(_ p: [[[[Double]]]]) -> Int { p.reduce(0) { $0 + $1.reduce(0) { $0 + $1.count } } }

        let full = run(0)
        if total(full) <= maximumPoints { return full }
        var low = 0.0, high = 1e-3
        var best: [[[[Double]]]] = []
        for _ in 0..<40 {
            let mid = (low + high) / 2
            let attempt = run(mid)
            if attempt.isEmpty {
                high = mid
            } else if total(attempt) <= maximumPoints {
                best = attempt
                high = mid
            } else {
                low = mid
            }
        }
        return best
    }

    private static func round5(_ value: Double) -> Double { (value * 100_000).rounded() / 100_000 }

    private static func douglasPeucker(_ points: [Vertex], _ epsilon: Double) -> [Vertex] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (a, b) = stack.popLast() {
            let ax = points[a].x, ay = points[a].y, bx = points[b].x, by = points[b].y
            let dx = bx - ax, dy = by - ay
            let length = (dx * dx + dy * dy).squareRoot()
            var farthest = -1.0, index = -1
            for i in (a + 1)..<max(a + 1, b) {
                let px = points[i].x, py = points[i].y
                let d = length > 0
                    ? abs(dy * px - dx * py + bx * ay - by * ax) / length
                    : ((px - ax) * (px - ax) + (py - ay) * (py - ay)).squareRoot()
                if d > farthest { farthest = d; index = i }
            }
            if index >= 0, farthest > epsilon {
                keep[index] = true
                stack.append((a, index))
                stack.append((index, b))
            }
        }
        return zip(points, keep).filter(\.1).map(\.0)
    }
}
