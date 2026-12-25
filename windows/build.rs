//! Puts the icon, the version and the manifest into the exe.
fn main() {
    println!("cargo:rerun-if-env-changed=NETMET_VERSION");
    println!("cargo:rerun-if-env-changed=NETMET_UPDATE_KEY");
    println!("cargo:rerun-if-env-changed=NETMET_FEED_URL");
    println!("cargo:rerun-if-changed=NetMet.ico");
    println!("cargo:rerun-if-changed=NetMet.manifest");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() != Ok("windows") {
        return;
    }
    let version = std::env::var("NETMET_VERSION").unwrap_or_else(|_| "0.0.0".into());
    let number = version
        .split('.')
        .map(|part| part.parse::<u16>().expect("NETMET_VERSION must look like 1.2.3"))
        .chain(std::iter::repeat(0))
        .take(4)
        .fold(0, |number, part| number << 16 | u64::from(part));
    let mut resource = winresource::WindowsResource::new();
    resource
        .set_icon("NetMet.ico")
        .set_manifest_file("NetMet.manifest")
        .set_language(0x0407)
        .set("ProductName", "NetMet")
        .set("FileDescription", "NetMet")
        .set("LegalCopyright", "Copyright © 2026 Rene Leitner, GPL 3")
        .set("FileVersion", &version)
        .set("ProductVersion", &version)
        .set_version_info(winresource::VersionInfo::FILEVERSION, number)
        .set_version_info(winresource::VersionInfo::PRODUCTVERSION, number);
    resource.compile().expect("could not compile the resources");
}
