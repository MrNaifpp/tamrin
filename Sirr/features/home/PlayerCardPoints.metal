//
//  The points a player card is made of, as the alpha of a mask.
//
//  A few points circle the middle, each on its own orbit; those come in from
//  Swift. Every other point belongs to a lattice that halves its pitch at
//  each level, so a level holds four times the points of the one before and
//  keeps every point the earlier levels had. Raising `level` therefore only
//  ever adds points between the ones already there, and by the last level
//  they are a pixel apart: a surface.
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Lattice levels 0...6; past the last one the points only close up.
#define kLevels 7.0
/// How many levels down a point's place is settled.
#define kDeep 9.0

static float hash12(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static float3 hash32(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yxz + 33.33);
    return fract((p3.xxy + p3.yzz) * p3.zyx);
}

/// Which of a cell's four children its point lies in.
static float2 chosen(float2 cell, float depth) {
    float quarter = floor(hash12(cell + depth * float2(37.17, 91.73) + 11.5) * 4.0);
    return float2(fmod(quarter, 2.0), floor(quarter * 0.5));
}

static float2 turned(float2 p, float angle) {
    float s = sin(angle), c = cos(angle);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

/// Distance to a rounded box's edge, negative inside it.
static float box(float2 p, float2 extent, float corner) {
    float2 d = abs(p) - extent + corner;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - corner;
}

/// One point: a disc, out of focus by `blur`, and fainter the more it is.
static float disc(float dist, float radius, float blur, float pixel) {
    float edge = pixel * 0.6;
    float soft = max(blur, edge);
    float focus = radius * radius / (radius * radius + 1.5 * blur * blur);
    return focus * saturate(radius / edge) * (1.0 - smoothstep(radius - soft, radius + soft, dist));
}

[[ stitchable ]] half4 playerCardPoints(float2 position, half4 color,
                                        float2 size, float2 centre,
                                        float4 grid,   // pixel, corner, cell, level
                                        float4 dots,   // radius, blur, wobble, twinkle
                                        float4 turn,   // angle, twist, twist radius, tilt
                                        float4 field,  // reach, feather, fill, time
                                        device const float *seeds, int seedCount) {
    float pixel = grid.x, corner = grid.y, cell = grid.z, level = grid.w;
    float radius = dots.x, blur = dots.y, wobble = dots.z, twinkle = dots.w;
    float angle = turn.x, twist = turn.y, twistRadius = turn.z, tilt = turn.w;
    float reach = field.x, feather = field.y, fill = field.z, time = field.w;
    float2 extent = size * 0.5;
    float seen = 0.0;

    // The first points: x, y, radius, blur and alpha for each.
    for (int i = 0; i + 4 < seedCount; i += 5) {
        float2 at = centre + float2(seeds[i], seeds[i + 1]);
        float r = seeds[i + 2];
        if (corner >= 0.0) { r = min(r, max(-box(at - extent, extent, corner), 0.0)); }
        float a = seeds[i + 4] * disc(distance(position, at), r, seeds[i + 3], pixel);
        seen += a * (1.0 - seen);
    }

    if (level > 0.0) {
        // The lattice lies on a disc seen at a tilt, turning, the middle a
        // little ahead of the rim. Undo all three to find this pixel's cell.
        float2 squash = float2(1.0, tilt);
        float2 flat = (position - centre) / squash;
        float spin = angle + twist / (1.0 + dot(flat, flat) / (twistRadius * twistRadius));
        float2 q = turned(flat, -spin);
        float depth = min(floor(level), kLevels - 1.0);
        float pitch = cell / exp2(depth);
        float2 home = floor(q / pitch);

        for (int oy = -1; oy <= 1; oy++) {
            for (int ox = -1; ox <= 1; ox++) {
                float2 here = home + float2(ox, oy);

                // The cell's point may be one it inherited: climb to the
                // level that point first appeared at.
                float2 first = here;
                float since = depth;
                for (int climb = 0; climb < 7 && since > 0.5; climb++) {
                    float2 parent = floor(first * 0.5);
                    float2 pick = chosen(parent, since - 1.0);
                    float2 which = first - parent * 2.0;
                    if (which.x != pick.x || which.y != pick.y) { break; }
                    first = parent;
                    since -= 1.0;
                }
                float3 chance = hash32(first + since * float2(53.1, 17.7) + 3.3);

                // Births are spread over the level so the count grows
                // evenly, by the same ratio in every moment of it.
                float born = since + log2(1.0 + 3.0 * chance.x) * 0.5;
                float grown = smoothstep(born, born + 0.5, level);
                if (grown <= 0.0) { continue; }

                // Its place is wherever its line of chosen children ends,
                // which no later level can move.
                float2 leaf = here;
                for (float d = depth; d < kDeep - 0.5; d += 1.0) { leaf = leaf * 2.0 + chosen(leaf, d); }
                float2 place = (leaf + 0.5) * (cell / exp2(kDeep));
                float phase = chance.z * 6.2832;
                place += wobble * float2(cos(time * (0.5 + chance.y * 0.6) + phase),
                                         sin(time * (0.4 + chance.x * 0.6) + phase * 1.7));

                float spun = angle + twist / (1.0 + dot(place, place) / (twistRadius * twistRadius));
                float2 at = centre + turned(place, spun) * squash;
                // Never wider than its own cell, or the cells beside this
                // pixel's would not be the only ones that could reach it.
                // The limit follows the level itself, not its whole steps,
                // so nothing changes size as a new step begins.
                float r = min(radius * mix(0.6, 1.4, chance.y), 0.95 * cell / exp2(level)) * grown
                    * (1.0 - smoothstep(reach - feather, reach, length(place)));
                if (corner >= 0.0) { r = min(r, max(-box(at - extent, extent, corner), 0.0)); }
                float shine = mix(1.0, 0.65 + 0.3 * sin(time + chance.x * 40.0), twinkle);
                float a = shine * disc(distance(position, at), r, chance.z < 0.34 ? blur : blur / 6.0, pixel);
                seen += a * (1.0 - seen);
            }
        }
    }

    // Too fine to draw one by one: what is left between them closes up.
    seen += fill * (1.0 - seen);
    return half4(half(seen));
}
