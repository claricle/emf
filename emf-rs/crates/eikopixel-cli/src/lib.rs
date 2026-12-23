//! `eikopixel` — the raster-family command: validate PNG and DIB streams
//! against the checks the eikopixel model crates provide.
//!
//! Exit codes: 0 every file is conformant, 1 at least one file is
//! nonconformant, 2 an operational error (bad usage, unknown profile,
//! unreadable file, or a file that is neither PNG nor DIB).

use std::fs;
use std::io::Write;

use serde_json::{json, Value};

pub mod profiles;

use profiles::Profile;
pub use profiles::PROFILES;

/// Exit status: every file is conformant.
pub const EXIT_OK: i32 = 0;
/// Exit status: at least one file is nonconformant.
pub const EXIT_NONCONFORMANT: i32 = 1;
/// Exit status: operational error.
pub const EXIT_ERROR: i32 = 2;

pub const VERSION: &str = env!("CARGO_PKG_VERSION");

const USAGE: &str = "\
Usage:
  eikopixel validate FILE... [--profile NAME] [--json]
  eikopixel profiles [--json]
  eikopixel --version
  eikopixel --help";

const HELP: &str = "\
eikopixel — validate PNG and DIB raster streams

Usage:
  eikopixel validate FILE... [--profile NAME] [--json]
  eikopixel profiles [--json]
  eikopixel --version
  eikopixel --help

Commands:
  validate   Validate PNG and DIB files and report the checks that ran
  profiles   List the validation profiles

Options:
  --profile NAME   Add the named profile's PNG chunk policy to the checks
  --json           Emit the report as JSON
  -V, --version    Print the version
  -h, --help       Print this help

Checks:
  png.structure   PNG signature, chunk framing and CRCs, IHDR fields and
                  position, IEND position, IDAT contiguity, PLTE rules
  png.pixels      zlib pixel stream, scanline filters and row lengths
  png.profile     named profile chunk policy: required and prohibited chunks
  dib.structure   DIB header zoo, and header and palette bounds
  dib.pixels      DIB pixel decode (RLE8/RLE4/BI_RGB/BI_BITFIELDS); an embedded
                  BI_PNG payload is decoded with the PNG model
  dib.profile     warning only: profiles define PNG chunk rules and do not
                  apply to DIB files

Exit status:
  0  every file is conformant
  1  at least one file is nonconformant
  2  operational error: bad usage, unknown profile, unreadable file, or a
     file that is neither PNG nor DIB";

/// The format detected from a file's bytes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Png,
    Dib,
}

impl Format {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Png => "png",
            Self::Dib => "dib",
        }
    }
}

/// One check the validator ran on a file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Check {
    pub id: &'static str,
    pub passed: bool,
}

/// One finding. `severity` is `"error"` (fails conformance) or `"warning"`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Diagnostic {
    pub severity: &'static str,
    pub check: &'static str,
    pub message: String,
}

impl Diagnostic {
    fn error(check: &'static str, message: impl Into<String>) -> Self {
        Self {
            severity: "error",
            check,
            message: message.into(),
        }
    }

    fn warning(check: &'static str, message: impl Into<String>) -> Self {
        Self {
            severity: "warning",
            check,
            message: message.into(),
        }
    }
}

/// The validation report for one file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileReport {
    pub file: String,
    pub format: Option<Format>,
    pub profile: Option<String>,
    pub checks: Vec<Check>,
    pub diagnostics: Vec<Diagnostic>,
    /// An operational error: the file could not be read, or its bytes are
    /// neither PNG nor DIB.
    pub error: Option<String>,
}

impl FileReport {
    /// A file is valid when no operational error occurred and no
    /// error-severity diagnostic was recorded.
    pub fn valid(&self) -> bool {
        self.error.is_none()
            && !self
                .diagnostics
                .iter()
                .any(|diagnostic| diagnostic.severity == "error")
    }
}

/// Detect PNG or DIB from a file's bytes.
pub fn detect(bytes: &[u8]) -> Option<Format> {
    if bytes.len() >= 8 && bytes[..8] == eikopixel_png::SIGNATURE {
        Some(Format::Png)
    } else if eikopixel_dib::DibHeader::parse(bytes).is_ok() {
        Some(Format::Dib)
    } else {
        None
    }
}

fn has_chunk(png: &eikopixel_png::Png, kind: &str) -> bool {
    png.chunks
        .iter()
        .any(|chunk| chunk.kind.as_slice() == kind.as_bytes())
}

