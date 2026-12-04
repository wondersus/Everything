use std::fs;

fn main() {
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
