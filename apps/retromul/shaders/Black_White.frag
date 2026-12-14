uniform sampler2D u_texture;
uniform float u_strength;
// #pragma parameter u_strength "Black & White Strength" 1.00 0.00 1.00 0.01

varying vec2 v_texcoord;

void main() {
    vec4 c = texture2D(u_texture, v_texcoord);

    float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));

    vec3 rgb = mix(c.rgb, vec3(gray), u_strength);

    gl_FragColor = vec4(rgb, c.a);
}