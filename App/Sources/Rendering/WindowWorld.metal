#include <metal_stdlib>
using namespace metal;

struct WindowUniforms {
    float4 atmosphere;
    float4 illumination;
    float4 windowDrift;
    float4 movement;
    float4 events;
    uint painted;
};

struct ExteriorPoint {
    float4 clip [[position]];
    float3 p;
    float3 pigment;
    float material [[flat]];
};

inline float windowFalloff(float a,float b,float x) { return 1.0-smoothstep(a,b,x); }

inline float2 spinWindow(float2 p, float a) {
    float c = cos(a), s = sin(a);
    return float2(c*p.x-s*p.y, s*p.x+c*p.y);
}

inline float windowHash(float2 p) {
    float3 q = fract(p.xyx * float3(.1031,.11369,.13787));
    q += dot(q, q.yzx + 19.19);
    return fract((q.x + q.y) * q.z);
}

inline float windowNoise(float2 p) {
    float2 f = fract(p);
    float2 i = floor(p);
    f *= f * (3.0 - 2.0*f);
    return mix(mix(windowHash(i), windowHash(i+float2(1,0)), f.x),
               mix(windowHash(i+float2(0,1)), windowHash(i+1.0), f.x), f.y);
}

inline float lamplight(float2 uv, float2 center) {
    float2 d = (uv-center)*float2(142,182);
    float r = dot(d,d);
    return exp(-r) + .14*exp(-r*.11);
}

inline float villageLights(float2 uv, float room) {
    if (uv.y < .30 || uv.y > .49) return 0;
    if (room == 0) {
        return lamplight(uv,float2(.314,.452))*.43 + lamplight(uv,float2(.505,.425))*.62
             + lamplight(uv,float2(.558,.424))*.33 + lamplight(uv,float2(.647,.456))*.47
             + lamplight(uv,float2(.848,.362))*.36;
    }
    if (room == 2) {
        return lamplight(uv,float2(.738,.357))*.52 + lamplight(uv,float2(.798,.358))*.31
             + lamplight(uv,float2(.897,.38))*.40;
    }
    return lamplight(uv,float2(.269,.405))*.38 + lamplight(uv,float2(.337,.404))*.51
         + lamplight(uv,float2(.439,.395))*.32;
}

vertex ExteriorPoint exteriorVertex(uint i [[vertex_id]], device const float4 *points [[buffer(0)]],
                                  constant WindowUniforms &u [[buffer(1)]]) {
    float4 src = points[2*i];
    float3 p = src.xyz;
    float m = src.w, t = u.movement.x, wind = u.atmosphere.z;
    ExteriorPoint out;
    out.material = m;
    out.pigment = points[2*i+1].rgb;
    if (m < 0) {
        out.clip = float4(p.xy, 0.99999, 1);
        out.p = p;
        return out;
    }
    float sillLift = u.events.z == 1 ? .082 : 0.0;
    if (m == 6) {
        p.y += sillLift;
    } else if (m == 1) {
        p.x += (0.012+wind*0.057)*min(1.0,p.y)*sin(t*1.4+p.z*0.53+p.y*0.9+sin(t*.57+p.x));
    } else if (m == 4) {
        float2 hub = float2(-0.9,4.25);
        p.xy = hub + spinWindow(p.xy-hub, u.movement.z);
    } else if (m == 5) {
        float phase = fract(points[2*i+1].w+t*.76394);
        float2 jet = normalize(p.xz-float2(0,9));
        p.xz += jet * (phase*.95);
        p.y += phase * (7.30-8.38*phase);
        p.x += .08*wind*phase*phase;
    } else if (m >= 10) {
        float age = u.events.x;
        float entry = 1.0-smoothstep(0.0,2.35,age);
        float exit = smoothstep(10.85,13.0,age);
        float flight = entry+exit;
        float yaw = .55*sin(age*1.23) + .18*sin(age*2.7);
        float flap = smoothstep(0.0,.13,flight);
        if (m == 12) {
            float side = sign(p.x);
            float2 tip = spinWindow(float2(p.z-.015,p.y-.13), .43);
            float beat = .34 + .92*sin(age*(u.events.z == 3 ? 23.0 : 36.0));
            float reach = tip.x + .035;
            p.xy += float2(side*reach*cos(beat), reach*sin(beat))*flap;
            p.z -= reach*.72*flap;
        } else if (m == 11) {
            p.xz = spinWindow(p.xz, yaw*(1.0-flap));
            p.y += .009*sin(age*3.4);
        }
        float load = exp(-powr(abs(age-2.4)*8.0,2.0)) + exp(-powr(abs(age-10.8)*8.0,2.0));
        p.y *= 1.0 - .13*load;
        p.xz = spinWindow(p.xz, .22+exit*2.5);
        p *= u.events.z == 3 ? float3(.78,.84,.82) : float3(.64,.67,.72);
        p += float3(u.movement.w - entry*3.4 + exit*3.5, 1.30 + sillLift + 1.8*flight + .12*sin(flight*6.28), 1.60 + 5.2*flight);
    }
    float2 field = float2(u.movement.y,.5);
    if (u.painted != 0 && (m <= 5 || m == 7 || m == 8)) {
        field = float2(clamp(field.x,.194,.25),clamp(.136/field.x,.375,.5));
        if (m == 8) {
            float breeze = sin(t*1.7+p.z*1.4+p.x*1.6)+.38*sin(t*3.2+p.z*4.3);
            p.x += (.002+.017*wind)*breeze;
        } else if (m <= 5 && u.events.z == 1) {
            p = (p-float3(0,0,9))*.49 + float3(-.22,.14,7.78);
        } else if (m <= 5 && u.events.z == 2) {
            p = (p-float3(-.9,.75,15.35))*.58 + float3(-2.88,5.48,30.0);
        }
    }
    out.p = p;
    out.clip = float4(float2(p.x,p.y-2.0)/field,p.z*1.001-.4,p.z);
    return out;
}

