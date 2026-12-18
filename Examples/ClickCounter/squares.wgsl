struct Uniforms { halfSize: vec2f, pulse: f32, _pad: f32 };
@group(0) @binding(0) var<uniform> u: Uniforms;

struct VertexOut {
    @builtin(position) position: vec4f,
    @location(0) color: vec3f,
};

// One unit quad, drawn once per square (instance) at that square's center and color.
@vertex
fn vs_main(@location(0) corner: vec2f, @location(1) center: vec2f, @location(2) color: vec3f) -> VertexOut {
    let scale = 1.0 + 0.35 * u.pulse;
    var out: VertexOut;
    out.position = vec4f(center + corner * 2.0 * u.halfSize * scale, 0.0, 1.0);
    out.color = color + vec3f(0.35 * u.pulse);
    return out;
}

@fragment
fn fs_main(@location(0) color: vec3f) -> @location(0) vec4f {
    return vec4f(color, 1.0);
}
