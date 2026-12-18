// Jynx2D's one shader: textured, colored triangles in pixel coordinates (origin top-left).
// Shapes sample a white texel of the glyph atlas, so shapes and text share draw calls.
// Colors and textures hold premultiplied alpha.

struct Uniforms {
    viewport: vec2f,  // target size in pixels
    _pad: vec2f,
};

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(1) @binding(0) var tex: texture_2d<f32>;
@group(1) @binding(1) var samp: sampler;

struct VertexOut {
    @builtin(position) position: vec4f,
    @location(0) uv: vec2f,
    @location(1) color: vec4f,
};

@vertex
fn vs_main(@location(0) pos: vec2f, @location(1) uv: vec2f, @location(2) color: vec4f) -> VertexOut {
    var out: VertexOut;
    out.position = vec4f(pos.x / u.viewport.x * 2.0 - 1.0, 1.0 - pos.y / u.viewport.y * 2.0, 0.0, 1.0);
    out.uv = uv;
    out.color = color;
    return out;
}

@fragment
fn fs_main(v: VertexOut) -> @location(0) vec4f {
    return textureSample(tex, samp, v.uv) * v.color;
}
