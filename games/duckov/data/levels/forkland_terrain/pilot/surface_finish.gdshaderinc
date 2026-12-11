// Regional samples share a linear normal/roughness library, with colour kept in sRGB.
// Absolute world UVs keep seams, road intersections and remodelled tile edges aligned.
uniform sampler2DArray pilot_colors : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray pilot_relief : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pilot_street_mask : filter_linear_mipmap, repeat_disable;
uniform sampler2D pilot_marsh_mask : filter_linear_mipmap, repeat_disable;
uniform sampler2D pilot_sward : filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 pilot_street_rect;
uniform vec4 pilot_marsh_rect;
uniform bool pilot_enabled = false;

float pilot_weight(vec2 p, vec4 r, float feather) {
	vec2 to_edge=min(p-r.xy,r.xy+r.zw-p);
	return smoothstep(0.,feather,min(to_edge.x,to_edge.y));
}

struct Finish { vec3 c; vec2 grad; float rough; float h; };
Finish pilot_read(float layer, vec2 p, vec2 turn, float period) {
	mat2 rot=mat2(vec2(turn.x,turn.y),vec2(-turn.y,turn.x));
	vec2 uv=rot*p/period+vec2(.273,.619)*layer;
	vec4 pack=texture(pilot_relief,vec3(uv,layer));
	Finish f;
	f.c=texture(pilot_colors,vec3(uv,layer)).rgb;
	// Undo UV rotation when transporting the tangent-space slope to world X/Z.
	f.grad=(pack.rg*2.-1.)*rot;
	f.rough=pack.b;
	f.h=pack.a;
	return f;
}
Finish pilot_mix(Finish a, Finish b, float amount) {
	float t=clamp(amount,0.,1.);
	Finish f;
	f.c=mix(a.c,b.c,t);
	f.grad=mix(a.grad,b.grad,t);
	f.rough=mix(a.rough,b.rough,t);
	f.h=mix(a.h,b.h,t);
	return f;
}
void pilot_ground(vec2 p, vec4 m, vec3 nw, vec3 patch, float ao, mat4 view,
	inout vec3 albedo, inout vec3 viewnormal, inout float rough, inout float spec) {
	float street=pilot_weight(p,pilot_street_rect,9.);
	float marsh=pilot_weight(p,pilot_marsh_rect,8.);
	float amount=max(street,marsh);
	if(amount>0.00001) {
		vec2 warped=p+vec2(patch.r-.5,patch.b-.5)*.58;
		Finish earth=pilot_read(1.,warped,vec2(.8,.6),2.85);
		Finish turf=pilot_read(2.,warped,vec2(.6,-.8),3.2);
		float wind=sin(p.x*.24+p.y*.13+patch.r*3.)*.5+.5;
		turf.c*=mix(vec3(.55,.67,.46),vec3(.93,.98,.69),smoothstep(.29,.67,patch.b*.67+wind*.34));
		// Ground-hugging blades carry across the gaps between the 3D shoots.
		// Apply only to the turf layer, before roads, paving, mud and water.
		vec3 blades=texture(pilot_sward,mat2(vec2(.96,.28),vec2(-.28,.96))*warped/2.65).rgb;
		turf.c*=1.-.30*blades.r;
		turf.c=mix(turf.c,turf.c*vec3(1.24,1.39,1.07),blades.g);
		turf.c=mix(turf.c,vec3(.17,.143,.077),blades.b*mix(.44,.17,marsh));
		Finish f;
		if(street>0.) {
			vec4 ctl=texture(pilot_street_mask,(p-pilot_street_rect.xy)/pilot_street_rect.zw);
			Finish lane=pilot_read(0.,warped,vec2(.96,.28),2.55);
			float road=clamp(m.r,0.,1.);
			float soil_glimpse=patch.b*.21+earth.h*.16;
			float meadow=smoothstep(.11,.55,m.b+.36*(patch.g-.50)-soil_glimpse);
			f=pilot_mix(earth,turf,meadow*(1.-clamp(m.g*.85,0.,1.)));
			// Exposed aggregate between pasture and the worn road.
			f=pilot_mix(f,earth,smoothstep(.045,.43,road)+ctl.a*.62);
			lane.c*=vec3(.91,.89,.85)*(.85+.29*patch.g);
			// Resurfacing tar, tyre polish, and saw-cut joints in the actual street layout.
			lane.c*=1.-.40*ctl.g;
			lane.rough-=.16*ctl.g;
			f=pilot_mix(f,lane,smoothstep(.30,.88,road+.15*(earth.h-.5)));
			Finish apron=earth;
			vec2 slab=floor(vec2(p.x/1.10,p.y/1.64));
			float age=fract(sin(dot(slab,vec2(4.12,87.61)))*1463.283);
			apron.c=mix(vec3(.129,.121,.097),vec3(.240,.217,.175),earth.h)*(.86+.16*age+.11*patch.r);
			apron.grad*=.30;apron.rough=.89;
			f=pilot_mix(f,apron,ctl.r);
			f.c*=1.-ctl.b*.56;
			f.c=mix(f.c,earth.c*1.12,ctl.a*.64);
		}else{
			vec4 ctl=texture(pilot_marsh_mask,(p-pilot_marsh_rect.xy)/pilot_marsh_rect.zw);
			Finish mud=pilot_read(3.,warped,vec2(.8,-.6),2.15);
			Finish litter=pilot_read(4.,warped,vec2(.6,.8),2.8);
			turf.c*=vec3(.79,.89,.83);
			earth.c*=vec3(.78,.80,.70);
			f=pilot_mix(earth,turf,smoothstep(.22,.59,m.b+patch.g*.21-.15));
			float damp=smoothstep(.13,.81,ctl.r+(mud.h-.5)*.22);
			mud.c*=mix(vec3(.90,.90,.79),vec3(.50,.58,.52),damp);
			mud.rough=mix(.82,.39,damp);
			f=pilot_mix(f,mud,damp);
			f=pilot_mix(f,litter,ctl.b*.75);
			f.c=mix(f.c,f.c*vec3(.76,.88,.67),ctl.g*.63);
			f.c*=1.-ctl.a*.30;
			f.rough=mix(f.rough,.35,ctl.a);
		}
		float strength=mix(.51,.70,marsh)*smoothstep(.06,.30,nw.y);
		vec3 n=normalize(nw+vec3(f.grad.x,0.,-f.grad.y)*strength);
		albedo=mix(albedo,f.c*(.76+.10*patch.r)*mix(.87,1.,ao),amount);
		viewnormal=normalize(mix(viewnormal,normalize((view*vec4(n,0.)).xyz),amount));
		rough=mix(rough,f.rough,amount);
		spec=mix(spec,mix(.23,.47,marsh),amount);
	}
}
