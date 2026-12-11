shader_type spatial;
render_mode cull_disabled, shadows_disabled;
uniform sampler2D margin_map : filter_linear_mipmap, repeat_disable;
uniform sampler2D wave_detail : filter_linear_mipmap, repeat_enable;
uniform vec4 map_rect;
uniform vec2 basin_center;
uniform vec3 basin_shape;
varying vec3 wpos;
void vertex(){ wpos=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz; }
float ripple(vec2 p,float time){
	vec2 cell=floor(p/3.65);vec2 f=fract(p/3.65);
	vec2 h=fract(sin(vec2(dot(cell,vec2(37.6,18.3)),dot(cell,vec2(13.1,72.7))))*3781.53);
	float t=fract(time*.23+h.x);
	float r=length(f-(.32+.35*h));
	float dr=(r-.19*t);
	return sin(dr*251.)*exp(-abs(dr)*119.)*smoothstep(.04,.23,t)*(1.-smoothstep(.53,.92,t));
}
void fragment(){
	vec2 p=wpos.xz; vec2 d=p-basin_center;
	float c=cos(basin_shape.z);float s=sin(basin_shape.z);
	vec2 oval=vec2(c*d.x+s*d.y,-s*d.x+c*d.y)/basin_shape.xy;
	float depth=texture(margin_map,(p-map_rect.xy)/map_rect.zw).a;
	vec2 w1=texture(wave_detail,p*.17+vec2(TIME*.009,0.)).rg-.5;
	vec2 w2=texture(wave_detail,p*.39+vec2(-TIME*.008,TIME*.006)).gr-.5;
	float edge=depth+(w1.r*.039+w2.g*.018);
	if(length(oval)>1.17||edge<.008){discard;}
	float wave=sin(p.x*6.1+p.y*3.4+2.6*w1.r+TIME*.72);
	float ring=ripple(p,TIME);
	vec2 grad=(w1+w2*.69)*.24+vec2(.016,.012)*wave+vec2(.028,.036)*ring;
	float deep=smoothstep(.03,.52,depth);
	float sky=.52+.22*sin(p.x*.27+p.y*.31+1.6*w1.g)+.19*cos(p.y*.6-2.1*w2.r);
	vec3 reflecting=mix(vec3(.041,.061,.052),vec3(.092,.141,.143),sky);
	float glint=smoothstep(.78,.97,wave)*smoothstep(.13,.48,w2.g+.22);
	ALBEDO=mix(vec3(.067,.069,.048),reflecting,deep)+vec3(.037,.048,.049)*(glint+.8*max(0.,ring));
	NORMAL=normalize((VIEW_MATRIX*vec4(normalize(vec3(grad.x,1.,grad.y)),0.)).xyz);
	ROUGHNESS=mix(.34,.18,deep)+w2.r*.05;
	METALLIC=.02; SPECULAR=.41;
	ALPHA=smoothstep(.009,.145,edge)*mix(.34,.69,deep);
}
