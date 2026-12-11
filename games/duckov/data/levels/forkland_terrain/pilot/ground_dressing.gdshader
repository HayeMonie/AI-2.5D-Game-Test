shader_type spatial;
render_mode cull_disabled;
uniform bool vegetation = true;
varying vec3 tint;
varying vec3 wnorm;
varying vec3 wp;
varying float stem;
varying float clump;
void vertex(){
	tint=COLOR.rgb;
	stem=VERTEX.y;
	clump=fract(sin(dot(MODEL_MATRIX[3].xz,vec2(5.37,9.26)))*1329.25);
	if(vegetation){
		vec3 base=MODEL_MATRIX[3].xyz;
		VERTEX.x+=sin(TIME*1.42+base.x*.43+base.z*.26)*.025*clamp(VERTEX.y*2.,0.,1.);
	}
	wnorm=normalize(MODEL_NORMAL_MATRIX*NORMAL);
	wp=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
}
void fragment(){
	vec3 n=normalize(wnorm);
	if(vegetation){ n=normalize(vec3(n.x*.36,max(.78,abs(n.y)),n.z*.36)); }
	NORMAL=normalize((VIEW_MATRIX*vec4(n,0.)).xyz);
	if(vegetation){
		vec3 hue=mix(vec3(.79,.88,.69),vec3(.96,1.00,.81),clump);
		ALBEDO=tint*hue*mix(.13,.43,smoothstep(.01,.43,stem))*(.73+.38*clump);
	}else{
		float band=.5+.5*sin(wp.x*6.1+wp.z*4.6+wp.y*20.+.44*sin(wp.z*4.));
		vec3 slate=mix(vec3(.25,.27,.26),vec3(.35,.35,.32),smoothstep(.56,.88,band)*.7);
		ALBEDO=tint*slate*(.76+.24*max(0.,n.y));
	}
	ROUGHNESS=.93;
	SPECULAR=vegetation?.15:.22;
}
