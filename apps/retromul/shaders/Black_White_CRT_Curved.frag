uniform sampler2D u_texture;
uniform vec2 u_texelSize;

uniform float u_curvature;
uniform float u_scanlines;
uniform float u_strength;

// #pragma parameter u_curvature "Curvature" 0.028 0.00 0.060 0.002
// #pragma parameter u_scanlines "Scanlines" 0.08 0.00 0.18 0.01
// #pragma parameter u_strength "Black & White Strength" 1.00 0.00 1.00 0.01

varying vec2 v_texcoord;

void main() {
    vec2 p = v_texcoord * 2.0 - 1.0;
    float r2 = dot(p, p);

    vec2 uv = v_texcoord + p * (u_curvature * r2);

    if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
        gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0);
        return;
    }

    vec4 c = texture2D(u_texture, uv);

    // Convert to grayscale
    float gray = dot(c.rgb, vec3(0.299, 0.587, 0.114));
    vec3 blackWhite = vec3(gray);

    // 0.00 = original color
    // 1.00 = full black & white
    vec3 rgb = mix(c.rgb, blackWhite, u_strength);

    // CRT scanlines
    float scan = 1.0 - u_scanlines *
        (0.5 + 0.5 * cos(
            uv.y / u_texelSize.y * 3.14159265
        ));

    rgb *= scan;

    gl_FragColor = vec4(
        clamp(rgb, 0.0, 1.0),
        c.a
    );
}