fn check_png_profile(
    png: &eikopixel_png::Png,
    profile: &Profile,
    diagnostics: &mut Vec<Diagnostic>,
) -> bool {
    let mut passed = true;
    for kind in profile.required_chunks {
        if !has_chunk(png, kind) {
            passed = false;
            diagnostics.push(Diagnostic::error(
                "png.profile",
                format!("missing required chunk: {kind}"),
            ));
        }
    }
    for kind in profile.prohibited_chunks {
        if has_chunk(png, kind) {
            passed = false;
            diagnostics.push(Diagnostic::error(
                "png.profile",
                format!("prohibited chunk present: {kind}"),
            ));
        }
    }
    passed
}

fn validate_png(bytes: &[u8], profile: Option<&Profile>, report: &mut FileReport) {
    let png = match eikopixel_png::Png::decode(bytes) {
        Ok(png) => {
            report.checks.push(Check {
                id: "png.structure",
                passed: true,
            });
            png
        }
        Err(error) => {
            report.checks.push(Check {
                id: "png.structure",
                passed: false,
            });
            report
                .diagnostics
                .push(Diagnostic::error("png.structure", error.to_string()));
            return;
        }
    };

    match eikopixel_png::surface::surface(&png) {
        Ok(_) => report.checks.push(Check {
            id: "png.pixels",
            passed: true,
        }),
        Err(error) => {
            report.checks.push(Check {
                id: "png.pixels",
                passed: false,
            });
            report
                .diagnostics
                .push(Diagnostic::error("png.pixels", error.to_string()));
        }
    }

    if let Some(profile) = profile {
        let passed = check_png_profile(&png, profile, &mut report.diagnostics);
        report.checks.push(Check {
            id: "png.profile",
            passed,
        });
    }
}

fn dib_pixels_check(bytes: &[u8], info: &eikopixel_dib::BitmapInfoHeader) -> DibPixels {
    match info.compression {
        eikopixel_dib::BI_RLE8 => {
            if eikopixel_dib::decode_rle8(bytes, None).is_some() {
                DibPixels::Valid
            } else {
                DibPixels::Invalid("BI_RLE8 pixel stream did not decode".to_string())
            }
        }
        eikopixel_dib::BI_RLE4 => {
            if eikopixel_dib::decode_rle4(bytes, None).is_some() {
                DibPixels::Valid
            } else {
                DibPixels::Invalid("BI_RLE4 pixel stream did not decode".to_string())
            }
        }
        _ => match eikopixel_dib::decode(bytes, None, None) {
            Some(eikopixel_dib::Decoded::Rgba(_)) => DibPixels::Valid,
            Some(eikopixel_dib::Decoded::Png(payload)) => {
                match eikopixel_png::Png::decode(&payload) {
                    Ok(_) => DibPixels::Valid,
                    Err(error) => DibPixels::Invalid(format!(
                        "embedded BI_PNG payload is not a valid PNG: {error}"
                    )),
                }
            }
            Some(eikopixel_dib::Decoded::Jpeg(_)) => DibPixels::OpaqueJpeg,
            None => DibPixels::Invalid(format!(
                "pixel decode failed (compression {}, {} bpp)",
                info.compression, info.bit_count
            )),
        },
    }
}

enum DibPixels {
    Valid,
    OpaqueJpeg,
    Invalid(String),
}

fn validate_dib(bytes: &[u8], profile: Option<&Profile>, report: &mut FileReport) {
    if let Some(profile) = profile {
        report.diagnostics.push(Diagnostic::warning(
            "dib.profile",
            format!(
                "profile '{}' defines PNG chunk rules and is not applied to DIB files",
                profile.name
            ),
        ));
    }

    let image = match eikopixel_dib::DibImage::parse(bytes) {
        Ok(image) => {
            report.checks.push(Check {
                id: "dib.structure",
                passed: true,
            });
            image
        }
        Err(error) => {
            report.checks.push(Check {
                id: "dib.structure",
                passed: false,
            });
            report
                .diagnostics
                .push(Diagnostic::error("dib.structure", error.to_string()));
            return;
        }
    };

    let info = image.header.info_fields();
    match dib_pixels_check(bytes, &info) {
        DibPixels::Valid => report.checks.push(Check {
            id: "dib.pixels",
            passed: true,
        }),
        DibPixels::OpaqueJpeg => {
            report.checks.push(Check {
                id: "dib.pixels",
                passed: true,
            });
            report.diagnostics.push(Diagnostic::warning(
                "dib.pixels",
                "BI_JPEG payload carried opaque; no JPEG model is available to verify it",
            ));
        }
        DibPixels::Invalid(message) => {
            report.checks.push(Check {
                id: "dib.pixels",
                passed: false,
            });
            report
                .diagnostics
                .push(Diagnostic::error("dib.pixels", message));
        }
    }
}

