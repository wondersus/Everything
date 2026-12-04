fn main() {
    cc::Build::new()
        .file("src/mac_properties.c")
        .compile("everything_properties");
    println!("cargo:rerun-if-changed=src/mac_properties.c");
    println!("cargo:rustc-link-lib=framework=CoreServices");
    println!("cargo:rustc-link-lib=framework=CoreFoundation");
}
