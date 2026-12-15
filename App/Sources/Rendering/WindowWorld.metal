#include <metal_stdlib>
using namespace metal;

struct WindowUniforms {
    float4 atmosphere;
    float4 illumination;
    float4 movement;
    float4 events;
};

struct ExteriorPoint {
    float4 clip [[position]];
    float3 p;
    float3 pigment;
    float material [[flat]];
};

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
    if (m == 1) {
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
        p += float3(u.movement.w - entry*3.4 + exit*3.5, 1.30 + 1.8*flight + .12*sin(flight*6.28), 1.60 + 5.2*flight);
    }
    out.p = p;
    out.clip = float4(p.x/u.movement.y,(p.y-2.0)*2.0,p.z*1.001-.4,p.z);
    return out;
}

fragment float4 exteriorFragment(ExteriorPoint in [[stage_in]], constant WindowUniforms &u [[buffer(1)]]) {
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
    if (m < 0) {

        float2 a = float2(p.x*u.movement.y,p.y);
        float3 blue = mix(float3(.008,.012,.047),float3(.07,.34,.73),day);
        float streak = windowNoise(a*float2(3,7)+float2(t*.023,0))*.7 + windowNoise(a*float2(9,17)+float2(t*.04,0))*.3;
        float mass = smoothstep(.50-cloud*.43,.83-cloud*.43,streak);
        c = mix(horizon,blue,saturate(p.y*1.34));
        float stars = step(.986,windowHash(floor(a*147.0)))*(1.0-smoothstep(.03,.19,length(fract(a*147.0)-.5)));
        c += stars * (1.0-day)*.72;
        c = mix(c,mix(blue,haze,.69+streak*.28),saturate(mass+cloud*.4));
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
        c = pigment * (ambient*(.73+.27*n.y) + incidence*solar.z*float3(1,.83,.60));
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
    float weight = m < 0 ? .42 : (m >= 10 ? .68 : 1.0);
    float variation = (.31*(tooth-.5)+.61*bristle+.47*dab)*weight;
    c *= 1.0 + variation;
    c += max(0.0,variation)*day*float3(.091,.057,.024);
    return float4(c,1);
}
