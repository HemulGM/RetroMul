// BlackBoxEmu HD shader — NEDI-inspired normalized edge-directed interpolation.
uniform sampler2D u_texture;
uniform vec2 u_texelSize;
uniform float u_edge_weight;
uniform float u_sharpness;
// #pragma parameter u_edge_weight "Edge Weight" 0.80 0.00 2.00 0.02
// #pragma parameter u_sharpness "Sharpness" 0.45 0.00 1.00 0.01
varying vec2 v_texcoord;
float lum(vec3 c){return dot(c,vec3(0.299,0.587,0.114));}
vec3 p(float x,float y){return texture2D(u_texture,clamp(v_texcoord+vec2(x,y)*u_texelSize,0.0,1.0)).rgb;}
void main(){
    vec3 c=p(0.0,0.0), l=p(-1.0,0.0), r=p(1.0,0.0), u=p(0.0,-1.0), d=p(0.0,1.0);
    float mx=lum(r)-lum(l), my=lum(d)-lum(u);
    vec2 dir=normalize(vec2(mx,my)+vec2(0.0001));
    vec3 f0=p(dir.x,dir.y), f1=p(-dir.x,-dir.y);
    float varh=abs(lum(l)-lum(r)), varv=abs(lum(u)-lum(d));
    float w=clamp((varh+varv)*u_edge_weight,0.0,1.0);
    vec3 pred=mix((l+r)*0.5,(u+d)*0.5,step(varh,varv));
    pred=mix(pred,(f0+f1)*0.5,u_sharpness);
    gl_FragColor=vec4(clamp(mix(c,pred,w),0.0,1.0),1.0);
}
