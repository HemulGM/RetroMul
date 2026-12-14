// BlackBoxEmu HD shader — SABR-inspired similarity-adaptive scaler.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_strength;
uniform float u_sharpness;
// #pragma parameter u_strength "Strength" 0.80 0.00 2.00 0.02
// #pragma parameter u_sharpness "Sharpness" 0.55 0.00 1.00 0.01
varying vec2 v_texcoord;
vec3 q(float x,float y){return texture2D(u_texture,clamp(v_texcoord+vec2(x,y)*u_texelSize,0.0,1.0)).rgb;}
void main(){
    vec3 c=q(0.0,0.0);
    vec3 n=q(0.0,-1.0), s=q(0.0,1.0), w=q(-1.0,0.0), e=q(1.0,0.0);
    vec3 nw=q(-1.0,-1.0), ne=q(1.0,-1.0), sw=q(-1.0,1.0), se=q(1.0,1.0);
    float wn=1.0/(0.001+length(c-n)); float ws=1.0/(0.001+length(c-s));
    float ww=1.0/(0.001+length(c-w)); float we=1.0/(0.001+length(c-e));
    float wnw=1.0/(0.001+length(c-nw)); float wne=1.0/(0.001+length(c-ne));
    float wsw=1.0/(0.001+length(c-sw)); float wse=1.0/(0.001+length(c-se));
    vec3 near=(n*wn+s*ws+w*ww+e*we)/(wn+ws+ww+we);
    vec3 diag=(nw*wnw+ne*wne+sw*wsw+se*wse)/(wnw+wne+wsw+wse);
    vec3 recon=mix(near,diag,0.35*u_sharpness);
    float edge=clamp(length(n-s)+length(w-e),0.0,2.0);
    edge=clamp(edge*u_strength,0.0,1.0);
    gl_FragColor=vec4(mix(c,recon,edge),1.0);
}
