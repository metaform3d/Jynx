// swift-tools-version:6.3
import PackageDescription

// wgpu-native is downloaded by Scripts/fetch-wgpu.sh (native builds only).
let wgpuLib = Context.packageDirectory + "/Vendor/wgpu-native/lib"
let linuxOnly = TargetDependencyCondition.when(platforms: [.linux])
let wasiOnly = TargetDependencyCondition.when(platforms: [.wasi])

let package = Package(
    name: "Jynx",
    products: [
        .library(name: "Jynx", targets: ["Jynx"]),
        .plugin(name: "JynxShaders", targets: ["JynxShaders"]),
        .executable(name: "HelloTriangle", targets: ["HelloTriangle"]),
        .executable(name: "SpinningCube", targets: ["SpinningCube"]),
        .executable(name: "ClickCounter", targets: ["ClickCounter"]),
        .executable(name: "CanvasDemo", targets: ["CanvasDemo"]),
        .executable(name: "UIDemo", targets: ["UIDemo"]),
        .executable(name: "AppViewDemo", targets: ["AppViewDemo"]),
        .executable(name: "SpriteDemo", targets: ["SpriteDemo"]),
        .executable(name: "AudioDemo", targets: ["AudioDemo"]),
        .library(name: "JynxUI2", targets: ["JynxUI2"]),
        .executable(name: "UI2Demo", targets: ["UI2Demo"]),
        .executable(name: "UI2ListDemo", targets: ["UI2ListDemo"]),
        .executable(name: "UI2CalendarDemo", targets: ["UI2CalendarDemo"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftwasm/JavaScriptKit", exact: "0.65.0"),
        .package(path: "../CommonCore"),
    ],
    targets: [
        // Platform-free basics: time, input events, app configuration. Re-exports CommonCore
        // (maths, vectors, Mat4, Color, JSON, Random, animation), a sister package shared with LCommon.
        .target(name: "JynxCore", dependencies: [.product(name: "CommonCore", package: "CommonCore")]),

        // C APIs for the native backend.
        .systemLibrary(name: "CWGPU", path: "Sources/CWGPU"),
        .systemLibrary(name: "CSDL3", path: "Sources/CSDL3"),  // apt: libsdl3-dev

        // Watches the mouse on Wayland, for a bug in SDL. (libsdl3-dev brings libwayland-dev.)
        .target(name: "CJynxWayland", linkerSettings: [.linkedLibrary("wayland-client", .when(platforms: [.linux]))]),

        // WebGPU-shaped GPU API. Backend picked at compile time:
        // wgpu-native on Linux, the browser's WebGPU on WASI.
        .target(
            name: "JynxGPU",
            dependencies: [
                "JynxCore",
                .target(name: "CWGPU", condition: linuxOnly),
                .product(name: "JavaScriptKit", package: "JavaScriptKit", condition: wasiOnly),
                .product(name: "JavaScriptEventLoop", package: "JavaScriptKit", condition: wasiOnly),
            ],
            linkerSettings: [
                .unsafeFlags(["-L\(wgpuLib)", "-Xlinker", "-rpath", "-Xlinker", wgpuLib], .when(platforms: [.linux])),
            ]
        ),

        // stb_truetype and the built-in font (Noto Sans subset, OFL).
        .target(name: "CJynxText", cSettings: [.unsafeFlags(["-w"])]),

        // stb_image: PNG and JPEG decoding.
        .target(name: "CJynxImage", cSettings: [.unsafeFlags(["-w"])]),

        // Immediate-mode 2D drawing: shapes, paths, images, sprites, text.
        .target(name: "Jynx2D", dependencies: ["JynxCore", "JynxGPU", "CJynxText", "CJynxImage"], plugins: ["JynxShaders"]),

        // stb_vorbis: Ogg Vorbis decoding (native only: browsers decode audio themselves).
        .target(name: "CJynxAudio", cSettings: [.unsafeFlags(["-w"]), .define("STB_VORBIS_NO_STDIO")]),

        // Sound: decoded files and tones played through groups, with envelopes. SDL3 audio
        // with a Swift mixer natively, Web Audio in the browser.
        .target(
            name: "JynxAudio",
            dependencies: [
                "JynxCore",
                .target(name: "CSDL3", condition: linuxOnly),
                .target(name: "CJynxAudio", condition: linuxOnly),
                .product(name: "JavaScriptKit", package: "JavaScriptKit", condition: wasiOnly),
                .product(name: "JavaScriptEventLoop", package: "JavaScriptKit", condition: wasiOnly),
            ]
        ),

        // Retained UI: a node tree with layout, controls, focus and @Observable-driven updates.
        .target(name: "JynxUI", dependencies: ["JynxCore", "JynxGPU", "Jynx2D"]),

        // App/game entry points and the platform run loops (SDL3 native, requestAnimationFrame web).
        .target(
            name: "Jynx",
            dependencies: [
                "JynxCore",
                "JynxGPU",
                "Jynx2D",
                "JynxUI",
                "JynxAudio",
                .target(name: "CSDL3", condition: linuxOnly),
                .target(name: "CJynxWayland", condition: linuxOnly),
                .product(name: "JavaScriptKit", package: "JavaScriptKit", condition: wasiOnly),
                .product(name: "JavaScriptEventLoop", package: "JavaScriptKit", condition: wasiOnly),
            ]
        ),

        // Experiment: a simpler UI system meant to replace JynxUI. See its DESIGN.md.
        .target(name: "JynxUI2", dependencies: ["Jynx"], exclude: ["DESIGN.md"]),
        .executableTarget(name: "UI2Demo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/UI2Demo"),
        .executableTarget(name: "UI2ListDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/UI2ListDemo"),
        .executableTarget(name: "UI2CalendarDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/UI2CalendarDemo"),
        .testTarget(name: "JynxUI2Tests", dependencies: ["Jynx", "JynxUI2"]),

        // .wgsl files -> ShaderSource with WGSL + GLSL (via naga) for WebGL2. Runs on the build machine.
        .executableTarget(name: "JynxShaderTool"),
        .plugin(name: "JynxShaders", capability: .buildTool(), dependencies: ["JynxShaderTool"]),

        .executableTarget(name: "HelloTriangle", dependencies: ["Jynx"], path: "Examples/HelloTriangle", plugins: ["JynxShaders"]),
        .executableTarget(name: "SpinningCube", dependencies: ["Jynx"], path: "Examples/SpinningCube", plugins: ["JynxShaders"]),
        .executableTarget(name: "ClickCounter", dependencies: ["Jynx"], path: "Examples/ClickCounter", plugins: ["JynxShaders"]),

        .executableTarget(name: "CanvasDemo", dependencies: ["Jynx"], path: "Examples/CanvasDemo", plugins: ["JynxShaders"]),

        .testTarget(name: "JynxCoreTests", dependencies: ["JynxCore"]),
        .executableTarget(name: "UIDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/UIDemo"),
        .executableTarget(name: "AppViewDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/AppViewDemo", plugins: ["JynxShaders"]),
        .executableTarget(name: "SpriteDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/SpriteDemo", exclude: ["Assets"]),
        .testTarget(name: "Jynx2DTests", dependencies: ["Jynx2D"]),
        .testTarget(name: "JynxUITests", dependencies: ["JynxUI"]),
        .executableTarget(name: "AudioDemo", dependencies: ["Jynx", "JynxUI2"], path: "Examples/AudioDemo", exclude: ["Assets"]),
        .testTarget(name: "JynxAudioTests", dependencies: ["JynxAudio"], exclude: ["Fixtures"]),
        .testTarget(name: "JynxTests", dependencies: ["Jynx"]),
    ]
)
