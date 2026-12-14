uniform sampler2D u_texture;
uniform float u_brightness;
uniform float u_contrast;
uniform float u_saturation;
// #pragma parameter u_brightness "Brightness" 1.00 0.80 1.20 0.01
// #pragma parameter u_contrast "Contrast" 1.00 0.80 1.30 0.01
// #pragma parameter u_saturation "Saturation" 1.00 0.70 1.30 0.01
varying vec2 v_texcoord;
void main() {
    vec4 c = texture2D(u_texture, v_texcoord);
    vec3 rgb = (c.rgb - 0.5) * u_contrast + 0.5;
    float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
    rgb = mix(vec3(luma), rgb, u_saturation) * u_brightness;
    gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), c.a);
}
