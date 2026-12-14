// BlackBoxEmu — Aperture Grille (Trinitron-style RGB mask)
// Пост-эффект: накладывается ПОВЕРХ CRT-шейдера.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;

uniform float u_mask_strength;  // Сила маски: 0 — выкл, 1 — макс
uniform float u_mask_scale;     // Размер RGB-ячейки в пикселях
uniform float u_bleed;          // Просвет соседних каналов
uniform float u_brightness;     // Компенсация яркости
uniform float u_stripe_width;   // Толщина полосы
uniform float u_stripe_soft;    // Мягкость краёв полосы

// #pragma parameter u_mask_strength "Сила маски"              0.25 0.00 1.00 0.01
// #pragma parameter u_mask_scale    "Размер ячейки"           1.00 0.25 4.00 0.25
// #pragma parameter u_bleed         "Просвет каналов"         0.10 0.00 0.40 0.01
// #pragma parameter u_brightness    "Яркость"                 1.15 1.00 3.00 0.05
// #pragma parameter u_stripe_width  "Толщина полосы"          0.55 0.10 1.00 0.01
// #pragma parameter u_stripe_soft   "Мягкость полосы"         0.08 0.00 0.40 0.01

varying vec2 v_texcoord;

void main() {
    vec4 c = texture2D(u_texture, v_texcoord);

    // Позиция внутри RGB-ячейки маски
    vec2 cellUV = v_texcoord / (u_texelSize * u_mask_scale);
    float cellX = fract(cellUV.x);

    // Делим ячейку на 3 вертикальные полосы: R | G | B
    float sub = cellX * 3.0;
    float s   = fract(sub);
    float idx = floor(sub);

    // Центр каждой полосы = 0.5, ширина = u_stripe_width
    float half_w = u_stripe_width * 0.5;
    float soft   = max(u_stripe_soft, 0.001);

    // Профиль полосы: 1 в центре, 0 на краях
    float d = abs(s - 0.5);
    float profile = 1.0 - smoothstep(half_w - soft, half_w + soft, d);

    // Активный канал
    vec3 stripe = vec3(0.0);
    if      (idx < 0.5) stripe.r = 1.0;
    else if (idx < 1.5) stripe.g = 1.0;
    else                stripe.b = 1.0;

    // Маска: активный канал = profile, соседние = лёгкий bleed
    vec3 mask = stripe * profile + (vec3(1.0) - stripe) * u_bleed;

    // Смешивание с "белой" маской по силе эффекта
    vec3 finalMask = mix(vec3(1.0), mask, clamp(u_mask_strength, 0.0, 1.0));

    // Применение и компенсация яркости
    vec3 rgb = c.rgb * finalMask * u_brightness;

    gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), c.a);
}