fragment float4 exteriorFragment(ExteriorPoint in [[stage_in]], constant WindowUniforms &u [[buffer(1)]],
                                 texture2d<float> landscape [[texture(0)]]) {
    float day = u.atmosphere.x, cloud = u.atmosphere.y, wind = u.atmosphere.z;
    float4 solar = u.illumination;
    float t = u.movement.x, m = in.material, surprise = u.events.y;
    float3 p = in.p;
    float3 n = cross(dfdx(p),dfdy(p));
    n *= rsqrt(max(dot(n,n),1e-14));
    if (dot(n,float3(0,2,0)-p)<0) n = -n;
    float dusk = saturate(1.0-abs(day-.35)*2.8)*(1.0-cloud);
    float3 horizon = mix(float3(.031,.048,.106),float3(.85,.82,.67),day);
    horizon += dusk*float3(.47,.14,.035);
    float3 haze = mix(horizon, float3(.66,.73,.84)*(.1+.85*day), cloud);
    float3 c;
    if (m < 0 || m == 7) {
        float2 a = m == 7 ? float2(p.x,2.0*(p.y-2.0))/p.z : float2(p.x*u.movement.y,p.y);
        float skyLimit = u.events.z == 2 ? .31 : (u.events.z == 1 ? .41 : .205);
        c = horizon;
        if (m < 0 || .5-.5*a.y < skyLimit+.04) {
            float3 blue = mix(float3(.008,.012,.047),float3(.07,.34,.73),day);
            float streak = windowNoise(a*float2(3,7)-float2(t*.011,0))*.7 + windowNoise(a*float2(9,17)-float2(t*.018,0))*.3;
            float mass = smoothstep(.50-cloud*.43,.83-cloud*.43,streak);
            c = mix(horizon,blue,saturate(a.y*1.34));
            float stars = step(.986,windowHash(floor(a*147.0)))*(1.0-smoothstep(.03,.19,length(fract(a*147.0)-.5)));
            c += stars * (1.0-day)*.72;
            c = mix(c,mix(blue,haze,.69+streak*.28),saturate(mass+cloud*.4));
        }
        if (m == 7) {
            constexpr sampler atlas(filter::linear,address::clamp_to_edge);
            float room = u.events.z;
            float2 uv = float2(.5+2.0*a.x,.5-.5*a.y);
            float water = 0;
            float wave = 0;
            if (room == 0 || room == 3) {
                float shore = room == 0 ? .566 : .578;
                float channel = room == 0 ? .52 + .24*smoothstep(.57,.81,uv.y) : .49;
                float width = room == 0 ? .18+.27*(uv.y-.55) : .57-1.4*max(0.0,uv.y-.68);
                water = smoothstep(shore,shore+.028,uv.y)*windowFalloff(width-.05,width,abs(uv.x-channel))*windowFalloff(.81,.90,uv.y);
                if (water > 0) {
                    float speed = t*(.43+.68*wind);
                    float swell = windowNoise(uv*float2(9,22)+float2(-speed*.41,speed*.37))-.5;
                    float2 ripples = float2(uv.x*41+speed,uv.y*119-speed*1.4+swell*4);
                    wave = .62*windowNoise(ripples)+.38*windowNoise(float2(ripples.x*.57-ripples.y*.16,ripples.y*1.45+speed*3.2))-.5;
                    uv += water*float2(.004*swell,(wave+.45*swell)*(.006+.012*wind));
                }
            }
            float2 tile = clamp(uv,float2(.009,.003),float2(.991,.997));
            float3 paint = landscape.sample(atlas,float2((room+tile.x)*.25,tile.y)).rgb;
            if (water > 0 && room == 3) {
                float2 offset = float2(wave*.002,.0031);
                float2 center = float2((room+tile.x)*.25,tile.y);
                float3 diffuse = landscape.sample(atlas,center-offset).rgb + landscape.sample(atlas,center+offset).rgb;
                paint = mix(paint,.5*diffuse,.52*water);
            }
            float value = dot(paint,float3(.26,.63,.11));
            float sky = windowFalloff(skyLimit-.09,skyLimit+.04,uv.y)*smoothstep(.28,.52,paint.b)*smoothstep(-.06,.04,paint.b-paint.r);
            float3 evening = float3(1.24,.71,.41);
            float3 moon = float3(.048,.075,.16) + solar.w * float3(.063,.095,.19);
            float3 sun = mix(evening,float3(1.03,1.01,.99),smoothstep(.0,.48,solar.y));
            float3 light = mix(moon,mix(float3(.67,.76,.87),sun,solar.z),day);
            float sweep = saturate(uv.x + (uv.y-.5)*.32 + .08*u.windowDrift.w);
            float passage = (u.windowDrift.z*sweep+u.windowDrift.y)*sweep+u.windowDrift.x;
            float strength = day*(.049+.105*solar.z)+.063*solar.w;
            light *= 1.0 + passage*strength;
            float snow = u.atmosphere.w * (1.0-water) * smoothstep(.07,.39,value);
            paint = mix(paint,float3(.77,.81,.89)*(.50+value*.75),.85*snow);
            paint = mix(paint,float3(value),.31*cloud+.15*(1.0-day));
            float3 ground = paint*light + float3(.012,.021,.052)*(1.0-day);
            float veil = saturate((cloud*.15+.68*u.events.w)*smoothstep(4.0,42.0,p.z));
            ground = mix(ground,haze,veil);
            ground += water*(.054*wave*light+smoothstep(.28,.46,wave)*float3(.13,.10,.061)*solar.z);
            float3 skyPaint = mix(paint*light,c,.13+.68*cloud+.62*(1.0-day)-.51*cloud*(1.0-day));
            skyPaint += dusk*float3(.23,.075,.024);
            c = mix(ground,skyPaint,sky);
            if (day < .9 && room != 1) {
                float glow = villageLights(uv,room)*windowFalloff(.07,.85,day);
                c += float3(1.0,.43,.105)*glow*(1.0-.67*u.events.w);
            }
        }
        if (surprise >= 0 && u.events.z == 2) {
            float arc = length(float2(a.x+.18,a.y+.14));
            float band = 1.0-smoothstep(.004,.045,abs(arc-.72));
            c += (.5+.5*cos(float3(0,2,4)+arc*65.0))*band*.34*sin(surprise*3.14159);
        }
        if (surprise >= 0 && u.events.z == 3) {
            float2 d = a-float2(.52-surprise*4.0,.83-surprise*1.3);
            float2 line = spinWindow(d,-.314);
            c += float3(.8,.94,1)*exp(-abs(line.y)*220.0)*smoothstep(-.025,0.0,line.x)*(1.0-smoothstep(.01,.27,line.x));
        }
    } else {
        float3 pigment = in.pigment * in.pigment;
        float3 key = normalize(float3(solar.x, .21+solar.y, -.54));
        float incidence = saturate(dot(n,key));
        float snow = u.atmosphere.w * smoothstep(.1,.85,n.y);
        if (m == 0 || m == 1) pigment = mix(pigment,float3(.84,.88,1),snow*.87);
        float3 ambient = mix(float3(.054,.075,.17)+solar.w*float3(.09,.13,.26),float3(.74,.78,.91),day);
        float sweep = saturate(in.clip.x/448.0 + .08*u.windowDrift.w);
        float passage = (u.windowDrift.z*sweep+u.windowDrift.y)*sweep+u.windowDrift.x;
        float3 keyTint = mix(float3(1,.57,.31),float3(1,.95,.87),solar.y);
        ambient *= 1.0 + passage*(.043*day+.024*solar.w);
        c = pigment * (ambient*(.73+.27*n.y) + incidence*solar.z*keyTint*(1.0+.17*passage));
        if (m == 2 || m == 5) {
            float wave = windowNoise(float2(p.x*5.3+t*.48,p.z*14.0+t*(1.1+wind)));
            c = mix(c,haze,(m == 5 ? .65 : .18)+.23*wave);
            c += smoothstep(.72,.9,wave)*(.08+.46*solar.z+.17*solar.w);
        }
        if (m == 3) c += float3(.98,.49,.095)*(1.0-day)*(.83+.15*sin(t*2.0+p.x*4.0));
        if (m == 6 && u.events.x >= 0) {
            float contact = length((p.xz-float2(u.movement.w,1.6))*float2(7,10));
            c *= 1.0-.66*exp(-contact*contact)*smoothstep(1.8,2.36,u.events.x)*(1.0-smoothstep(10.9,11.3,u.events.x));
        }
        if (m >= 10) c += pigment*float3(.49,.31,.20)*(1.0-day);
        float mist = 1.0-exp(-max(0.0,p.z-3.0)*(.009+.009*cloud+.075*u.events.w));
        c = mix(c,haze,mist);
    }
    if (surprise >= 0 && u.events.z < 2) {
        for (int j=0;j<4;j++) {
            float s = fract(surprise+float(j)*.21);
            float2 anchor = float2(.5+.32*sin(s*5.1+float(j)*3.7),.24+.6*s);
            float2 d = (in.clip.xy/float2(448,768)-float2(anchor.x,1.0-anchor.y))*float2(.583,1);
            if (u.events.z == 0) {
                c += float3(1,.38,.044)*(.88*exp(-dot(d,d)*27000.0)+.17*exp(-dot(d,d)*1100.0))*sin(s*3.14159);
            } else {
                d.x = abs(d.x)-(.006+.004*sin(t*24.0));
                c = mix(c,float3(.92,.39,.06),exp(-dot(d,d)*19000.0)*sin(s*3.14159));
            }
        }
    }
    float2 canvas = in.clip.xy;
    float tooth = windowHash(floor(canvas/float2(2.5,1.6)));
    float2 stroke = float2(canvas.x+.55*canvas.y,canvas.y-.19*canvas.x);
    float bristle = windowNoise(stroke/float2(9,2))-.5;
    float dab = windowNoise(stroke/float2(18,13))-.5;
    if (m == 6) {
        float grain = windowNoise(float2(p.x*9.0,p.z*115.0));
        c *= .62+.60*grain+.23*smoothstep(1.68,1.79,p.z);
    }
    float weight = m == 7 ? .14 : m < 0 ? .42 : (m >= 10 ? .68 : 1.0);
    float variation = (.31*(tooth-.5)+.61*bristle+.47*dab)*weight;
    c *= 1.0 + variation;
    c += max(0.0,variation)*day*float3(.091,.057,.024);
    float perch = m >= 10 ? windowFalloff(1.91,2.8,p.z) : 0.0;
    if (m == 6 && u.events.z == 1) {
        float sill = windowFalloff(.078,.143,abs(p.x-u.movement.w));
        perch = .97*sill*windowFalloff(.07,.20,abs(p.z-1.6));
    }
    return float4(c,perch);
}
