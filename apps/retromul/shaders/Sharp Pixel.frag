uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_sharpness;
// #pragma parameter u_sharpness "Sharpness" 0.35 0.00 0.80 0.01
varying vec2 v_texcoord;
void main() {
    vec4 c = texture2D(u_texture, v_texcoord);
    vec3 around = texture2D(u_texture, v_texcoord + vec2(u_texelSize.x, 0.0)).rgb +
                  texture2D(u_texture, v_texcoord - vec2(u_texelSize.x, 0.0)).rgb +
                  texture2D(u_texture, v_texcoord + vec2(0.0, u_texelSize.y)).rgb +
                  texture2D(u_texture, v_texcoord - vec2(0.0, u_texelSize.y)).rgb;
    vec3 detail = c.rgb * 5.0 - around;
    vec3 rgb = mix(c.rgb, detail, u_sharpness * 0.20);
    gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), c.a);
}
