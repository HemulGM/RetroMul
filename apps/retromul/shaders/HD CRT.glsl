uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_curvature;
uniform float u_scanlines;
uniform float u_bloom;
// #pragma parameter u_curvature "Curvature" 0.018 0.00 0.045 0.001
// #pragma parameter u_scanlines "Scanlines" 0.045 0.00 0.12 0.005
// #pragma parameter u_bloom "Bloom" 0.08 0.00 0.20 0.01
varying vec2 v_texcoord;
void main() {
    vec2 p = v_texcoord * 2.0 - 1.0;
    float r2 = dot(p, p);
    vec2 uv = v_texcoord + p * (u_curvature * r2);
    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }
    vec3 base = texture2D(u_texture, uv).rgb;
    vec3 glow = texture2D(u_texture, uv + vec2(u_texelSize.x * 1.5, 0.0)).rgb +
                texture2D(u_texture, uv - vec2(u_texelSize.x * 1.5, 0.0)).rgb +
                texture2D(u_texture, uv + vec2(0.0, u_texelSize.y * 1.5)).rgb +
                texture2D(u_texture, uv - vec2(0.0, u_texelSize.y * 1.5)).rgb;
    glow *= 0.25;
    float scan = 1.0 - u_scanlines * (0.5 + 0.5 * cos(uv.y / u_texelSize.y * 3.14159265));
    vec3 rgb = mix(base, max(base, glow), u_bloom) * scan;
    gl_FragColor = vec4(rgb, 1.0);
}
