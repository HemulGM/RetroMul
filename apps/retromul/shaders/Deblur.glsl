// BlackBoxEmu HD shader — detail-recovery/deblur single-pass filter.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_strength;
uniform float u_radius;
uniform float u_protect;
// #pragma parameter u_strength "Strength" 0.55 0.00 1.50 0.02
// #pragma parameter u_radius "Radius" 0.50 0.10 2.00 0.05
// #pragma parameter u_protect "Edge Protect" 0.65 0.00 1.00 0.01
varying vec2 v_texcoord;
vec3 p(float x,float y){return texture2D(u_texture,clamp(v_texcoord+vec2(x,y)*u_texelSize*u_radius,0.0,1.0)).rgb;}
void main(){
    vec3 c=p(0.0,0.0);
    vec3 b=(p(-1.0,0.0)+p(1.0,0.0)+p(0.0,-1.0)+p(0.0,1.0))*0.25;
    vec3 detail=c-b;
    float edge=length(detail);
    float keep=1.0-smoothstep(0.03,0.35,edge)*u_protect;
    vec3 outc=c+detail*u_strength*keep;
    gl_FragColor=vec4(clamp(outc,0.0,1.0),1.0);
}
