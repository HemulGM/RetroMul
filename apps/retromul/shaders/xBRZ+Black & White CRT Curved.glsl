/*
 * BlackBoxEmu xBRZ-derived shader notice.
 *
 * This file contains a modified/ported xBRZ-Freescale implementation derived
 * from the libretro GLSL xBRZ shader. Upstream attribution and license terms
 * are preserved in LICENSES/SHADERS_XBRZ_NOTICE.txt, LICENSES/GPL-3.0.txt,
 * and LICENSES/MIT_HYLLIAN_XBR.txt. BlackBoxEmu-specific modifications are
 * for this project's GLSL interface and visual controls.
 *
 * Upstream reference:
 * https://github.com/libretro/glsl-shaders/blob/master/xbrz/shaders/xbrz-freescale.glsl
 */
// Combined shader: xBRZ freescale + Black & White CRT Curved
// Preserves all settings from both shaders.

uniform sampler2D u_texture;
uniform vec2 u_texelSize;

// CRT settings
uniform float u_curvature;
uniform float u_scanlines;
uniform float u_strength;       // Black & White strength

// xBRZ settings
uniform float u_tolerance;      // Color tolerance
uniform float u_blend_strength; // xBRZ blend strength

// #pragma parameter u_curvature "Curvature" 0.028 0.00 0.060 0.002
// #pragma parameter u_scanlines "Scanlines" 0.08 0.00 0.18 0.01
// #pragma parameter u_strength "Black & White Strength" 1.00 0.00 1.00 0.01
// #pragma parameter u_tolerance "Color Tolerance" 0.12 0.00 0.50 0.01
// #pragma parameter u_blend_strength "xBRZ Blend Strength" 1.00 0.00 1.00 0.05

varying vec2 v_texcoord;

#define BLEND_NONE 0
#define BLEND_NORMAL 1
#define BLEND_DOMINANT 2
#define LUMINANCE_WEIGHT 1.0
#define STEEP_DIRECTION_THRESHOLD 2.2
#define DOMINANT_DIRECTION_THRESHOLD 3.6

const vec2 u_scale = vec2(10.0, 10.0);

// sRGB <-> Linear
vec3 toLinear(vec3 c) {
    return pow(c, vec3(2.2));
}
vec3 toSRGB(vec3 c) {
    return pow(c, vec3(1.0 / 2.2));
}

float DistYCbCr(vec3 pixA, vec3 pixB) {
    const vec3 w = vec3(0.2627, 0.6780, 0.0593);
    const float scaleB = 0.5 / (1.0 - w.b);
    const float scaleR = 0.5 / (1.0 - w.r);
    vec3 diff = pixA - pixB;
    float Y = dot(diff, w);
    float Cb = scaleB * (diff.b - Y);
    float Cr = scaleR * (diff.r - Y);
    return sqrt(((LUMINANCE_WEIGHT * Y) * (LUMINANCE_WEIGHT * Y)) + (Cb * Cb) + (Cr * Cr));
}

bool IsPixEqual(vec3 pixA, vec3 pixB, float tolerance) {
    return (DistYCbCr(pixA, pixB) < tolerance);
}

float get_left_ratio(vec2 center, vec2 origin, vec2 direction, vec2 scale_) {
    vec2 P0 = center - origin;
    vec2 proj = direction * (dot(P0, direction) / dot(direction, direction));
    vec2 distv = P0 - proj;
    vec2 orth = vec2(-direction.y, direction.x);
    float side = sign(dot(P0, orth));
    float v = side * length(distv * scale_);
    return smoothstep(-0.70710678, 0.70710678, v);
}

#define eq(a, b)  (a == b)
#define neq(a, b) (a != b)

vec3 P(float x, float y, vec2 baseCoord) {
    vec3 col = texture2D(
        u_texture,
        clamp(baseCoord + vec2(x, y) * u_texelSize, 0.0, 1.0)
    ).rgb;
    return toLinear(col);
}

