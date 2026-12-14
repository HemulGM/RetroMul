// BlackBoxEmu HD shader — NNEDI3-inspired direction-adaptive single-pass scaler.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_strength;
uniform float u_detail;
// #pragma parameter u_strength "Strength" 0.80 0.00 1.50 0.02
// #pragma parameter u_detail "Detail" 0.55 0.00 1.00 0.01
varying vec2 v_texcoord;
vec3 t(float x,float y){return texture2D(u_texture,clamp(v_texcoord+vec2(x,y)*u_texelSize,0.0,1.0)).rgb;}
float Y(vec3 c){return dot(c,vec3(0.299,0.587,0.114));}
void main(){
    vec3 c=t(0.0,0.0), a=t(-1.0,0.0), b=t(1.0,0.0), d=t(0.0,-1.0), e=t(0.0,1.0);
    vec3 nw=t(-1.0,-1.0), ne=t(1.0,-1.0), sw=t(-1.0,1.0), se=t(1.0,1.0);
    float gh=abs(Y(a)-Y(b));
    float gv=abs(Y(d)-Y(e));
    float gd1=abs(Y(nw)-Y(se));
    float gd2=abs(Y(ne)-Y(sw));
    vec3 predH=(a+b)*0.5;
    vec3 predV=(d+e)*0.5;
    vec3 predD=gd1<gd2?(nw+se)*0.5:(ne+sw)*0.5;
    float wh=1.0/(0.001+gh), wv=1.0/(0.001+gv), wd=1.0/(0.001+min(gd1,gd2));
    vec3 pred=(predH*wh+predV*wv+predD*wd)/(wh+wv+wd);
    vec3 outc=mix(c,pred,u_strength*(0.40+0.60*u_detail));
    gl_FragColor=vec4(clamp(outc,0.0,1.0),1.0);
}
