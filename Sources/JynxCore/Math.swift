// The platform C library, re-exported so apps get sin, cos, sqrt... without Foundation.
#if canImport(Glibc)
@_exported import Glibc
#elseif canImport(WASILibc)
@_exported import WASILibc
#endif

public typealias Vec2 = SIMD2<Float>
public typealias Vec3 = SIMD3<Float>
public typealias Vec4 = SIMD4<Float>

@inlinable public func dot(_ a: Vec3, _ b: Vec3) -> Float { (a * b).sum() }
@inlinable public func cross(_ a: Vec3, _ b: Vec3) -> Vec3 {
    Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inlinable public func length(_ v: Vec3) -> Float { dot(v, v).squareRoot() }
@inlinable public func normalize(_ v: Vec3) -> Vec3 { v / length(v) }

/// 4x4 column-major matrix, laid out as WGSL's `mat4x4f` expects (upload it as is).
///
/// Conventions match WebGPU: right-handed world, camera looking down -Z,
/// clip-space depth 0...1. (The WebGL2 backend converts depth in the shader.)
public struct Mat4: Hashable, Sendable, BitwiseCopyable {
    public var c0, c1, c2, c3: Vec4

    public init(_ c0: Vec4, _ c1: Vec4, _ c2: Vec4, _ c3: Vec4) {
        self.c0 = c0; self.c1 = c1; self.c2 = c2; self.c3 = c3
    }

    public static let identity = Mat4(Vec4(1, 0, 0, 0), Vec4(0, 1, 0, 0), Vec4(0, 0, 1, 0), Vec4(0, 0, 0, 1))

    public static func * (m: Mat4, v: Vec4) -> Vec4 {
        m.c0 * v.x + m.c1 * v.y + m.c2 * v.z + m.c3 * v.w
    }

    public static func * (a: Mat4, b: Mat4) -> Mat4 {
        Mat4(a * b.c0, a * b.c1, a * b.c2, a * b.c3)
    }

    public static func translation(_ t: Vec3) -> Mat4 {
        Mat4(Vec4(1, 0, 0, 0), Vec4(0, 1, 0, 0), Vec4(0, 0, 1, 0), Vec4(t.x, t.y, t.z, 1))
    }

    public static func scale(_ s: Vec3) -> Mat4 {
        Mat4(Vec4(s.x, 0, 0, 0), Vec4(0, s.y, 0, 0), Vec4(0, 0, s.z, 0), Vec4(0, 0, 0, 1))
    }

    /// Rotation by `angle` radians about `axis` (right-hand rule).
    public static func rotation(angle: Float, axis: Vec3) -> Mat4 {
        let a = normalize(axis)
        let c = cos(angle), s = sin(angle), t = 1 - c
        return Mat4(
            Vec4(t * a.x * a.x + c,       t * a.x * a.y + s * a.z, t * a.x * a.z - s * a.y, 0),
            Vec4(t * a.x * a.y - s * a.z, t * a.y * a.y + c,       t * a.y * a.z + s * a.x, 0),
            Vec4(t * a.x * a.z + s * a.y, t * a.y * a.z - s * a.x, t * a.z * a.z + c,       0),
            Vec4(0, 0, 0, 1))
    }

    /// Perspective projection; `fovY` in radians. Maps -near...-far to depth 0...1.
    public static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> Mat4 {
        let f = 1 / tan(fovY / 2)
        return Mat4(
            Vec4(f / aspect, 0, 0, 0),
            Vec4(0, f, 0, 0),
            Vec4(0, 0, far / (near - far), -1),
            Vec4(0, 0, near * far / (near - far), 0))
    }

    /// View matrix for a camera at `eye` looking at `target`.
    public static func lookAt(eye: Vec3, target: Vec3, up: Vec3 = Vec3(0, 1, 0)) -> Mat4 {
        let z = normalize(eye - target)
        let x = normalize(cross(up, z))
        let y = cross(z, x)
        return Mat4(
            Vec4(x.x, y.x, z.x, 0),
            Vec4(x.y, y.y, z.y, 0),
            Vec4(x.z, y.z, z.z, 0),
            Vec4(-dot(x, eye), -dot(y, eye), -dot(z, eye), 1))
    }
}
