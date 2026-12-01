//! Flutter's embedder API. tools/bindgen.sh generates bindings.rs from the
//! flutter_embedder.h that tools/engine.sh downloads; tools/build.sh checks
//! that the committed bindings match it.

#![allow(non_upper_case_globals, non_camel_case_types, non_snake_case, dead_code, clippy::all)]

include!("flutter/bindings.rs");
