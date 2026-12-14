uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_sharpness;
uniform float u_brightness;
// #pragma parameter u_sharpness "Sharpness" 0.55 0.00 1.00 0.01
// #pragma parameter u_brightness "Brightness" 1.00 0.80 1.20 0.01
varying vec2 v_texcoord;
void main() {
    vec2 px = u_texelSize;
    vec4 c = texture2D(u_texture, v_texcoord);
    vec3 blur = texture2D(u_texture, v_texcoord + px * vec2(1.0, 0.0)).rgb +
                texture2D(u_texture, v_texcoord - px * vec2(1.0, 0.0)).rgb +
                texture2D(u_texture, v_texcoord + px * vec2(0.0, 1.0)).rgb +
                texture2D(u_texture, v_texcoord - px * vec2(0.0, 1.0)).rgb;
    blur *= 0.25;
    vec3 rgb = mix(c.rgb, clamp(c.rgb + (c.rgb - blur) * 0.65, 0.0, 1.0), u_sharpness);
    gl_FragColor = vec4(rgb * u_brightness, c.a);
}
