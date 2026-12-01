//! Link Flutter's engine from FLUTTER_ENGINE_DIR, which tools/build.sh sets to
//! the engine for the build mode. The add-on ships the engine beside the
//! embedder, so the embedder looks for it in its own folder.

fn main() {
    println!("cargo::rerun-if-env-changed=FLUTTER_ENGINE_DIR");
    let dir =
        std::env::var("FLUTTER_ENGINE_DIR").expect("set FLUTTER_ENGINE_DIR to the folder holding libflutter_engine.so");
    println!("cargo::rustc-link-search=native={dir}");
    println!("cargo::rustc-link-lib=dylib=flutter_engine");
    println!("cargo::rustc-link-arg=-Wl,-rpath,$ORIGIN");
}