/// Validate one file: read it, detect PNG or DIB from its bytes, and run the
/// checks that exist for that format.
pub fn validate_file(path: &str, profile: Option<&Profile>) -> FileReport {
    let mut report = FileReport {
        file: path.to_string(),
        format: None,
        profile: profile.map(|profile| profile.name.to_string()),
        checks: Vec::new(),
        diagnostics: Vec::new(),
        error: None,
    };

    let bytes = match fs::read(path) {
        Ok(bytes) => bytes,
        Err(error) => {
            report.error = Some(format!("cannot read file: {error}"));
            return report;
        }
    };

    match detect(&bytes) {
        Some(Format::Png) => {
            report.format = Some(Format::Png);
            validate_png(&bytes, profile, &mut report);
        }
        Some(Format::Dib) => {
            report.format = Some(Format::Dib);
            validate_dib(&bytes, profile, &mut report);
        }
        None => {
            report.error = Some(
                "unrecognized format: not a PNG signature and not a known DIB header".to_string(),
            );
        }
    }

    report
}

/// Overall exit code for a set of reports.
pub fn exit_code(reports: &[FileReport]) -> i32 {
    if reports.iter().any(|report| report.error.is_some()) {
        EXIT_ERROR
    } else if reports.iter().any(|report| !report.valid()) {
        EXIT_NONCONFORMANT
    } else {
        EXIT_OK
    }
}

fn report_json(report: &FileReport) -> Value {
    let checks: Vec<Value> = report
        .checks
        .iter()
        .map(|check| json!({ "id": check.id, "passed": check.passed }))
        .collect();
    let diagnostics: Vec<Value> = report
        .diagnostics
        .iter()
        .map(|diagnostic| {
            json!({
                "severity": diagnostic.severity,
                "check": diagnostic.check,
                "message": diagnostic.message,
            })
        })
        .collect();
    let mut object = serde_json::Map::new();
    object.insert("file".to_string(), json!(report.file));
    object.insert(
        "format".to_string(),
        match report.format {
            Some(format) => json!(format.as_str()),
            None => Value::Null,
        },
    );
    object.insert("valid".to_string(), json!(report.valid()));
    object.insert("profile".to_string(), json!(report.profile));
    object.insert("checks".to_string(), Value::Array(checks));
    object.insert("diagnostics".to_string(), Value::Array(diagnostics));
    if let Some(error) = &report.error {
        object.insert("error".to_string(), json!(error));
    }
    Value::Object(object)
}

fn render_validate_json(reports: &[FileReport]) -> Value {
    let results: Vec<Value> = reports.iter().map(report_json).collect();
    json!({
        "tool": "eikopixel",
        "version": VERSION,
        "results": results,
    })
}

fn render_validate_text(reports: &[FileReport], out: &mut dyn Write) {
    for report in reports {
        let format = report.format.map_or("unknown", Format::as_str);
        if let Some(error) = &report.error {
            let _ = writeln!(out, "{}: ERROR ({format}): {error}", report.file);
            continue;
        }
        let status = if report.valid() {
            "OK"
        } else {
            "NONCONFORMANT"
        };
        let checks: Vec<&str> = report.checks.iter().map(|check| check.id).collect();
        let _ = writeln!(
            out,
            "{}: {status} ({format}; checks: {})",
            report.file,
            checks.join(", ")
        );
        for diagnostic in &report.diagnostics {
            let _ = writeln!(
                out,
                "  {} [{}]: {}",
                diagnostic.severity, diagnostic.check, diagnostic.message
            );
        }
    }
}

struct ValidateArgs {
    files: Vec<String>,
    profile: Option<String>,
    json: bool,
}

enum ParseError {
    Help,
    Usage(String),
}

