use std::fs;

fn main() {
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rustc-cdylib-link-arg=-Wl,-install_name,@rpath/libeverything_native.dylib");
    }
    let path = "../Resources/Info.plist";
    println!("cargo:rerun-if-changed={path}");
    let info = fs::read_to_string(path).expect("read app Info.plist");
    let version = info
        .split_once("<key>CFBundleShortVersionString</key>")
        .unwrap()
        .1
        .split_once("<string>")
        .unwrap()
        .1
        .split_once("</string>")
        .unwrap()
        .0;
    println!("cargo:rustc-env=EVERYTHING_VERSION={version}");
}
