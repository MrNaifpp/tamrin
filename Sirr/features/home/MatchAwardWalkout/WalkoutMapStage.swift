import SwiftUI

/// Where the walkout's map lands. A winner's hometown is a place: one point
/// on the map, however small. Awards from before players had one carry only a
/// region, and the map then closes in on that instead.
struct WalkoutPlace {
    /// What the camera comes to rest on, in the map's own units.
    let point: CGPoint
    /// Set large: the place's name, or the region's when that is all there is.
    let title: String
    /// Set small under the name: the region the place is in.
    let subtitle: String?
    /// Only when no place is known: the region is lit instead of a point.
    let region: SaudiRegionMap.Region?

    /// How far past the whole-country shot the camera goes. The outline is
    /// 166 points for the whole kingdom; much closer and its straight runs
    /// start to show.
    static let closestZoom: CGFloat = 3.5

    /// Nil when there is nowhere to land, and the walkout goes without a map.
    init?(for player: MatchAwardPlayer, on map: SaudiRegionMap = .shared) {
        if let hometown = player.hometown, !map.country.isEmpty {
            let spot = SaudiRegionMap.point(for: hometown)
            // A point well off the outline would send the camera out to sea.
            let reach = map.countryBounds.insetBy(dx: -map.countryBounds.width * 0.03,
                                                   dy: -map.countryBounds.height * 0.03)
            if reach.contains(spot) {
                let regionName = SaudiRegionMap.label(for: hometown.regionId ?? player.regionId)
                point = spot
                title = hometown.name
                if let regionName, Self.adds(regionName, to: hometown.name) {
                    subtitle = regionName
                } else {
                    subtitle = nil
                }
                region = nil
                return
            }
        }
        guard let region = map.region(player.regionId) else { return nil }
        point = CGPoint(x: region.bounds.midX, y: region.bounds.midY)
        title = region.label
        subtitle = nil
        self.region = region
    }

    /// «الرياض» under «الرياض», or «مكة المكرمة» under «مكة», says one name twice.
    private static func adds(_ regionName: String, to name: String) -> Bool {
        !name.contains(regionName) && !regionName.contains(name)
    }
}

/// The walkout's first stage. The country is drawn quietly, a hairline on the
/// dark, and the camera eases onto the one place the winner calls home: a
/// point of light, a ring that opens once as the camera arrives, his place's
/// name set large and its region small beneath.
struct WalkoutMapStage: View {
    let place: WalkoutPlace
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
        static let land = 0.045
        static let coast = 0.22
        static let hairline: CGFloat = 0.75
    }

    var body: some View {
        let appear = line.mapAppear(t)
        let zoom = line.mapZoom(t)
        let dissolve = line.mapDissolve(t)
        let canvas = CGSize(width: size.width, height: size.height * 0.6)
        let camera = shot(in: canvas, zoom: zoom)
        // The map comes up out of a blur, and leaves the way a lens loses
        // focus: a little larger, soft, then gone.
        let presence: Double = appear * (1 - dissolve)
        let scale: Double = (0.96 + 0.04 * appear) * (1 + 0.06 * dissolve)
        let softness: Double = 10 * (1 - appear) + 12 * dissolve
        ZStack {
            ZStack {
                outline(camera)
                if let region = place.region {
                    highlight(region, camera: camera, zoom: zoom)
                } else {
                    WalkoutPlaceMarker(presence: line.markAppear(t), ring: line.markRingProgress(t))
                        .position(x: canvas.width / 2 + (place.point.x - camera.center.x) * camera.scale,
                                  y: canvas.height / 2 + (place.point.y - camera.center.y) * camera.scale)
                }
            }
            // A map is geography, not reading order: in Arabic the shapes
            // were drawn mirrored, with the Red Sea on the right.
            .environment(\.layoutDirection, .leftToRight)
            .frame(width: canvas.width, height: canvas.height)
            .scaleEffect(CGFloat(scale))
            .blur(radius: CGFloat(softness))
            .opacity(presence)
            .offset(y: -size.height * 0.07)

            name(dissolve: dissolve)
            credit(presence: presence)
        }
        .allowsHitTesting(false)
    }

    // MARK: Camera

    /// From the whole country to the place. A lone place has no size to fit,
    /// so every village gets the same shot; a region is fitted, up to the
    /// same limit, so a small one is not blown up past what the outline holds.
    private func shot(in canvas: CGSize, zoom: Double) -> (center: CGPoint, scale: CGFloat) {
        let wide = SaudiRegionMap.camera(fitting: SaudiRegionMap.shared.countryBounds, in: canvas, fill: 0.88)
        var closeScale = wide.scale * WalkoutPlace.closestZoom
        if let region = place.region {
            closeScale = min(closeScale, SaudiRegionMap.camera(fitting: region.bounds, in: canvas, fill: 0.72).scale)
        }
        return SaudiRegionMap.camera(from: wide, to: (center: place.point, scale: closeScale),
                                     progress: CGFloat(zoom))
    }

    // MARK: Layers

    private func outline(_ camera: (center: CGPoint, scale: CGFloat)) -> some View {
        let country = MapRingsShape(rings: SaudiRegionMap.shared.country, center: camera.center, scale: camera.scale)
        return ZStack {
            country.fill(.white.opacity(Look.land))
            country.stroke(.white.opacity(Look.coast),
                           style: StrokeStyle(lineWidth: Look.hairline, lineJoin: .round))
        }
    }

    /// An award from before hometowns: its region, lit just enough to find.
    private func highlight(_ region: SaudiRegionMap.Region, camera: (center: CGPoint, scale: CGFloat),
                           zoom: Double) -> some View {
        let shape = MapRingsShape(rings: region.rings, center: camera.center, scale: camera.scale)
        return ZStack {
            shape.fill(.white.opacity(0.04 + 0.08 * zoom))
            shape.stroke(.white.opacity(0.12 + 0.22 * zoom),
                         style: StrokeStyle(lineWidth: Look.hairline, lineJoin: .round))
        }
    }

    private func name(dissolve: Double) -> some View {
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

    private func credit(presence: Double) -> some View {
        Text("© OpenStreetMap")
            .font(TamrinFont.font(size: 9, weight: .regular))
            .foregroundStyle(.white.opacity(0.25 * presence))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 16 + leadingInset).padding(.bottom, 40)
    }
}

/// The place itself: a small point of light, and one ring that opens as the
/// camera arrives. It keeps its size on screen however close the camera is.
private struct WalkoutPlaceMarker: View {
    /// 0…1 as the point comes up.
    let presence: Double
    /// 0…1 across the ring's one expansion; it is drawn only in between.
    let ring: Double

    var body: some View {
        ZStack {
            // The far bloom is the card's pale green: the same light the
            // card arrives with, seen first from a long way off.
            Circle().fill(MatchAwardStage.paleGreen)
                .frame(width: 64, height: 64)
                .blur(radius: 18)
                .opacity(0.22)
            Circle().fill(.white)
                .frame(width: 22, height: 22)
                .blur(radius: 7)
                .opacity(0.7)
            Circle().fill(.white)
                .frame(width: 7, height: 7)
            if ring > 0, ring < 1 {
                let open = 1 - pow(1 - ring, 3)
                let side = CGFloat(10 + 86 * open)
                Circle().strokeBorder(.white.opacity(0.6 * (1 - ring)), lineWidth: 1.25)
                    .frame(width: side, height: side)
            }
        }
        .scaleEffect(CGFloat(0.4 + 0.6 * presence))
        .opacity(presence)
        .accessibilityHidden(true)
    }
}
