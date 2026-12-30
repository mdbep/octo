/// Todo el pulpo es un único kernel: cuerpo, brazos y ojos son campos de distancia que se funden entre sí,
/// así que no hay texturas ni geometría. Se compila la primera vez que se abre el panel.
///
/// En cuanto una app usa la GPU, Metal le reserva memoria de trabajo (unos 130 MB en un chip Max) y la devuelve
/// a los dos segundos de parar. Por eso solo se dibuja con el panel abierto; la barra de menús no la toca.
enum OctopusShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant int ARMS = 8;
    constant int POINTS = 26;
    constant int SUCKERS = 8;

    struct Scene {
        float4 view;      // ancho, alto, píxeles por punto, tiempo
        float4 skin;      // color de la piel (lineal)
        float4 lit;       // color de las ventosas encendidas
        float4 head;      // centro x, y, escala, inclinación
        float4 eyes;      // mirada x, y, párpado (0 abierto, 1 cerrado), ceño
        float4 mood;      // calor 0…1, intensidad de la onda, modo oscuro, —
    };

    struct Arm {
        float4 bounds;    // caja que lo contiene, para saltárselo cuanto antes
        float4 tint;      // color propio y cuánto se nota
        float4 state;     // nivel 0…1, resaltado, apagado, —
        float4 suckers[8];// centro x, y, radio, encendido
    };

    static float hash(float2 p) {
        p = fract(p * float2(127.1, 311.7));
        p += dot(p, p + 34.5);
        return fract(p.x * p.y);
    }

    static float ellipse(float2 p, float2 r) {
        float k = length(p / r);
        float g = length(p / (r * r));
        return k < 0.001 ? -min(r.x, r.y) : k * (k - 1.0) / g;
    }

    /// Unión suave. Devuelve la distancia y cuánto pertenece el punto a `b`.
    static float2 blend(float a, float b, float k) {
        float h = saturate(0.5 + 0.5 * (a - b) / k);
        return float2(mix(a, b, h) - k * h * (1.0 - h), h);
    }

    /// Cromatóforos: las motas de pigmento que un pulpo abre y cierra para cambiar de color.
    static float chromatophores(float2 p, float size, float open) {
        float2 cell = floor(p / size), local = fract(p / size) - 0.5;
        float r = hash(cell);
        float2 jitter = (float2(hash(cell + 7.3), hash(cell + 3.1)) - 0.5) * 0.5;
        float radius = mix(0.05, 0.34, open) * (0.5 + 0.8 * r);
        return smoothstep(radius, radius * 0.35, length(local - jitter));
    }

    struct Surface { float d; float3 normal; float2 uv; };

    static Surface headSurface(float2 p, constant Scene &scene) {
        float2 q = (p - scene.head.xy) / scene.head.z;
        // El manto se inclina un poco hacia un lado, como el de un pulpo de verdad.
        float up = max(0.0, 14.0 - q.y) / 70.0;
        q.x -= up * up * 15.0 * scene.head.w;
        float2 mantle = q - float2(0, -20);
        float2 face = q - float2(0, 24);
        float a = ellipse(mantle, float2(43, 45));
        float b = ellipse(face, float2(37, 25));
        float2 u = blend(a, b, 20.0);
        // Dos bultos donde se apoyan los ojos.
        float eyes = min(length(q - float2(-20, 20)) - 15.5, length(q - float2(20, 20)) - 15.5);
        float2 v = blend(u.x, eyes, 9.0);
        float2 n = mix(mix(mantle / float2(43, 45), face / float2(37, 25), u.y), (q - float2(sign(q.x) * 20, 20)) / 17.0, v.y * 0.75);
        float len = min(length(n), 0.995);
        n = normalize(n + 1e-5) * len;
        Surface s;
        s.d = v.x * scene.head.z;
        s.normal = float3(n, sqrt(1.0 - len * len));
        s.uv = q;
        return s;
    }

    static float3 shade(float3 base, float3 normal, float d, float open, float2 uv, constant Scene &scene) {
        float3 light = normalize(float3(-0.42, -0.72, 0.62));
        float diffuse = saturate(dot(normal, light) * 0.62 + 0.42);
        float dark = scene.mood.z;
        float3 shadow = base * mix(float3(0.50, 0.46, 0.62), float3(0.30, 0.30, 0.46), dark);
        float3 glow = mix(base, float3(1.0, 0.93, 0.82), 0.20);
        float3 color = mix(shadow, glow, smoothstep(0.10, 0.98, diffuse));
        // Motas de pigmento: más abiertas cuanto más calor.
        float spots = chromatophores(uv, 6.5, open) * 0.7 + chromatophores(uv + 31.0, 11.0, open * 0.8) * 0.5;
        color = mix(color, base * float3(0.55, 0.40, 0.44), saturate(spots) * mix(0.20, 0.42, open));
        // Luz que rebota desde abajo y un filo húmedo arriba.
        float rim = pow(1.0 - normal.z, 3.0);
        color += base * rim * saturate(normal.y) * 0.35;
        color += float3(1.0, 0.96, 0.90) * rim * saturate(-normal.y) * mix(0.22, 0.16, dark);
        float3 halfway = normalize(light + float3(0, 0, 1));
        color += float3(1.0, 0.97, 0.92) * pow(saturate(dot(normal, halfway)), 42.0) * 0.20;
        return color;
    }

    static void over(thread float4 &under, float3 color, float alpha) {
        under = float4(color * alpha, alpha) + under * (1.0 - alpha);
    }

    static float4 octopus(float2 position, constant Scene &scene, constant Arm *arms, constant float4 *points) {
        float scale = scene.view.z, time = scene.view.w;
        float2 p = position / scale;
        float4 result = float4(0);
        Surface head = headSurface(p, scene);
        float dark = scene.mood.z;

        // De fuera hacia dentro: los brazos centrales quedan delante.
        const int order[8] = { 0, 7, 1, 6, 2, 5, 3, 4 };
        for (int turn = 0; turn < ARMS; turn++) {
            int index = order[turn];
            constant Arm &arm = arms[index];
            if (any(p < arm.bounds.xy) || any(p > arm.bounds.zw)) { continue; }

            constant float4 *line = points + index * POINTS;
            float best = 1e6, along = 0, radius = 1;
            float2 offset = float2(0), tangent = float2(0, 1);
            for (int i = 0; i < POINTS - 1; i++) {
                float2 a = line[i].xy, ab = line[i + 1].xy - a;
                float t = saturate(dot(p - a, ab) / dot(ab, ab));
                float2 q = p - a - ab * t;
                float r = mix(line[i].z, line[i + 1].z, t);
                float d = length(q) - r;
                if (d < best) {
                    best = d;
                    along = mix(line[i].w, line[i + 1].w, t);
                    radius = r;
                    offset = q;
                    tangent = ab;
                }
            }

            // Sombra de contacto sobre lo que queda detrás.
            float contact = smoothstep(9.0, 0.0, best) * 0.34;
            result.rgb *= 1.0 - contact * smoothstep(0.02, 0.3, along);

            float len = min(length(offset) / radius, 0.995);
            float3 normal = float3(normalize(offset + 1e-5) * len, sqrt(1.0 - len * len));
            // La raíz se funde con la cabeza y forma la membrana.
            float web = mix(16.0, 0.6, smoothstep(0.0, 0.34, along));
            float2 joined = blend(best, head.d, web);
            normal = normalize(mix(normal, head.normal, joined.y));
            float alpha = saturate(0.5 - joined.x * scale);
            if (alpha <= 0.0) { continue; }

            // Onda de color que recorre la piel de vez en cuando.
            float wave = sin(along * 7.0 - time * 1.3 + float(index) * 0.7);
            float own = arm.tint.w * smoothstep(0.10, 0.75, along);
            float3 base = mix(scene.skin.rgb, arm.tint.rgb, own);
            base *= 1.0 + wave * 0.05 * scene.mood.y;
            base = mix(base, float3(dot(base, float3(0.3, 0.5, 0.2))), arm.state.z * 0.65);
            float side = dot(offset, normalize(float2(tangent.y, -tangent.x)));
            float2 uv = mix(float2(along * 170.0, side + float(index) * 40.0), head.uv, step(0.5, joined.y));
            float3 color = shade(base, normal, joined.x, mix(scene.mood.x, 1.0, own * 0.5), uv, scene);
            color += base * arm.state.y * 0.22;

            // Ventosas: ocho por brazo, se encienden desde la punta.
            for (int k = 0; k < SUCKERS; k++) {
                float4 cup = arm.suckers[k];
                float2 q = p - cup.xy;
                float r = cup.z, d = length(q);
                if (d > r * 3.0) { continue; }
                float ring = saturate(0.5 - (d - r) * scale);
                float3 off = base * mix(0.60, 0.44, dark);
                // Hundida cuando está apagada, llena de luz cuando está encendida.
                float bowl = saturate(q.y / r * 0.5 + 0.5);
                float3 cupColor = mix(off * mix(0.75, 1.2, bowl), scene.lit.rgb * mix(1.02, 0.86, bowl), cup.w);
                float inner = saturate(0.5 - (d - r * 0.42) * scale);
                cupColor = mix(cupColor, cupColor * mix(0.72, 0.80, cup.w), inner);
                color = mix(color, cupColor, ring);
                float halo = exp(-max(0.0, d - r) * 0.9) * (1.0 - ring) * cup.w;
                color += scene.lit.rgb * halo * 0.12;
            }
            over(result, color, alpha * mix(1.0, 0.55, arm.state.z));
        }

        // Cabeza.
        float headAlpha = saturate(0.5 - head.d * scale);
        if (headAlpha > 0.0) {
            float wave = sin(head.uv.y * 0.07 + time * 1.3);
            float3 base = scene.skin.rgb * (1.0 + wave * 0.05 * scene.mood.y);
            float3 color = shade(base, head.normal, head.d, scene.mood.x, head.uv + 90.0, scene);
            for (int side = -1; side <= 1; side += 2) {
                float2 q = head.uv - float2(20.0 * side, 20.0);
                float ball = ellipse(q, float2(10.5, 9.6));
                float px = scale * scene.head.z;
                float eyeAlpha = saturate(0.5 - ball * px);
                if (eyeAlpha > 0.0) {
                    float3 eye = scene.lit.rgb * mix(0.80, 1.0, smoothstep(-9.0, 2.0, q.y));
                    // Pupila horizontal, como la de los pulpos.
                    float2 look = scene.eyes.xy * float2(3.4, 2.6);
                    float2 e = abs(q - look) - float2(3.1, 0.35);
                    float pupil = length(max(e, 0.0)) + min(max(e.x, e.y), 0.0) - 2.9;
                    eye = mix(eye, float3(0.035, 0.028, 0.045), saturate(0.5 - pupil * px));
                    float glint = length(q - look * 0.6 - float2(-3.0, -3.0)) - 1.25;
                    eye = mix(eye, float3(1.0), saturate(0.5 - glint * px) * 0.95);
                    // Párpado: baja con la calma y se inclina con el agobio.
                    float lid = mix(-10.5, 10.5, scene.eyes.z) + q.x * float(side) * -scene.eyes.w * 0.42;
                    float lidEdge = q.y - lid + q.x * q.x * 0.022;
                    float covered = saturate(0.5 - lidEdge * px);
                    float3 lidColor = shade(base * 0.92, normalize(float3(q.x * 0.05, q.y * 0.05 - 0.35, 0.8)), -5.0, 0.0, q, scene);
                    eye *= 1.0 - 0.35 * smoothstep(3.0, 0.0, lidEdge);
                    eye = mix(eye, lidColor, covered);
                    color = mix(color, eye, eyeAlpha);
                }
                // Reborde del ojo.
                float crease = smoothstep(1.6, 0.0, abs(ball - 0.6));
                color *= 1.0 - crease * 0.28;
            }
            over(result, color, headAlpha);
        }
        // Un pelo de ruido evita bandas en los degradados.
        result.rgb += (hash(position) - 0.5) / 255.0 * result.a;
        return result;
    }

    kernel void octopus_kernel(texture2d<float, access::write> target [[texture(0)]],
                               constant Scene &scene [[buffer(0)]],
                               constant Arm *arms [[buffer(1)]],
                               constant float4 *points [[buffer(2)]],
                               uint2 pixel [[thread_position_in_grid]]) {
        target.write(octopus(float2(pixel) + 0.5, scene, arms, points), pixel);
    }
    """
}
