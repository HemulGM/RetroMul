uniform sampler2D u_texture;
uniform vec2 u_texelSize;

uniform float u_strength;
// #pragma parameter u_strength "Black & White Strength" 1.00 0.00 1.00 0.01

uniform float u_sharpness;
// #pragma parameter u_sharpness "HD Sharpness" 0.35 0.00 1.00 0.01

uniform float u_contrast;
// #pragma parameter u_contrast "Contrast" 1.00 0.50 1.50 0.01

varying vec2 v_texcoord;

void main() {
    vec4 c = texture2D(u_texture, v_texcoord);

    // Original color
    vec3 original = c.rgb;

    // Grayscale current pixel
    float gray = dot(original, vec3(0.299, 0.587, 0.114));

    // Grayscale neighbors
    float left = dot(
        texture2D(u_texture, v_texcoord - vec2(u_texelSize.x, 0.0)).rgb,
        vec3(0.299, 0.587, 0.114)
    );

    float right = dot(
        texture2D(u_texture, v_texcoord + vec2(u_texelSize.x, 0.0)).rgb,
        vec3(0.299, 0.587, 0.114)
    );

    float up = dot(
        texture2D(u_texture, v_texcoord - vec2(0.0, u_texelSize.y)).rgb,
        vec3(0.299, 0.587, 0.114)
    );

    float down = dot(
        texture2D(u_texture, v_texcoord + vec2(0.0, u_texelSize.y)).rgb,
        vec3(0.299, 0.587, 0.114)
    );

    // Sharpen grayscale
    float detail = gray * 5.0 - left - right - up - down;

    float sharpGray = mix(
        gray,
        detail,
        u_sharpness * 0.20
    );

    // Contrast
    sharpGray = (sharpGray - 0.5) * u_contrast + 0.5;
    sharpGray = clamp(sharpGray, 0.0, 1.0);

    // 0% = original color
    // 100% = black & white
    vec3 finalColor = mix(
        original,
        vec3(sharpGray),
        u_strength
    );

    gl_FragColor = vec4(
        clamp(finalColor, 0.0, 1.0),
        c.a
    );
}