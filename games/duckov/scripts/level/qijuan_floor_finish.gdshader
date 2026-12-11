shader_type spatial;
render_mode cull_back;
uniform vec4 finish : source_color = vec4(0.7,0.68,0.59,1.0);
uniform int pattern = 0;
varying vec2 floor_m;
float hash(vec2 p){return fract(sin(dot(p,vec2(91.73,37.15)))*43758.55);}
void vertex(){floor_m=(MODEL_MATRIX*vec4(VERTEX,1.0)).xz;}
void fragment(){
	vec2 p=floor_m;
	vec3 col=finish.rgb;
	float var;float grout;
	if(pattern==1){
		p.x+=mod(floor(p.y/.23),3.0)*.78;
		vec2 unit=vec2(2.43,.23);
		vec2 tile=floor(p/unit);vec2 d=min(fract(p/unit),1.0-fract(p/unit))*unit;
		grout=smoothstep(.001,.008,min(d.x,d.y));
		var=.955+.076*hash(tile)+.016*sin(p.y*154.0+sin(p.x*1.3+tile.y));
	}else{
		vec2 unit=pattern==2?vec2(.34,.34):vec2(1.28,1.28);
		vec2 t=p/unit;vec2 d=min(fract(t),1.0-fract(t))*unit;
		grout=smoothstep(.002,.010,min(d.x,d.y));
		var=.972+.037*hash(floor(t))+.018*hash(floor(p*68.0));
	}
	ALBEDO=col*var*mix(.80,1.0,grout);
	ROUGHNESS=pattern==2?.60:.81;
}
