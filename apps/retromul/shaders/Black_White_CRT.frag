uniform sampler2D u_texture;
uniform float u_strength;
// #pragma parameter u_strength "Black & White Strength" 1.00 0.00 1.00 0.01

uniform float u_scanline;
// #pragma parameter u_scanline "CRT Scanlines" 0.20 0.00 1.00 0.01

uniform float u_vignette;
// #pragma parameter u_vignette "CRT Vignette" 0.15 0.00 1.00 0.01

varying vec2 v_texcoord;

void main() {
    vec4 c = texture2D(u_texture, v_texcoord);

    float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
    vec3 rgb = mix(c.rgb, vec3(gray), u_strength);

    // Scanlines
    float scan = sin(v_texcoord.y * 800.0) * 0.5 + 0.5;
    float scanFactor = 1.0 - scan * u_scanline * 0.35;
    rgb *= scanFactor;

    // Vignette
    vec2 pos = v_texcoord - vec2(0.5);
    float dist = dot(pos, pos) * 2.0;
    float vignette = 1.0 - dist * u_vignette;
    rgb *= clamp(vignette, 0.0, 1.0);

    gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), c.a);
}