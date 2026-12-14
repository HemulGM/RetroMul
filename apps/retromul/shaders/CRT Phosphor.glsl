uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_mask;
uniform float u_scanlines;
// #pragma parameter u_mask "Phosphor Mask" 0.04 0.00 0.12 0.01
// #pragma parameter u_scanlines "Scanlines" 0.07 0.00 0.15 0.01
varying vec2 v_texcoord;
void main() {
    vec4 c = texture2D(u_texture, v_texcoord);
    float y = v_texcoord.y / u_texelSize.y;
    float x = v_texcoord.x / u_texelSize.x;
    float scan = 1.0 - u_scanlines * (0.5 + 0.5 * cos(y * 3.14159265));
    float phase = mod(x, 3.0);
    vec3 mask = phase < 1.0 ? vec3(1.0 + u_mask, 1.0 - u_mask, 1.0 - u_mask) :
                (phase < 2.0 ? vec3(1.0 - u_mask, 1.0 + u_mask, 1.0 - u_mask) :
                               vec3(1.0 - u_mask, 1.0 - u_mask, 1.0 + u_mask));
    gl_FragColor = vec4(c.rgb * scan * mask, c.a);
}
