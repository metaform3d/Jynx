#if os(Linux)
import Glibc

/// Undoes environment changes that programs inherit when started from an editor
/// (VSCodium / VS Code, e.g. via F5). They affect the system GTK that SDL3 loads (via libdecor)
/// to draw window title bars on Wayland.
func repairLaunchEnvironment() {
    repairElectronEnvironment()
    repairSnapEnvironment()
}

/// Electron apps set XDG_CURRENT_DESKTOP=Unity for their own tray icons and keep the real
/// value in ORIGINAL_XDG_CURRENT_DESKTOP. Under "Unity", GTK puts the title-bar buttons on
/// the left, unlike every other window on a GNOME desktop.
private func repairElectronEnvironment() {
    guard let original = getenv("ORIGINAL_XDG_CURRENT_DESKTOP") else { return }
    let value = String(cString: original)
    if value.isEmpty { unsetenv("XDG_CURRENT_DESKTOP") } else { setenv("XDG_CURRENT_DESKTOP", value, 1) }
}

/// Programs started from a snap-packaged editor inherit the snap's GTK, GIO and XDG paths.
/// With those, GTK draws no title bar, or crashes on a settings-schema mismatch.
/// This undoes the leak, but only when this program is not itself running inside a snap.
private func repairSnapEnvironment() {
    guard let snapValue = getenv("SNAP") else { return }
    let snap = String(cString: snapValue)
    guard !snap.isEmpty, !executablePath().hasPrefix(snap + "/") else { return }

    // The editor snaps keep the original values as NAME_VSCODE_SNAP_ORIG.
    let suffix = "_VSCODE_SNAP_ORIG"
    var restores: [(name: String, value: String)] = []
    var entry = environ
    while let pointer = entry.pointee {
        let pair = String(cString: pointer)
        if let equals = pair.firstIndex(of: "=") {
            let key = pair[..<equals]
            if key.hasSuffix(suffix) {
                restores.append((String(key.dropLast(suffix.count)), String(pair[pair.index(after: equals)...])))
            }
        }
        entry += 1
    }
    for (name, value) in restores {
        if value.isEmpty { unsetenv(name) } else { setenv(name, value, 1) }
    }

    unsetenv("SNAP")  // otherwise GTK's image loader assumes it is confined
    // GDK_BACKEND=x11 is the editor's own setting; libdecor needs GTK's Wayland backend.
    unsetenv("GDK_BACKEND")
    for name in ["GTK_PATH", "GTK_EXE_PREFIX", "GTK_IM_MODULE_FILE", "GIO_MODULE_DIR",
                 "GDK_PIXBUF_MODULE_FILE", "GDK_PIXBUF_MODULEDIR", "GSETTINGS_SCHEMA_DIR",
                 "LOCPATH", "XDG_DATA_HOME"] {
        if let value = getenv(name), String(cString: value).contains("/snap/") {
            unsetenv(name)
        }
    }
}

private func executablePath() -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    let length = readlink("/proc/self/exe", &buffer, buffer.count - 1)
    guard length > 0 else { return "" }
    return String(decoding: buffer[..<length].map { UInt8(bitPattern: $0) }, as: UTF8.self)
}
#endif
