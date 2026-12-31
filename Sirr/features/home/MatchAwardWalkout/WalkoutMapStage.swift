import SwiftUI

/// Where the walkout's map lands: an area drawn as a shape of its own, never
/// a point. His place's real border is lit when it was found (the village's
/// own outline, or the governorate it is in), else the region it falls in,
/// and the camera closes in until it fills the shot.
struct WalkoutPlace {
    /// What the camera comes to rest on, in the map's own units.
    let point: CGPoint
    /// Set large: the place's name, or the region's when that is all there is.
    let title: String
    /// Set small under the name: the region the place is in.
    let subtitle: String?
    /// The area that is lit and that the camera fits, in the map's units.
    let rings: [[CGPoint]]
    let bounds: CGRect
    /// `rings` is his place's own border, fitted whatever its size: a
    /// village of a few houses fills the shot like a governorate does.
    let isBorder: Bool

    /// How far past the whole-country shot the camera may go for a region,
    /// whose outline is too coarse to be blown up further. A border has no
    /// such limit.
    static let closestZoom: CGFloat = 6

    /// Nil when there is nowhere to land, and the walkout goes without a map.
    init?(for player: MatchAwardPlayer, on map: SaudiRegionMap = .shared) {
        if let hometown = player.hometown, !map.country.isEmpty,
           let area = map.region(hometown.regionId ?? player.regionId) {
            let regionName = area.label
            title = hometown.name
            subtitle = Self.adds(regionName, to: hometown.name) ? regionName : nil
            if let border = hometown.boundary,
               border.belongs(toLatitude: hometown.latitude, longitude: hometown.longitude),
               let shape = Self.project(border) {
                rings = shape.rings; bounds = shape.bounds; isBorder = true
            } else {
                rings = area.rings; bounds = area.bounds; isBorder = false
            }
            point = CGPoint(x: bounds.midX, y: bounds.midY)
            return
        }
        guard let region = map.region(player.regionId) else { return nil }
        rings = region.rings; bounds = region.bounds; isBorder = false
        point = CGPoint(x: region.bounds.midX, y: region.bounds.midY)
        title = region.label
        subtitle = nil
    }

    /// A border through the map's one projection, so it sits exactly where
    /// the country's outline says it is.
    private static func project(_ border: HometownBoundary) -> (rings: [[CGPoint]], bounds: CGRect)? {
        let rings = border.polygons.joined().map { ring in
            ring.compactMap { $0.count > 1 ? SaudiRegionMap.project(longitude: $0[0], latitude: $0[1]) : nil }
        }.filter { $0.count > 2 }
        guard let first = rings.first?.first else { return nil }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in rings.joined() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        guard maxX > minX, maxY > minY else { return nil }
        return (rings, CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY))
    }

    /// «الرياض» under «الرياض», or «مكة المكرمة» under «مكة», says one name twice.
    private static func adds(_ regionName: String, to name: String) -> Bool {
        !name.contains(regionName) && !regionName.contains(name)
    }
}

/// The walkout's first stage. Everything is filled, nothing is outlined: the
/// country a faint shape on the dark, his area a brighter one inside it, and
/// the camera closing in until that area fills the shot, his place's name set
/// large and its region small beneath.
///
/// The page where he says where he is from plays the same shot, so he sees
/// what he is choosing for. With no place yet it is the country alone.
struct WalkoutMapStage: View {
    let place: WalkoutPlace?
    let t: Double
    let line: WalkoutTimeline
    let size: CGSize
    /// What the words keep clear of at the sides: the camera on iPhone Duo's
    /// cover screen.
    var sideClearance: CGFloat = 0
    /// The safe area on the credit's side.
    var leadingInset: CGFloat = 0

    /// How loud the drawing is, all of it white on the ground. Low on
    /// purpose: the map is where he is from, not what the scene is about.
    private enum Look {
        static let land = 0.06
        /// With nothing lit on it, the country is all there is to see.
        static let landAlone = 0.14
        static let areaClose = 0.28
        /// Past the closest a region shot ever went, the country's coarse
        /// outline would show its corners next to a fine border, so it fades
        /// out between these two zooms (times the whole-country shot).
        static let landFadeStart: CGFloat = 6
        static let landFadeEnd: CGFloat = 24
    }

