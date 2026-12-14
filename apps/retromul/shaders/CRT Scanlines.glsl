uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_scanlines;
uniform float u_brightness;
// #pragma parameter u_scanlines "Scanlines" 0.10 0.00 0.25 0.01
// #pragma parameter u_brightness "Brightness" 1.00 0.80 1.20 0.01
varying vec2 v_texcoord;
void main() {
    vec4 c = texture2D(u_texture, v_texcoord);
    float y = v_texcoord.y / u_texelSize.y;
    float line = 1.0 - u_scanlines * (0.5 + 0.5 * cos(y * 3.14159265));
    gl_FragColor = vec4(c.rgb * line * u_brightness, c.a);
}
