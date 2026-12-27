// A Gaussian blur in two passes, one along each axis, between textures of the same size.
//
// Texture coordinates come from the pixel being drawn, not from the vertices, so that row n of
// the target always reads around row n of the source. That holds on WebGL2 too, where render
// targets are stored bottom row first.

@group(0) @binding(0) var tex: texture_2d<f32>;
@group(0) @binding(1) var samp: sampler;

/// One triangle that covers the whole target.
@vertex
fn vs_main(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f {
    return vec4f(f32(i & 1u) * 4.0 - 1.0, f32(i >> 1u) * 4.0 - 1.0, 0.0, 1.0);
}

/// 13 texels weighted for a sigma of 1.94 texels, in 7 samples: each one beside the centre falls
/// between two texels, where linear filtering adds them in the right proportion.
fn blur(position: vec2f, axis: vec2f) -> vec4f {
    let size = vec2f(textureDimensions(tex));
    let uv = position / size;
    let step = axis / size;
    return textureSample(tex, samp, uv) * 0.20579
        + (textureSample(tex, samp, uv + step * 1.40166) + textureSample(tex, samp, uv - step * 1.40166)) * 0.30114
        + (textureSample(tex, samp, uv + step * 3.28293) + textureSample(tex, samp, uv - step * 3.28293)) * 0.08681
        + (textureSample(tex, samp, uv + step * 5.18826) + textureSample(tex, samp, uv - step * 5.18826)) * 0.00915;
}

@fragment
fn fs_horizontal(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return blur(position.xy, vec2f(1.0, 0.0));
}

@fragment
fn fs_vertical(@builtin(position) position: vec4f) -> @location(0) vec4f {
    return blur(position.xy, vec2f(0.0, 1.0));
}
