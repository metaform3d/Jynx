// The platform C library, re-exported so apps get sin, cos, sqrt... without Foundation.
#if canImport(Glibc)
@_exported import Glibc
#elseif canImport(WASILibc)
@_exported import WASILibc
#endif

// Vectors (`Vec2`/`Vec3`/`Vec4`, `dot`, `cross`...), `Mat3`/`Mat4`/`Quat`, `Color`/`ColorF`
// and `JSON` come from CommonCore.
@_exported import CommonCore
