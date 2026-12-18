fn main() {
    println!("cargo:rerun-if-changed=native/macos.m");
    println!("cargo:rerun-if-changed=native/shortcut.m");
    println!("cargo:rerun-if-changed=native/pasteboard.m");
    println!("cargo:rerun-if-changed=native/output.m");
    println!("cargo:rerun-if-changed=native/pasteboard.h");
    cc::Build::new()
        .file("native/macos.m")
        .file("native/shortcut.m")
        .file("native/pasteboard.m")
        .file("native/output.m")
        .flag("-fobjc-arc")
        .flag("-fblocks")
        .compile("murmur_native");
    for framework in [
        "AppKit",
        "AVFoundation",
        "CoreAudio",
        "ApplicationServices",
        "CoreGraphics",
        "Carbon",
        "Security",
    ] {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
    tauri_build::build();
}
