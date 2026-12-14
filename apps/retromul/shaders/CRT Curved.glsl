uniform sampler2D u_texture; 
uniform vec2 u_texelSize; 
uniform float u_curvature; 
uniform float u_scanlines; 

// #pragma parameter u_curvature "Curvature" 0.028 0.00 0.060 0.002
// #pragma parameter u_scanlines "Scanlines" 0.08 0.00 0.18 0.01

varying vec2 v_texcoord; 

void main() {
    // 1. Рассчитываем искажение (бочку)
    vec2 p = v_texcoord * 2.0 - 1.0;
    float r2 = dot(p, p);
    vec2 uv = v_texcoord + p * (u_curvature * r2);

    // 2. Мягкое сглаживание краев экрана (вместо жесткого if)
    vec2 edge = smoothstep(vec2(0.0), vec2(0.005), uv) * smoothstep(vec2(0.0), vec2(0.005), 1.0 - uv);
    float vignette = edge.x * edge.y;

    // 3. Выборка текстуры
    vec4 c = texture2D(u_texture, uv);

    // 4. Стабильные сканлайны (привязаны к исходным пикселям текстуры до искажения, чтобы избежать муара)
    // Умножаем на 2.0, так как один пиксель старой игры обычно занимает одну черную и одну белую линию
    float scan = 1.0 - u_scanlines * (0.5 + 0.5 * cos(v_texcoord.y / u_texelSize.y * 2.0 * 3.14159265));

    // 5. Финальный цвет с учетом сканлайнов и сглаженной рамки
    gl_FragColor = vec4(c.rgb * scan * vignette, c.a);
}
