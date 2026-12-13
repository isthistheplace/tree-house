import CoreImage

/// GPU code for the adjustments, compiled when the app starts.
/// Colors arrive as linear Display P3; tonal work happens in gamma space.
enum Kernels {
    static let mask: CIColorKernel = load("toneMask")
    static let maskFit: CIColorKernel = load("maskFit")
    static let maskApply: CIColorKernel = load("maskApply")
    static let tone: CIColorKernel = load("toneAdjust")
    static let color: CIColorKernel = load("colorAdjust")
    static let finish: CIColorKernel = load("finishAdjust")
    static let rolloff: CIColorKernel = load("highlightRolloff")
    static let smoothSteps: CIColorKernel = load("smoothSteps")
    static let dither: CIColorKernel = load("ditherOutput")
    static let grade: CIColorKernel = load("gradeAdjust")
    static let local: CIColorKernel = load("localAdjust")
    static let blend: CIColorKernel = load("maskBlend")
    static let tint: CIColorKernel = load("maskTint")
    static let areaMask: CIColorKernel = load("areaMask")
    static let rangeMask: CIColorKernel = load("rangeMask")
    static let colorMask: CIColorKernel = load("colorMask")
    static let paintMask: CIColorKernel = load("paintMask")
    static let spreadMask: CIColorKernel = load("spreadMask")
    static let invertMask: CIColorKernel = load("invertMask")
    static let weigh: CIColorKernel = load("weighByMask")
    static let unweigh: CIColorKernel = load("unweigh")
    static let warp: CIKernel = load("frameWarp")
    static let sweep: CIKernel = load("sweepBlur")

    /// Each kernel is compiled by itself, together with the shared helpers. Core Image on
    /// macOS 27 can mix up kernels that were compiled from the same piece of source.
    private static func load<K: CIKernel>(_ name: String) -> K {
        guard let body = bodies.first(where: { $0.contains("float4 \(name)(") }) else { fatalError("Missing image kernel \(name)") }
        do {
            guard let k = try CIKernel.kernels(withMetalString: helpers + "\n[[ stitchable ]]" + body).first as? K else {
                fatalError("Image kernel \(name) has an unexpected kind")
            }
            return k
        } catch { fatalError("Could not compile image kernel \(name): \(error)") }
    }
    private static let bodies = kernels.components(separatedBy: "[[ stitchable ]]").dropFirst()

    private static let helpers = """
    #include <CoreImage/CoreImage.h>
    using namespace metal;
    static float3 enc(float3 c) { return sign(c) * pow(abs(c), float3(1.0 / 2.2)); }
    static float3 dec(float3 c) { return sign(c) * pow(abs(c), float3(2.2)); }
    static float3 srgbEnc(float3 c) {
        float3 a = abs(c);
        return sign(c) * select(1.055 * pow(a, float3(1.0 / 2.4)) - 0.055, a * 12.92, a <= 0.0031308);
    }
    static float3 srgbDec(float3 c) {
        float3 a = abs(c);
        return sign(c) * select(pow((a + 0.055) / 1.055, float3(2.4)), a / 12.92, a <= 0.04045);
    }
    static float luma(float3 c) { return dot(c, float3(0.2290, 0.6917, 0.0793)); }
    static float3 toHSV(float3 c) {
        float mx = max(c.r, max(c.g, c.b)), mn = min(c.r, min(c.g, c.b)), d = mx - mn;
        float h = 0.0;
        if (d > 1e-5) {
            if (mx == c.r) h = fmod((c.g - c.b) / d + 6.0, 6.0);
            else if (mx == c.g) h = (c.b - c.r) / d + 2.0;
            else h = (c.r - c.g) / d + 4.0;
        }
        return float3(h * 60.0, mx > 1e-5 ? d / mx : 0.0, mx);
    }
    static float3 fromHSV(float3 c) {
        float3 p = abs(fract(float3(c.x / 360.0) + float3(1.0, 2.0/3.0, 1.0/3.0)) * 6.0 - 3.0);
        return c.z * mix(float3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
    }
    // Approaches `most` gradually instead of stopping dead, so strong colors keep their shading.
    static float limited(float amount, float most) {
        if (amount <= 1.0) return amount;
        float room = max(most - 1.0, 1e-4);
        return 1.0 + room * (1.0 - exp(-(amount - 1.0) / room));
    }
    static float cell(int2 p, uint seed) {
        uint h = uint(p.x) * 374761393u + uint(p.y) * 668265263u + seed * 2246822519u;
        h = (h ^ (h >> 13)) * 1274126177u;
        h ^= h >> 16;
        h *= 2654435769u;
        h ^= h >> 15;
        return float(h & 0xffffffu) / 16777215.0 * 2.0 - 1.0;
    }
    static float noise(float2 p, uint seed) {
        float2 f = fract(p); int2 i = int2(floor(p));
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(cell(i, seed), cell(i + int2(1, 0), seed), f.x),
                   mix(cell(i + int2(0, 1), seed), cell(i + int2(1, 1), seed), f.x), f.y);
    }
    """

