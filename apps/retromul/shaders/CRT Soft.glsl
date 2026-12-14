uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_softness;
uniform float u_brightness;
// #pragma parameter u_softness "Softness" 0.035 0.00 0.12 0.005
// #pragma parameter u_brightness "Brightness" 1.00 0.80 1.20 0.01
varying vec2 v_texcoord;
void main() {
    vec2 t = u_texelSize * u_softness * 10.0;
    vec4 c0 = texture2D(u_texture, v_texcoord);
    vec4 cx = texture2D(u_texture, v_texcoord + vec2(t.x, 0.0)) + texture2D(u_texture, v_texcoord - vec2(t.x, 0.0));
    vec4 cy = texture2D(u_texture, v_texcoord + vec2(0.0, t.y)) + texture2D(u_texture, v_texcoord - vec2(0.0, t.y));
    vec3 rgb = (c0.rgb * 4.0 + cx.rgb + cy.rgb) / 8.0;
    gl_FragColor = vec4(rgb * u_brightness, c0.a);
}
