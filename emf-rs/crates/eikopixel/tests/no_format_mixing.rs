//! Structural dependency guard for the workspace's crate roles: a format
//! model may depend only on its own super-model (never another format model),
//! and a super-model imports nothing format-specific. Enforced by reading the
//! sibling manifests at test time so a stray dependency fails loudly; the
//! full workspace graph is checked by `script/check_dep_direction`.
use std::fs;
use std::path::{Path, PathBuf};

const CRATES: &[&str] = &[
    "claricle-emf",
    "claricle-png",
    "claricle-dib",
    "eikopixel",
    "emf-ffi",
];

fn crate_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR"))
        .parent()
        .expect("crate under workspace crates/")
        .to_path_buf()
}

fn manifest(crate_name: &str) -> String {
    fs::read_to_string(crate_root().join(crate_name).join("Cargo.toml"))
        .unwrap_or_else(|error| panic!("{crate_name} manifest readable: {error}"))
}

fn declared_deps(crate_name: &str) -> Vec<String> {
    let text = manifest(crate_name);
    let mut deps = Vec::new();
    for line in text.lines() {
        let Some(key) = line.split('=').next().map(str::trim) else {
            continue;
        };
        if CRATES.contains(&key) {
            deps.push(key.to_string());
        }
    }
    deps
}

#[test]
fn super_model_imports_nothing_format_specific() {
    let deps = declared_deps("eikopixel");
    assert!(
        deps.is_empty(),
        "eikopixel must not depend on a format crate; found {deps:?}"
    );
}

#[test]
fn png_model_depends_only_on_its_super_model() {
    let deps = declared_deps("claricle-png");
    assert_eq!(deps, vec!["eikopixel".to_string()]);
}

#[test]
fn dib_model_depends_only_on_its_super_model() {
    let deps = declared_deps("claricle-dib");
    assert_eq!(deps, vec!["eikopixel".to_string()]);
}

#[test]
fn format_models_do_not_import_another_format_model() {
    for sibling in [
        "claricle-emf",
        "claricle-png",
        "claricle-dib",
        "eikopixel",
        "emf-ffi",
    ] {
        let deps = declared_deps(sibling);
        let both = deps.contains(&"claricle-png".to_string())
            && deps.contains(&"claricle-dib".to_string());
        assert!(
            !both,
            "{sibling} must not import both bitmap formats; found {deps:?}"
        );
    }
    let emf = declared_deps("claricle-emf");
    assert!(
        emf.iter()
            .all(|dep| dep != "claricle-png" && dep != "claricle-dib"),
        "claricle-emf must not depend on another format model; found {emf:?}"
    );
}