void main() {
    // --- CRT curvature ---
    vec2 p = v_texcoord * 2.0 - 1.0;
    float r2 = dot(p, p);
    vec2 uv = v_texcoord + p * (u_curvature * r2);

    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    // --- xBRZ blending using curved coordinates ---
    float tol = (u_tolerance > 0.0) ? u_tolerance : (30.0 / 255.0);
    float strength = (u_blend_strength >= 0.0) ? u_blend_strength : 1.0;

    vec2 textureSize = 1.0 / u_texelSize;
    vec2 pos = fract(uv * textureSize) - vec2(0.5);
    vec2 coord = uv - pos * u_texelSize;

    vec3 A = P(-1.0, -1.0, coord);
    vec3 B = P( 0.0, -1.0, coord);
    vec3 C = P( 1.0, -1.0, coord);
    vec3 D = P(-1.0,  0.0, coord);
    vec3 E = P( 0.0,  0.0, coord);
    vec3 F = P( 1.0,  0.0, coord);
    vec3 G = P(-1.0,  1.0, coord);
    vec3 H = P( 0.0,  1.0, coord);
    vec3 I = P( 1.0,  1.0, coord);

    ivec4 blendResult = ivec4(BLEND_NONE);

    // Angle Z
    if (!((eq(E, F) && eq(H, I)) || (eq(E, H) && eq(F, I)))) {
        float dist_H_F = DistYCbCr(G, E) + DistYCbCr(E, C) + DistYCbCr(P(0.0, 2.0, coord), I) + DistYCbCr(I, P(2.0, 0.0, coord)) + (4.0 * DistYCbCr(H, F));
        float dist_E_I = DistYCbCr(D, H) + DistYCbCr(H, P(1.0, 2.0, coord)) + DistYCbCr(B, F) + DistYCbCr(F, P(2.0, 1.0, coord)) + (4.0 * DistYCbCr(E, I));
        bool dominantGradient = (DOMINANT_DIRECTION_THRESHOLD * dist_H_F) < dist_E_I;
        blendResult.z = ((dist_H_F < dist_E_I) && neq(E, F) && neq(E, H)) ? ((dominantGradient) ? BLEND_DOMINANT : BLEND_NORMAL) : BLEND_NONE;
    }

    // Angle W
    if (!((eq(D, E) && eq(G, H)) || (eq(D, G) && eq(E, H)))) {
        float dist_G_E = DistYCbCr(P(-2.0, 1.0, coord), D) + DistYCbCr(D, B) + DistYCbCr(P(-1.0, 2.0, coord), H) + DistYCbCr(H, F) + (4.0 * DistYCbCr(G, E));
        float dist_D_H = DistYCbCr(P(-2.0, 0.0, coord), G) + DistYCbCr(G, P(0.0, 2.0, coord)) + DistYCbCr(A, E) + DistYCbCr(E, I) + (4.0 * DistYCbCr(D, H));
        bool dominantGradient = (DOMINANT_DIRECTION_THRESHOLD * dist_D_H) < dist_G_E;
        blendResult.w = ((dist_G_E > dist_D_H) && neq(E, D) && neq(E, H)) ? ((dominantGradient) ? BLEND_DOMINANT : BLEND_NORMAL) : BLEND_NONE;
    }

    // Angle Y
    if (!((eq(B, C) && eq(E, F)) || (eq(B, E) && eq(C, F)))) {
        float dist_E_C = DistYCbCr(D, B) + DistYCbCr(B, P(1.0, -2.0, coord)) + DistYCbCr(H, F) + DistYCbCr(F, P(2.0, -1.0, coord)) + (4.0 * DistYCbCr(E, C));
        float dist_B_F = DistYCbCr(A, E) + DistYCbCr(E, I) + DistYCbCr(P(0.0, -2.0, coord), C) + DistYCbCr(C, P(2.0, 0.0, coord)) + (4.0 * DistYCbCr(B, F));
        bool dominantGradient = (DOMINANT_DIRECTION_THRESHOLD * dist_B_F) < dist_E_C;
        blendResult.y = ((dist_E_C > dist_B_F) && neq(E, B) && neq(E, F)) ? ((dominantGradient) ? BLEND_DOMINANT : BLEND_NORMAL) : BLEND_NONE;
    }

    // Angle X
    if (!((eq(A, B) && eq(D, E)) || (eq(A, D) && eq(B, E)))) {
        float dist_D_B = DistYCbCr(P(-2.0, 0.0, coord), A) + DistYCbCr(A, P(0.0, -2.0, coord)) + DistYCbCr(G, E) + DistYCbCr(E, C) + (4.0 * DistYCbCr(D, B));
        float dist_A_E = DistYCbCr(P(-2.0, -1.0, coord), D) + DistYCbCr(D, H) + DistYCbCr(P(-1.0, -2.0, coord), B) + DistYCbCr(B, F) + (4.0 * DistYCbCr(A, E));
        bool dominantGradient = (DOMINANT_DIRECTION_THRESHOLD * dist_D_B) < dist_A_E;
        blendResult.x = ((dist_D_B < dist_A_E) && neq(E, D) && neq(E, B)) ? ((dominantGradient) ? BLEND_DOMINANT : BLEND_NORMAL) : BLEND_NONE;
    }

    vec3 res = E;

    // Blend Z
    if (blendResult.z != BLEND_NONE) {
        float dist_F_G = DistYCbCr(F, G);
        float dist_H_C = DistYCbCr(H, C);
        bool doLineBlend = (blendResult.z == BLEND_DOMINANT ||
                    !((blendResult.y != BLEND_NONE && !IsPixEqual(E, G, tol)) || (blendResult.w != BLEND_NONE && !IsPixEqual(E, C, tol)) ||
                      (IsPixEqual(G, H, tol) && IsPixEqual(H, I, tol) && IsPixEqual(I, F, tol) && IsPixEqual(F, C, tol) && !IsPixEqual(E, I, tol))));

        vec2 origin = vec2(0.0, 0.70710678);
        vec2 direction = vec2(1.0, -1.0);
        if (doLineBlend) {
            bool haveShallowLine = (STEEP_DIRECTION_THRESHOLD * dist_F_G <= dist_H_C) && neq(E, G) && neq(D, G);
            bool haveSteepLine   = (STEEP_DIRECTION_THRESHOLD * dist_H_C <= dist_F_G) && neq(E, C) && neq(B, C);
            origin = haveShallowLine ? vec2(0.0, 0.25) : vec2(0.0, 0.5);
            direction.x += haveShallowLine ? 1.0 : 0.0;
            direction.y -= haveSteepLine   ? 1.0 : 0.0;
        }

        vec3 blendPix = mix(H, F, step(DistYCbCr(E, F), DistYCbCr(E, H)));
        res = mix(res, blendPix, get_left_ratio(pos, origin, direction, u_scale));
    }

    // Blend W
    if (blendResult.w != BLEND_NONE) {
        float dist_H_A = DistYCbCr(H, A);
        float dist_D_I = DistYCbCr(D, I);
        bool doLineBlend = (blendResult.w == BLEND_DOMINANT ||
                    !((blendResult.z != BLEND_NONE && !IsPixEqual(E, A, tol)) || (blendResult.x != BLEND_NONE && !IsPixEqual(E, I, tol)) ||
                      (IsPixEqual(A, D, tol) && IsPixEqual(D, G, tol) && IsPixEqual(G, H, tol) && IsPixEqual(H, I, tol) && !IsPixEqual(E, G, tol))));

        vec2 origin = vec2(-0.70710678, 0.0);
        vec2 direction = vec2(1.0, 1.0);
        if (doLineBlend) {
            bool haveShallowLine = (STEEP_DIRECTION_THRESHOLD * dist_H_A <= dist_D_I) && neq(E, A) && neq(B, A);
            bool haveSteepLine   = (STEEP_DIRECTION_THRESHOLD * dist_D_I <= dist_H_A) && neq(E, I) && neq(F, I);
            origin = haveShallowLine ? vec2(-0.25, 0.0) : vec2(-0.5, 0.0);
            direction.y += haveShallowLine ? 1.0 : 0.0;
            direction.x += haveSteepLine   ? 1.0 : 0.0;
        }

        vec3 blendPix = mix(H, D, step(DistYCbCr(E, D), DistYCbCr(E, H)));
        res = mix(res, blendPix, get_left_ratio(pos, origin, direction, u_scale));
    }

    // Blend Y
    if (blendResult.y != BLEND_NONE) {
        float dist_B_I = DistYCbCr(B, I);
        float dist_F_A = DistYCbCr(F, A);
        bool doLineBlend = (blendResult.y == BLEND_DOMINANT ||
                    !((blendResult.x != BLEND_NONE && !IsPixEqual(E, I, tol)) || (blendResult.z != BLEND_NONE && !IsPixEqual(E, A, tol)) ||
                      (IsPixEqual(I, F, tol) && IsPixEqual(F, C, tol) && IsPixEqual(C, B, tol) && IsPixEqual(B, A, tol) && !IsPixEqual(E, C, tol))));

        vec2 origin = vec2(0.70710678, 0.0);
        vec2 direction = vec2(-1.0, -1.0);
        if (doLineBlend) {
            bool haveShallowLine = (STEEP_DIRECTION_THRESHOLD * dist_B_I <= dist_F_A) && neq(E, I) && neq(H, I);
            bool haveSteepLine   = (STEEP_DIRECTION_THRESHOLD * dist_F_A <= dist_B_I) && neq(E, A) && neq(D, A);
            origin = haveShallowLine ? vec2(0.25, 0.0) : vec2(0.5, 0.0);
            direction.y -= haveShallowLine ? 1.0 : 0.0;
            direction.x -= haveSteepLine   ? 1.0 : 0.0;
        }

        vec3 blendPix = mix(F, B, step(DistYCbCr(E, B), DistYCbCr(E, F)));
        res = mix(res, blendPix, get_left_ratio(pos, origin, direction, u_scale));
    }

    // Blend X
    if (blendResult.x != BLEND_NONE) {
        float dist_D_C = DistYCbCr(D, C);
        float dist_B_G = DistYCbCr(B, G);
        bool doLineBlend = (blendResult.x == BLEND_DOMINANT ||
                    !((blendResult.w != BLEND_NONE && !IsPixEqual(E, C, tol)) || (blendResult.y != BLEND_NONE && !IsPixEqual(E, G, tol)) ||
                      (IsPixEqual(C, B, tol) && IsPixEqual(B, A, tol) && IsPixEqual(A, D, tol) && IsPixEqual(D, G, tol) && !IsPixEqual(E, A, tol))));

        vec2 origin = vec2(0.0, -0.70710678);
        vec2 direction = vec2(-1.0, 1.0);
        if (doLineBlend) {
            bool haveShallowLine = (STEEP_DIRECTION_THRESHOLD * dist_D_C <= dist_B_G) && neq(E, C) && neq(F, C);
            bool haveSteepLine   = (STEEP_DIRECTION_THRESHOLD * dist_B_G <= dist_D_C) && neq(E, G) && neq(H, G);
            origin = haveShallowLine ? vec2(0.0, -0.25) : vec2(0.0, -0.5);
            direction.x -= haveShallowLine ? 1.0 : 0.0;
            direction.y += haveSteepLine   ? 1.0 : 0.0;
        }

        vec3 blendPix = mix(D, B, step(DistYCbCr(E, B), DistYCbCr(E, D)));
        res = mix(res, blendPix, get_left_ratio(pos, origin, direction, u_scale));
    }

    // Apply xBRZ blend strength and convert back to sRGB
    vec3 finalColor = mix(E, res, strength);
    vec3 rgb_srgb = toSRGB(finalColor);

    // --- Black & White conversion ---
    float gray = dot(rgb_srgb, vec3(0.299, 0.587, 0.114));
    vec3 blackWhite = vec3(gray);
    vec3 rgb = mix(rgb_srgb, blackWhite, u_strength);

    // --- CRT scanlines ---
    float scan = 1.0 - u_scanlines *
        (0.5 + 0.5 * cos(
            uv.y / u_texelSize.y * 3.14159265
        ));

    rgb *= scan;

    gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), 1.0);
}