    private static let kernels = """
    [[ stitchable ]] float4 toneMask(coreimage::sample_t s) {
        float v = pow(clamp(luma(s.rgb), 0.0, 1.0), 1.0 / 2.2);
        return float4(v, v * v, 0.0, 1.0);
    }
    // Guided filter: from blurred v and v*v, fit "a * v + b" for each neighbourhood.
    // Flat areas get smoothed (a near 0) while strong edges are kept (a near 1).
    [[ stitchable ]] float4 maskFit(coreimage::sample_t s) {
        float a = max(s.g - s.r * s.r, 0.0);
        a = a / (a + 0.01);
        return float4(a, s.r * (1.0 - a), 0.0, 1.0);
    }
    [[ stitchable ]] float4 maskApply(coreimage::sample_t v, coreimage::sample_t fit) {
        float m = clamp(fit.r * v.r + fit.g, 0.0, 1.0);
        return float4(m, m, m, 1.0);
    }

    // light = contrast, highlights, shadows, clarity; ends = whites, blacks (all -1...1)
    [[ stitchable ]] float4 toneAdjust(coreimage::sample_t s, coreimage::sample_t maskS,
                                       float4 light, float2 ends) {
        float m = clamp(maskS.r, 0.0, 1.0);
        float wh = smoothstep(0.35, 1.0, m);
        float ws = 1.0 - smoothstep(0.0, 0.55, m);
        float3 c = s.rgb * exp2(light.y * wh + light.z * 2.0 * ws);

        // Clarity: push each pixel away from (or towards) its local average.
        float v = pow(max(luma(s.rgb), 0.0), 1.0 / 2.2);
        float detail = clamp((v + 0.05) / (m + 0.05), 0.5, 2.0);
        c *= pow(detail, light.w * 1.6);

        float3 g = enc(c);
        float3 x = clamp(g, 0.0, 1.0);
        float3 d = light.x * 0.9 * x * (1.0 - x) * (2.0 * x - 1.0);
        d += ends.x * 0.2 * x * x * x;
        float3 k = 1.0 - x;
        d += ends.y * 0.15 * k * k * k * k;
        return float4(dec(g + d), s.a);
    }

    // Brightening would clip channels one by one, turning bright areas into flat
    // patches of color. Instead, ease everything above mid-bright so that the
    // brightest possible value lands on 1, keeping the ratio between channels.
    [[ stitchable ]] float4 highlightRolloff(coreimage::sample_t s, float brightest) {
        const float knee = 0.5;
        float top = max(s.r, max(s.g, s.b));
        if (top <= knee || brightest <= 1.0) return s;
        float t = (top - knee) / (1.0 - knee), m = (brightest - knee) / (1.0 - knee);
        float eased = knee + (1.0 - knee) * t * (1.0 + t / (m * m)) / (1.0 + t);
        return float4(s.rgb * (eased / top), s.a);
    }

    // 8-bit photos store smooth gradients as visible steps. Where a pixel is within
    // about one step of its surroundings, use the smooth value; leave real detail alone.
    [[ stitchable ]] float4 smoothSteps(coreimage::sample_t s, coreimage::sample_t blurred) {
        float3 a = srgbEnc(s.rgb), b = srgbEnc(blurred.rgb), d = abs(a - b) * 255.0;
        float keep = smoothstep(0.75, 1.5, max(d.r, max(d.g, d.b)));
        return float4(srgbDec(mix(b, a, keep)), s.a);
    }

    // hA/hB hold the hue shifts of bands 0-3/4-7, and so on for saturation and luminance.
    [[ stitchable ]] float4 colorAdjust(coreimage::sample_t s, float vibrance, float saturation,
                                        float4 hA, float4 hB, float4 sA, float4 sB,
                                        float4 lA, float4 lB) {
        float3 g = clamp(enc(s.rgb), 0.0, 1.0);
        float3 hsv = toHSV(g);

        float centers[9] = {0, 30, 60, 120, 180, 240, 275, 315, 360};
        float hs[9] = {hA.x, hA.y, hA.z, hA.w, hB.x, hB.y, hB.z, hB.w, hA.x};
        float ss[9] = {sA.x, sA.y, sA.z, sA.w, sB.x, sB.y, sB.z, sB.w, sA.x};
        float ls[9] = {lA.x, lA.y, lA.z, lA.w, lB.x, lB.y, lB.z, lB.w, lA.x};
        float dh = 0.0, ds = 0.0, dl = 0.0;
        for (int i = 0; i < 8; i++) {
            if (hsv.x >= centers[i] && hsv.x < centers[i + 1]) {
                float t = smoothstep(0.0, 1.0, (hsv.x - centers[i]) / (centers[i + 1] - centers[i]));
                dh = mix(hs[i], hs[i + 1], t);
                ds = mix(ss[i], ss[i + 1], t);
                dl = mix(ls[i], ls[i + 1], t);
            }
        }
        // Greys and near-blacks have no reliable hue: boosting them only turns noise
        // into color blotches, so fade color changes out there.
        float depth = hsv.y * hsv.z;
        float chroma = smoothstep(0.02, 0.25, hsv.y) * smoothstep(0.01, 0.06, depth);
        if (dh != 0.0) {
            float3 turned = fromHSV(float3(fmod(hsv.x + dh * 30.0 * chroma + 360.0, 360.0), hsv.yz));
            float lt = luma(turned);
            g = lt > 1e-4 ? turned * (luma(g) / lt) : turned;
        }
        if (dl != 0.0) {
            float top = max(max(g.r, max(g.g, g.b)), 1e-4);
            g *= limited(exp2(dl * 0.6 * chroma), 1.0 / top);
        }
        float y = luma(g);
        // Vibrance favours muted colors and goes easier on skin tones.
        float skin = 1.0 - 0.5 * smoothstep(0.0, 1.0, 1.0 - min(abs(hsv.x - 25.0), 25.0) / 25.0);
        float vib = vibrance >= 0.0 ? vibrance * pow(1.0 - hsv.y, 1.5) * skin * smoothstep(0.0, 0.12, hsv.z)
                                    : vibrance * 0.8 * (1.0 - 0.5 * hsv.y);
        float amount = (1.0 + saturation) * (1.0 + vib) * max(1.0 + ds * chroma, 0.0);
        // How far this color can be pushed before a channel hits 0 or 1.
        float room = min((1.0 - y) / max(max(g.r, max(g.g, g.b)) - y, 1e-4),
                         y / max(y - min(g.r, min(g.g, g.b)), 1e-4));
        g = y + (g - y) * limited(amount, room);
        return float4(dec(clamp(g, 0.0, 1.0)), s.a);
    }

    // Color wheels. Each color holds a tint with no brightness of its own, plus a brightness change.
    // range = how far the tones overlap, balance between dark and bright.
    [[ stitchable ]] float4 gradeAdjust(coreimage::sample_t s, float4 shadows, float4 midtones, float4 highlights, float2 range) {
        float3 g = clamp(enc(s.rgb), 0.0, 1.0);
        float y = luma(g);
        float v = pow(clamp(y, 0.0, 1.0), exp2(-range.y));
        float reach = 0.25 + 0.45 * range.x;
        float ws = 1.0 - smoothstep(0.0, reach + 0.1, v);
        float wh = smoothstep(0.9 - reach, 1.0, v);
        float wm = (1.0 - ws) * (1.0 - wh);
        float4 c = shadows * ws + midtones * wm + highlights * wh;
        // Pure black stays black, so noise in the deepest shadows is not colored.
        g += c.rgb * smoothstep(0.0, 0.1, y);
        // Brightness bends the tones but leaves black and white where they are.
        float lift = c.w * 1.2 * y * (1.0 - y);
        g = lift < 0.0 ? g * (y + lift) / max(y, 1e-4) : g + lift;
        return float4(dec(clamp(g, 0.0, 1.0)), s.a);
    }

    // light = exposure in stops, saturation, temperature, tint (the last three -1...1)
    [[ stitchable ]] float4 localAdjust(coreimage::sample_t s, float4 light) {
        float3 c = s.rgb * exp2(light.x);
        c *= exp2(float3(0.5 * light.z + 0.2 * light.w, -0.35 * light.w, -0.6 * light.z + 0.2 * light.w));
        float brightest = exp2(max(light.x, 0.0) + 0.6 * abs(light.z) + 0.35 * abs(light.w));
        float top = max(c.r, max(c.g, c.b));
        const float knee = 0.5;
        if (top > knee && brightest > 1.001) {
            float t = (top - knee) / (1.0 - knee), m = (brightest - knee) / (1.0 - knee);
            c *= (knee + (1.0 - knee) * t * (1.0 + t / (m * m)) / (1.0 + t)) / top;
        }
        if (light.y != 0.0) {
            float3 g = enc(max(c, 0.0));
            float y = luma(g);
            float room = min((1.0 - y) / max(max(g.r, max(g.g, g.b)) - y, 1e-4),
                             y / max(y - min(g.r, min(g.g, g.b)), 1e-4));
            c = dec(clamp(y + (g - y) * limited(1.0 + light.y, max(room, 1.0)), 0.0, 1.0));
        }
        return float4(c, s.a);
    }

    [[ stitchable ]] float4 maskBlend(coreimage::sample_t under, coreimage::sample_t over, coreimage::sample_t m) {
        return mix(under, over, clamp(m.r, 0.0, 1.0));
    }
    // Shows where a mask applies, in a color that rarely appears in photos.
    [[ stitchable ]] float4 maskTint(coreimage::sample_t s, coreimage::sample_t m) {
        return float4(dec(mix(clamp(enc(s.rgb), 0.0, 1.0), float3(0.93, 0.2, 0.28), 0.55 * clamp(m.r, 0.0, 1.0))), s.a);
    }

    // place = centre, then cos and sin of the angle; shape = half width, half height, feather
    // kind: 0 ellipse, 1 gradient, 2 band
    [[ stitchable ]] float4 areaMask(float4 place, float3 shape, float kind, coreimage::destination dest) {
        float2 p = dest.coord() - place.xy;
        p.y = -p.y; // down is positive, as on screen
        p = float2(p.x * place.z + p.y * place.w, p.y * place.z - p.x * place.w);
        float m;
        if (kind < 0.5) m = 1.0 - smoothstep(1.0 - shape.z, 1.0, length(p / shape.xy));
        else if (kind < 1.5) m = 1.0 - smoothstep(-1.0, 1.0, p.y / shape.y);
        else m = 1.0 - smoothstep(1.0, 1.0 + 3.0 * shape.z, abs(p.y) / shape.y);
        return float4(m, m, m, 1.0);
    }
    [[ stitchable ]] float4 rangeMask(coreimage::sample_t s, float low, float high, float soft) {
        float v = pow(clamp(luma(s.rgb), 0.0, 1.0), 1.0 / 2.2);
        float m = (low <= 0.0 ? 1.0 : smoothstep(low - soft, low, v)) * (high >= 1.0 ? 1.0 : 1.0 - smoothstep(high, high + soft, v));
        return float4(m, m, m, 1.0);
    }
    [[ stitchable ]] float4 colorMask(coreimage::sample_t s, float3 picked, float tolerance) {
        float3 g = clamp(enc(s.rgb), 0.0, 1.0);
        float a = luma(g), b = luma(picked);
        // Compare color apart from brightness, with a light touch of brightness as well.
        float3 d = (g - a) / (a + 0.12) - (picked - b) / (b + 0.12);
        float away = length(float4(d, (a - b) * 0.5));
        float reach = 0.04 + tolerance * 0.9;
        float m = 1.0 - smoothstep(reach * 0.4, reach, away);
        return float4(m, m, m, 1.0);
    }
    [[ stitchable ]] float4 paintMask(coreimage::sample_t m, coreimage::sample_t paint) {
        float v = clamp(m.r * paint.g + paint.r, 0.0, 1.0);
        return float4(v, v, v, 1.0);
    }
    [[ stitchable ]] float4 spreadMask(coreimage::sample_t m) { return float4(m.rrr, 1.0); }
    [[ stitchable ]] float4 invertMask(coreimage::sample_t m) {
        float v = 1.0 - m.r;
        return float4(v, v, v, 1.0);
    }

    // Blurring only the background: leave the subject out first, then fill in what it covered.
    [[ stitchable ]] float4 weighByMask(coreimage::sample_t s, coreimage::sample_t subject) {
        float w = 1.0 - clamp(subject.r, 0.0, 1.0);
        return float4(s.rgb * w, w);
    }
    [[ stitchable ]] float4 unweigh(coreimage::sample_t blurred, coreimage::sample_t s) {
        // Deep inside the subject nothing is known about the background; it is covered anyway.
        float known = smoothstep(0.0, 0.02, blurred.a);
        return float4(mix(s.rgb, blurred.rgb / max(blurred.a, 1e-4), known), 1.0);
    }

    // Tilts, bends and corner crops in one step, so the photo is resampled only once.
    // Must match GeometryMap. sizes = frame and output; turn = cos, sin, scale;
    // bend = perspective, bulge, swirl; h0...h2 map the output onto the frame.
    [[ stitchable ]] float4 frameWarp(coreimage::sampler src, float4 sizes, float4 turn, float4 bend, float swirlRadius,
                                      float3 h0, float3 h1, float3 h2, coreimage::destination dest) {
        float3 o = float3(dest.coord() / sizes.zw, 1.0);
        o.y = 1.0 - o.y;
        float3 f = float3(dot(h0, o), dot(h1, o), dot(h2, o));
        float2 h = sizes.xy * 0.5;
        float unit = length(h);
        float2 p = (f.xy / f.z * 2.0 - 1.0) * h / unit;
        p = float2(p.x * turn.x + p.y * turn.y, p.y * turn.x - p.x * turn.y) * turn.zw;
        p /= max(1.0 + dot(p, bend.xy), 0.05);
        p *= (1.0 + bend.z * dot(p, p)) / (1.0 + bend.z);
        float r = length(p) / swirlRadius;
        if (bend.w != 0.0 && r < 1.0) {
            float a = bend.w * (1.0 - r * r) * (1.0 - r * r);
            p = float2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a));
        }
        float2 q = p * unit + h;
        q.y = sizes.y - q.y;
        return src.sample(src.transform(q));
    }

    // Spin and zoom blur: averages along an arc or a line through the centre.
    // Run twice, the second time with a much shorter path, so that no single samples show.
    [[ stitchable ]] float4 sweepBlur(coreimage::sampler src, float2 centre, float angle, float stretch, coreimage::destination dest) {
        float2 p = dest.coord() - centre;
        float4 sum = float4(0.0);
        const int count = 24;
        for (int i = 0; i < count; i++) {
            float t = (float(i) + 0.5) / float(count) - 0.5;
            float a = angle * t, k = exp(stretch * t);
            float2 q = float2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a)) * k;
            sum += src.sample(src.transform(q + centre));
        }
        return sum / float(count);
    }

    // size = output size in pixels, scale = output pixels per full-size pixel
    // grain = amount, grain width in full-size pixels, roughness
    [[ stitchable ]] float4 finishAdjust(coreimage::sample_t s, float2 size, float scale,
                                         float vignette, float3 grain, coreimage::destination dest) {
        float2 pos = dest.coord();
        float2 q = (pos / size - 0.5) * 2.0;
        float edge = smoothstep(0.3, 1.0, length(q) / 1.41421356);
        float3 g = enc(s.rgb * exp2(vignette * 2.5 * edge));
        if (grain.x > 0.0) {
            float2 p = pos / scale / grain.y;
            float n = noise(p, 1u) + noise(p * 0.5 + 17.3, 2u) * 0.5;
            float fine = noise(p * 2.1 + 5.7, 3u) + noise(p * 0.27 + 3.1, 4u) * 0.7;
            n = mix(n, n * 0.6 + fine, grain.z);
            // A zoomed-out pixel averages several grains, as it would in the final file.
            float visible = min(1.0, grain.y * scale);
            float v = clamp(luma(g), 0.0, 1.0);
            g += n * visible * grain.x * 0.16 * (0.25 + 3.0 * v * (1.0 - v));
        }
        return float4(dec(clamp(g, 0.0, 1.0)), s.a);
    }

    // Rounding to 8 or 10 bits turns soft gradients into bands. Adding less than one
    // step of noise first makes the rounding average out to the true color.
    [[ stitchable ]] float4 ditherOutput(coreimage::sample_t s, float steps, coreimage::destination dest) {
        int2 p = int2(floor(dest.coord()));
        float3 n = 0.5 * float3(cell(p, 11u) + cell(p, 12u), cell(p, 13u) + cell(p, 14u), cell(p, 15u) + cell(p, 16u));
        float3 g = clamp(srgbEnc(s.rgb), 0.0, 1.0);
        // Pure black and pure white stay pure.
        float3 room = min(min(g, 1.0 - g) * steps, 1.0);
        return float4(srgbDec(g + n * room / steps), s.a);
    }
    """
}