fn parse_validate_args(args: &[String]) -> Result<ValidateArgs, ParseError> {
    let mut files = Vec::new();
    let mut profile: Option<String> = None;
    let mut json = false;
    let mut index = 0;
    while index < args.len() {
        let arg = args[index].as_str();
        if arg == "-h" || arg == "--help" {
            return Err(ParseError::Help);
        } else if arg == "--json" {
            json = true;
        } else if arg == "--profile" {
            index += 1;
            match args.get(index) {
                Some(value) if !value.is_empty() => profile = Some(value.clone()),
                _ => return Err(ParseError::Usage("--profile requires a NAME".to_string())),
            }
        } else if let Some(value) = arg.strip_prefix("--profile=") {
            if value.is_empty() {
                return Err(ParseError::Usage("--profile requires a NAME".to_string()));
            }
            profile = Some(value.to_string());
        } else if arg == "--" {
            files.extend(args[index + 1..].iter().cloned());
            break;
        } else if arg.starts_with('-') {
            return Err(ParseError::Usage(format!("unknown option: {arg}")));
        } else {
            files.push(arg.to_string());
        }
        index += 1;
    }
    if files.is_empty() {
        return Err(ParseError::Usage("no files given".to_string()));
    }
    Ok(ValidateArgs {
        files,
        profile,
        json,
    })
}

fn run_validate(args: &[String], out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    let parsed = match parse_validate_args(args) {
        Ok(parsed) => parsed,
        Err(ParseError::Help) => {
            let _ = out.write_all(HELP.as_bytes());
            return EXIT_OK;
        }
        Err(ParseError::Usage(message)) => {
            let _ = writeln!(err, "eikopixel validate: {message}");
            let _ = writeln!(err, "{USAGE}");
            return EXIT_ERROR;
        }
    };

    let profile = match parsed.profile.as_deref() {
        None => None,
        Some(name) => match profiles::find_profile(name) {
            Some(profile) => Some(profile),
            None => {
                let names: Vec<&str> = profiles::PROFILES.iter().map(|p| p.name).collect();
                let _ = writeln!(err, "eikopixel validate: unknown profile '{name}'");
                let _ = writeln!(err, "available profiles: {}", names.join(", "));
                return EXIT_ERROR;
            }
        },
    };

    let reports: Vec<FileReport> = parsed
        .files
        .iter()
        .map(|file| validate_file(file, profile))
        .collect();

    if parsed.json {
        let document = render_validate_json(&reports);
        if let Ok(text) = serde_json::to_string_pretty(&document) {
            let _ = writeln!(out, "{text}");
        }
    } else {
        render_validate_text(&reports, out);
    }

    exit_code(&reports)
}

fn run_profiles(args: &[String], out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    let mut json = false;
    for arg in args {
        match arg.as_str() {
            "-h" | "--help" => {
                let _ = out.write_all(HELP.as_bytes());
                return EXIT_OK;
            }
            "--json" => json = true,
            other => {
                let _ = writeln!(err, "eikopixel profiles: unknown option: {other}");
                let _ = writeln!(err, "{USAGE}");
                return EXIT_ERROR;
            }
        }
    }

    if json {
        let profiles: Vec<Value> = PROFILES
            .iter()
            .map(|profile| {
                json!({
                    "name": profile.name,
                    "title": profile.title,
                    "description": profile.description,
                    "required_chunks": profile.required_chunks,
                    "optional_chunks": profile.optional_chunks,
                    "prohibited_chunks": profile.prohibited_chunks,
                })
            })
            .collect();
        let document = json!({ "profiles": profiles });
        if let Ok(text) = serde_json::to_string_pretty(&document) {
            let _ = writeln!(out, "{text}");
        }
    } else {
        for profile in PROFILES {
            let _ = writeln!(
                out,
                "{} — {}: {}",
                profile.name, profile.title, profile.description
            );
            let _ = writeln!(out, "  required: {}", profile.required_chunks.join(" "));
            let prohibited = if profile.prohibited_chunks.is_empty() {
                "(none)".to_string()
            } else {
                profile.prohibited_chunks.join(" ")
            };
            let _ = writeln!(out, "  prohibited: {prohibited}");
        }
    }
    EXIT_OK
}

