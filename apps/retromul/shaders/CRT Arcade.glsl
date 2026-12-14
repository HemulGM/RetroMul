uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_brightness;
uniform float u_scanlines;
uniform float u_vignette;
// #pragma parameter u_brightness "Brightness" 1.00 0.80 1.20 0.01
// #pragma parameter u_scanlines "Scanlines" 0.06 0.00 0.14 0.01
// #pragma parameter u_vignette "Vignette" 0.10 0.00 0.22 0.01
varying vec2 v_texcoord;
void main() {
    vec2 p = v_texcoord * 2.0 - 1.0;
    float r2 = dot(p, p);
    vec2 uv = v_texcoord + p * (0.014 * r2);
    uv = clamp(uv, 0.001, 0.999);
    vec4 c = texture2D(u_texture, uv);
    float scan = 1.0 - u_scanlines * (0.5 + 0.5 * cos(uv.y / u_texelSize.y * 3.14159265));
    float edge = 1.0 - u_vignette * smoothstep(0.35, 1.20, r2);
    vec3 rgb = c.rgb * scan * edge * u_brightness;
    gl_FragColor = vec4(rgb, c.a);
}
