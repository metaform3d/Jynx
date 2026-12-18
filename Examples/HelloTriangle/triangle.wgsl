struct Uniforms { angle: f32, aspect: f32, _pad: vec2f };
@group(0) @binding(0) var<uniform> u: Uniforms;

struct VertexOut {
    @builtin(position) position: vec4f,
    @location(0) color: vec3f,
};

@vertex
fn vs_main(@location(0) pos: vec2f, @location(1) color: vec3f) -> VertexOut {
    let c = cos(u.angle);
    let s = sin(u.angle);
    let p = vec2f(pos.x * c - pos.y * s, pos.x * s + pos.y * c);
    var out: VertexOut;
    out.position = vec4f(p.x / u.aspect, p.y, 0.0, 1.0);
    out.color = color;
    return out;
}

@fragment
fn fs_main(@location(0) color: vec3f) -> @location(0) vec4f {
    return vec4f(color, 1.0);
}