/// Run the `eikopixel` command over `args` (without the program name).
pub fn run(args: &[String], out: &mut dyn Write, err: &mut dyn Write) -> i32 {
    let Some(command) = args.first().map(String::as_str) else {
        let _ = writeln!(err, "{USAGE}");
        return EXIT_ERROR;
    };
    match command {
        "-h" | "--help" => {
            let _ = out.write_all(HELP.as_bytes());
            EXIT_OK
        }
        "-V" | "--version" => {
            let _ = writeln!(out, "eikopixel {VERSION}");
            EXIT_OK
        }
        "validate" => run_validate(&args[1..], out, err),
        "profiles" => run_profiles(&args[1..], out, err),
        other => {
            let _ = writeln!(err, "eikopixel: unknown command '{other}'");
            let _ = writeln!(err, "{USAGE}");
            EXIT_ERROR
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tiny_png() -> Vec<u8> {
        eikopixel_png::encode_rgba8(
            2,
            2,
            &[
                255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255,
            ],
        )
        .expect("encode")
    }

    fn tiny_dib() -> Vec<u8> {
        let header = eikopixel_dib::BitmapInfoHeader {
            header_size: 40,
            width: 2,
            height: 2,
            planes: 1,
            bit_count: 32,
            compression: 0,
            image_size: 0,
            x_ppm: 0,
            y_ppm: 0,
            clr_used: 0,
            clr_important: 0,
        };
        let mut dib = header.serialize().to_vec();
        dib.extend_from_slice(&[0u8; 16]);
        dib
    }

    #[test]
    fn detects_png_and_dib_from_bytes() {
        assert_eq!(detect(&tiny_png()), Some(Format::Png));
        assert_eq!(detect(&tiny_dib()), Some(Format::Dib));
        assert_eq!(detect(b"not an image"), None);
        assert_eq!(detect(&[]), None);
    }

    #[test]
    fn valid_png_passes_structure_and_pixels() {
        let bytes = tiny_png();
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-test-{}.png", std::process::id()));
        fs::write(&path, &bytes).expect("write");
        let report = validate_file(path.to_str().expect("utf8"), None);
        let _ = fs::remove_file(&path);
        assert!(report.valid(), "{report:?}");
        assert_eq!(
            report.checks.iter().map(|c| c.id).collect::<Vec<_>>(),
            vec!["png.structure", "png.pixels"]
        );
    }

    #[test]
    fn corrupt_png_fails_structure() {
        let mut bytes = tiny_png();
        let last = bytes.len() - 1;
        bytes[last] ^= 0xff;
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-bad-{}.png", std::process::id()));
        fs::write(&path, &bytes).expect("write");
        let report = validate_file(path.to_str().expect("utf8"), None);
        let _ = fs::remove_file(&path);
        assert!(!report.valid());
        assert_eq!(
            report.checks,
            vec![Check {
                id: "png.structure",
                passed: false
            }]
        );
        assert_eq!(report.diagnostics[0].check, "png.structure");
    }

    #[test]
    fn profile_checks_required_chunks() {
        let bytes = tiny_png();
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-prof-{}.png", std::process::id()));
        fs::write(&path, &bytes).expect("write");
        let minimal = profiles::find_profile("minimal").expect("minimal");
        let report = validate_file(path.to_str().expect("utf8"), Some(minimal));
        assert!(report.valid(), "{report:?}");
        assert!(report.checks.contains(&Check {
            id: "png.profile",
            passed: true
        }));

        let print = profiles::find_profile("print").expect("print");
        let report = validate_file(path.to_str().expect("utf8"), Some(print));
        assert!(!report.valid());
        assert!(report.checks.contains(&Check {
            id: "png.profile",
            passed: false
        }));
        let messages: Vec<&str> = report
            .diagnostics
            .iter()
            .filter(|d| d.check == "png.profile")
            .map(|d| d.message.as_str())
            .collect();
        assert!(messages.contains(&"missing required chunk: pHYs"));

        // A prohibited chunk fails the profile check too.
        let mut model = eikopixel_png::Png::decode(&bytes).expect("decode");
        let iend = model.chunks.len() - 1;
        model.chunks.insert(
            iend,
            eikopixel_png::Chunk {
                kind: *b"iCCP",
                data: vec![0],
            },
        );
        fs::write(&path, model.serialize()).expect("write");
        let web = profiles::find_profile("web").expect("web");
        let report = validate_file(path.to_str().expect("utf8"), Some(web));
        let _ = fs::remove_file(&path);
        assert!(!report.valid());
        let messages: Vec<&str> = report
            .diagnostics
            .iter()
            .filter(|d| d.check == "png.profile")
            .map(|d| d.message.as_str())
            .collect();
        assert!(messages.contains(&"prohibited chunk present: iCCP"));
    }

    #[test]
    fn valid_dib_passes_structure_and_pixels() {
        let bytes = tiny_dib();
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-test-{}.dib", std::process::id()));
        fs::write(&path, &bytes).expect("write");
        let report = validate_file(path.to_str().expect("utf8"), None);
        let _ = fs::remove_file(&path);
        assert!(report.valid(), "{report:?}");
        assert_eq!(report.format, Some(Format::Dib));
        assert_eq!(
            report.checks.iter().map(|c| c.id).collect::<Vec<_>>(),
            vec!["dib.structure", "dib.pixels"]
        );
    }

    #[test]
    fn truncated_dib_fails_structure() {
        let bytes = tiny_dib();
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-baddib-{}.dib", std::process::id()));
        fs::write(&path, &bytes[..20]).expect("write");
        let report = validate_file(path.to_str().expect("utf8"), None);
        let _ = fs::remove_file(&path);
        assert!(!report.valid());
        assert_eq!(
            report.checks,
            vec![Check {
                id: "dib.structure",
                passed: false
            }]
        );
    }

    fn run_capture(args: &[&str]) -> (i32, String, String) {
        let owned: Vec<String> = args.iter().map(|s| (*s).to_string()).collect();
        let mut out = Vec::new();
        let mut err = Vec::new();
        let code = run(&owned, &mut out, &mut err);
        (
            code,
            String::from_utf8_lossy(&out).into_owned(),
            String::from_utf8_lossy(&err).into_owned(),
        )
    }

    #[test]
    fn version_and_help() {
        let (code, out, _) = run_capture(&["--version"]);
        assert_eq!(code, EXIT_OK);
        assert_eq!(out.trim(), format!("eikopixel {VERSION}"));

        let (code, out, _) = run_capture(&["--help"]);
        assert_eq!(code, EXIT_OK);
        assert!(out.contains("eikopixel validate"));

        let (code, _, err) = run_capture(&[]);
        assert_eq!(code, EXIT_ERROR);
        assert!(err.contains("Usage"));
    }

    #[test]
    fn profiles_lists_and_json_parses() {
        let (code, out, _) = run_capture(&["profiles"]);
        assert_eq!(code, EXIT_OK);
        assert!(out.contains("minimal"));
        assert!(out.contains("web"));

        let (code, out, _) = run_capture(&["profiles", "--json"]);
        assert_eq!(code, EXIT_OK);
        let document: Value = serde_json::from_str(&out).expect("json");
        let names: Vec<&str> = document["profiles"]
            .as_array()
            .expect("array")
            .iter()
            .map(|p| p["name"].as_str().expect("name"))
            .collect();
        assert!(names.contains(&"strict"));
    }

    #[test]
    fn unknown_profile_and_unknown_option_are_errors() {
        let (code, _, err) = run_capture(&["validate", "x.png", "--profile", "nope"]);
        assert_eq!(code, EXIT_ERROR);
        assert!(err.contains("unknown profile"));

        let (code, _, err) = run_capture(&["validate", "--nope", "x.png"]);
        assert_eq!(code, EXIT_ERROR);
        assert!(err.contains("unknown option"));

        let (code, _, err) = run_capture(&["validate"]);
        assert_eq!(code, EXIT_ERROR);
        assert!(err.contains("no files"));
    }

    #[test]
    fn validate_json_report_has_checks_and_valid() {
        let bytes = tiny_png();
        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-json-{}.png", std::process::id()));
        fs::write(&path, &bytes).expect("write");
        let path_str = path.to_str().expect("utf8").to_string();
        let (code, out, _) = run_capture(&["validate", &path_str, "--json"]);
        let _ = fs::remove_file(&path);
        assert_eq!(code, EXIT_OK);
        let document: Value = serde_json::from_str(&out).expect("json");
        let result = &document["results"][0];
        assert_eq!(result["valid"], json!(true));
        assert_eq!(result["format"], json!("png"));
        assert_eq!(result["checks"][0]["id"], json!("png.structure"));
    }

    #[test]
    fn missing_file_and_unrecognized_bytes_are_errors() {
        let (code, _, _) = run_capture(&["validate", "/no/such/file.png"]);
        assert_eq!(code, EXIT_ERROR);

        let path =
            std::env::temp_dir().join(format!("eikopixel-cli-unk-{}.bin", std::process::id()));
        fs::write(&path, b"hello, not an image").expect("write");
        let path_str = path.to_str().expect("utf8").to_string();
        let (code, out, _) = run_capture(&["validate", &path_str]);
        let _ = fs::remove_file(&path);
        assert_eq!(code, EXIT_ERROR);
        assert!(out.contains("ERROR"));
    }
}
