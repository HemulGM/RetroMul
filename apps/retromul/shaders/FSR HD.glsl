// BlackBoxEmu HD shader — FSR-inspired adaptive upscale/sharpen pass.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_sharpness;
uniform float u_edge_threshold;
uniform float u_anti_ringing;
// #pragma parameter u_sharpness "Sharpness" 0.65 0.00 1.50 0.02
// #pragma parameter u_edge_threshold "Edge Threshold" 0.08 0.00 0.50 0.01
// #pragma parameter u_anti_ringing "Anti-Ringing" 0.80 0.00 1.00 0.01
varying vec2 v_texcoord;

vec3 s(float x, float y) {
    return texture2D(
        u_texture,
        clamp(v_texcoord + vec2(x, y) * u_texelSize, 0.0, 1.0)
    ).rgb;
}

void main() {
    vec3 c  = s( 0.0,  0.0);
    vec3 l  = s(-1.0,  0.0);
    vec3 r  = s( 1.0,  0.0);
    vec3 u  = s( 0.0, -1.0);
    vec3 d  = s( 0.0,  1.0);
    vec3 ul = s(-1.0, -1.0);
    vec3 ur = s( 1.0, -1.0);
    vec3 dl = s(-1.0,  1.0);
    vec3 dr = s( 1.0,  1.0);

    vec3 avg = (l + r + u + d) * 0.25;
    vec3 detail = c - avg;

    float edge = length(detail);
    edge = smoothstep(u_edge_threshold, u_edge_threshold + 0.12, edge);

    vec3 sharpened = c + detail * (u_sharpness * (0.65 + 0.35 * edge));

    // Keep anti-ringing limits explicitly pairwise for compatibility with
    // the older desktop GLSL compiler used by BlackBoxEmu.
    vec3 lo = min(
        min(min(c, l), min(r, u)),
        min(min(d, ul), min(ur, min(dl, dr)))
    );
    vec3 hi = max(
        max(max(c, l), max(r, u)),
        max(max(d, ul), max(ur, max(dl, dr)))
    );

    sharpened = clamp(sharpened, lo, hi);
    gl_FragColor = vec4(mix(sharpened, c, u_anti_ringing * 0.25), 1.0);
}
