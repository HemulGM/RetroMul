// BlackBoxEmu HD shader — ScaleHQ-inspired high-quality single-pass scaler.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_softness;
uniform float u_sharpness;
// #pragma parameter u_softness "Softness" 0.35 0.00 1.00 0.01
// #pragma parameter u_sharpness "Sharpness" 0.45 0.00 1.00 0.01
varying vec2 v_texcoord;
vec3 p(float x,float y){return texture2D(u_texture,clamp(v_texcoord+vec2(x,y)*u_texelSize,0.0,1.0)).rgb;}
void main(){
    vec3 c=p(0.0,0.0);
    vec3 a=p(-1.0,0.0)+p(1.0,0.0)+p(0.0,-1.0)+p(0.0,1.0);
    vec3 b=p(-1.0,-1.0)+p(1.0,-1.0)+p(-1.0,1.0)+p(1.0,1.0);
    vec3 smooth=(4.0*c+a+b*0.5)/10.0;
    vec3 sharp=c+(c-smooth)*(0.35+0.9*u_sharpness);
    vec3 outc=mix(sharp,c, u_softness*0.35);
    outc=mix(outc,sharp,1.0-u_softness);
    gl_FragColor=vec4(clamp(outc,0.0,1.0),1.0);
}