    var body: some View {
        let appear = line.mapAppear(t)
        let zoom = line.mapZoom(t)
        let dissolve = line.mapDissolve(t)
        let canvas = CGSize(width: size.width, height: size.height * 0.6)
        let camera = shot(in: canvas, zoom: zoom)
        let land = landPresence(camera.scale / wideShot(in: canvas).scale)
        // The map is there as it is from its first frame, and leaves the way
        // a lens loses focus: a little larger, soft, then gone.
        let presence: Double = appear * (1 - dissolve)
        let scale: Double = 1 + 0.06 * dissolve
        let softness: Double = 12 * dissolve
        ZStack {
            ZStack {
                if land > 0 { outline(camera, presence: land) }
                if let place { highlight(place.rings, camera: camera) }
            }
            // A map is geography, not reading order: in Arabic the shapes
            // were drawn mirrored, with the Red Sea on the right.
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: canvas.width, height: canvas.height)
            .scaleEffect(CGFloat(scale))
            .blur(radius: CGFloat(softness))
            .opacity(presence)
            .offset(y: -size.height * 0.07)

            if let place { name(of: place, dissolve: dissolve) }
        }
        .allowsHitTesting(false)
    }

    // MARK: Camera

    private func wideShot(in canvas: CGSize) -> (center: CGPoint, scale: CGFloat) {
        SaudiRegionMap.camera(fitting: SaudiRegionMap.shared.countryBounds, in: canvas, fill: 0.88)
    }

    /// From the whole country to the place. His place's border is fitted
    /// whatever its size, to about two thirds of the shot. A region is
    /// fitted up to `closestZoom`, so a small one is not blown up past what
    /// its outline holds.
    private func shot(in canvas: CGSize, zoom: Double) -> (center: CGPoint, scale: CGFloat) {
        let wide = wideShot(in: canvas)
        guard let place else { return wide }
        if place.isBorder {
            let close = SaudiRegionMap.camera(fitting: place.bounds, in: canvas, fill: 0.66)
            return Self.travel(from: wide, to: close, progress: CGFloat(zoom))
        }
        let closeScale = min(wide.scale * WalkoutPlace.closestZoom,
                             SaudiRegionMap.camera(fitting: place.bounds, in: canvas, fill: 0.78).scale)
        return SaudiRegionMap.camera(from: wide, to: (center: place.point, scale: closeScale),
                                     progress: CGFloat(zoom))
    }

    /// The shot part of the way in when the zoom is large (a village can be
    /// a thousand times the country shot). The scale grows by the same
    /// factor every step, so the dive reads evenly instead of the country
    /// flying away in the first frames; the place travels to the middle in a
    /// straight line on screen at an even pace.
    private static func travel(from wide: (center: CGPoint, scale: CGFloat), to close: (center: CGPoint, scale: CGFloat),
                               progress: CGFloat) -> (center: CGPoint, scale: CGFloat) {
        guard wide.scale > 0, close.scale > 0 else { return wide }
        let scale = wide.scale * pow(close.scale / wide.scale, progress)
        let dx = (close.center.x - wide.center.x) * wide.scale * (1 - progress)
        let dy = (close.center.y - wide.center.y) * wide.scale * (1 - progress)
        return (CGPoint(x: close.center.x - dx / scale, y: close.center.y - dy / scale), scale)
    }

    /// 1 up to `landFadeStart` times the country shot, 0 from `landFadeEnd`.
    private func landPresence(_ zoom: CGFloat) -> Double {
        guard zoom > Look.landFadeStart else { return 1 }
        let progress = log(zoom / Look.landFadeStart) / log(Look.landFadeEnd / Look.landFadeStart)
        return Double(max(0, 1 - progress))
    }

    // MARK: Layers

    private func outline(_ camera: (center: CGPoint, scale: CGFloat), presence: Double) -> some View {
        let country = MapRingsShape(rings: SaudiRegionMap.shared.country, center: camera.center, scale: camera.scale)
        return country.fill(.white.opacity((place == nil ? Look.landAlone : Look.land) * presence))
    }

    /// His area, filled as it is from the first frame to the last: no
    /// glow, no line around it. Even-odd, so a hole in a governorate stays
    /// a hole.
    private func highlight(_ rings: [[CGPoint]], camera: (center: CGPoint, scale: CGFloat)) -> some View {
        MapRingsShape(rings: rings, center: camera.center, scale: camera.scale)
            .fill(.white.opacity(Look.areaClose), style: FillStyle(eoFill: true))
    }

    private func name(of place: WalkoutPlace, dissolve: Double) -> some View {
        let arrive = line.labelAppear(t)
        let away = CGFloat(1 - arrive)
        return VStack(spacing: 6) {
            Text(place.title)
                .font(TamrinFont.font(size: min(56, size.width * 0.14), weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.5)
            if let subtitle = place.subtitle {
                Text(subtitle)
                    .font(TamrinFont.font(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, 24 + sideClearance)
        .offset(y: size.height * 0.29 + 14 * away)
        .blur(radius: 6 * away)
        .opacity(arrive * (1 - dissolve))
        .environment(\.layoutDirection, .tamrin)
    }

}
