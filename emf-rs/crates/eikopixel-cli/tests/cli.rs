//! End-to-end checks over the compiled `eikopixel` binary: the exit statuses
//! and the JSON/plain output shapes.

use std::fs;
use std::path::PathBuf;
use std::process::Command;

fn binary() -> Command {
    Command::new(env!("CARGO_BIN_EXE_eikopixel"))
}

fn temp_path(name: &str) -> PathBuf {
    std::env::temp_dir().join(format!("eikopixel-cli-e2e-{}-{name}", std::process::id()))
}

fn tiny_png() -> Vec<u8> {
    eikopixel_png::encode_rgba8(
        2,
        2,
        &[
            10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150, 160,
        ],
    )
    .expect("encode")
}

#[test]
fn version_prints_the_name_and_version() {
    let output = binary().arg("--version").output().expect("run");
    assert!(output.status.success());
    let text = String::from_utf8_lossy(&output.stdout);
    assert!(text.starts_with("eikopixel "), "{text}");
    assert_eq!(output.status.code(), Some(0));
}

#[test]
fn exit_statuses_follow_ok_nonconformant_error() {
    let good = temp_path("good.png");
    fs::write(&good, tiny_png()).expect("write");
    let output = binary()
        .args(["validate", good.to_str().expect("utf8")])
        .output()
        .expect("run");
    assert_eq!(output.status.code(), Some(0));
    let text = String::from_utf8_lossy(&output.stdout);
    assert!(
        text.contains("OK (png; checks: png.structure, png.pixels)"),
        "{text}"
    );

    let mut corrupted = tiny_png();
    let last = corrupted.len() - 1;
    corrupted[last] ^= 0xff;
    let bad = temp_path("bad.png");
    fs::write(&bad, corrupted).expect("write");
    let output = binary()
        .args(["validate", bad.to_str().expect("utf8"), "--json"])
        .output()
        .expect("run");
    assert_eq!(output.status.code(), Some(1));
    let document: serde_json::Value = serde_json::from_slice(&output.stdout).expect("json output");
    assert_eq!(document["results"][0]["valid"], serde_json::json!(false));
    assert_eq!(document["results"][0]["format"], serde_json::json!("png"));

    let output = binary()
        .args(["validate", "/no/such/eikopixel-file.png"])
        .output()
        .expect("run");
    assert_eq!(output.status.code(), Some(2));

    let _ = fs::remove_file(&good);
    let _ = fs::remove_file(&bad);
}

#[test]
fn profiles_json_lists_the_profiles() {
    let output = binary().args(["profiles", "--json"]).output().expect("run");
    assert!(output.status.success());
    let document: serde_json::Value = serde_json::from_slice(&output.stdout).expect("json output");
    let profiles = document["profiles"].as_array().expect("array");
    assert!(profiles.iter().any(|p| p["name"] == "minimal"));
    assert!(profiles.iter().any(|p| p["name"] == "default"));
}
