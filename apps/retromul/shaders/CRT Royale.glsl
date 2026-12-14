uniform sampler2D u_texture;
uniform vec2 u_texelSize;

uniform float u_smoothing;
uniform float u_sharpness;
uniform float u_contrast;

// #pragma parameter u_smoothing "Smoothness" 0.35 0.00 1.00 0.01
// #pragma parameter u_sharpness "Sharpness" 0.20 0.00 1.00 0.01
// #pragma parameter u_contrast "Contrast" 1.00 0.80 1.20 0.01

varying vec2 v_texcoord;

void main() {
    vec2 uv = v_texcoord;

    vec4 center = texture2D(u_texture, uv);

    vec2 offset = u_texelSize;

    // 8 surrounding samples
    vec3 c1 = texture2D(
        u_texture,
        uv + vec2(-offset.x, -offset.y)
    ).rgb;

    vec3 c2 = texture2D(
        u_texture,
        uv + vec2(0.0, -offset.y)
    ).rgb;

    vec3 c3 = texture2D(
        u_texture,
        uv + vec2(offset.x, -offset.y)
    ).rgb;

    vec3 c4 = texture2D(
        u_texture,
        uv + vec2(-offset.x, 0.0)
    ).rgb;

    vec3 c5 = texture2D(
        u_texture,
        uv + vec2(offset.x, 0.0)
    ).rgb;

    vec3 c6 = texture2D(
        u_texture,
        uv + vec2(-offset.x, offset.y)
    ).rgb;

    vec3 c7 = texture2D(
        u_texture,
        uv + vec2(0.0, offset.y)
    ).rgb;

    vec3 c8 = texture2D(
        u_texture,
        uv + vec2(offset.x, offset.y)
    ).rgb;

    // Smooth 3x3 average
    vec3 smoothColor =
        (c1 + c2 + c3 +
         c4 + center.rgb + c5 +
         c6 + c7 + c8) / 9.0;

    // Blend original and smoothed image
    vec3 rgb = mix(
        center.rgb,
        smoothColor,
        u_smoothing
    );

    // Subtle sharpening
    vec3 around =
        (c2 + c4 + c5 + c7) * 0.25;

    vec3 detail = rgb - around;

    rgb += detail * u_sharpness;

    // Contrast
    rgb = (rgb - 0.5) * u_contrast + 0.5;

    rgb = clamp(rgb, 0.0, 1.0);

    gl_FragColor = vec4(rgb, center.a);
}