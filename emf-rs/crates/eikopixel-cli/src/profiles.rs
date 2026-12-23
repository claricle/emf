//! PNG chunk-policy profiles, mirroring the eikopixel-png validation
//! profiles: each profile names the chunks a PNG stream must carry and the
//! chunks it must not carry. `eikopixel profiles` lists this table.

/// A PNG chunk-policy profile.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Profile {
    /// Profile key, as selected with `--profile NAME`.
    pub name: &'static str,
    /// Display name.
    pub title: &'static str,
    pub description: &'static str,
    /// Chunk kinds that must be present.
    pub required_chunks: &'static [&'static str],
    /// Chunk kinds accepted in the stream; `["*"]` accepts every kind.
    pub optional_chunks: &'static [&'static str],
    /// Chunk kinds that must not be present.
    pub prohibited_chunks: &'static [&'static str],
}

/// The validation profiles, ordered by name as `eikopixel profiles` lists
/// them, matching eikopixel-png's `ProfileManager.available_profiles`.
pub const PROFILES: &[Profile] = &[
    Profile {
        name: "archive",
        title: "Archive",
        description: "Long-term preservation with full metadata",
        required_chunks: &["IHDR", "IDAT", "IEND", "tIME"],
        optional_chunks: &[
            "gAMA", "sRGB", "cHRM", "iCCP", "sBIT", "pHYs", "tEXt", "zTXt", "iTXt", "bKGD", "tRNS",
            "hIST", "sPLT", "PLTE", "oFFs", "pCAL", "sCAL", "sTER",
        ],
        prohibited_chunks: &[],
    },
    Profile {
        name: "default",
        title: "Default",
        description: "Permissive validation (all standard chunks allowed)",
        required_chunks: &["IHDR", "IDAT", "IEND"],
        optional_chunks: &[
            "PLTE", "gAMA", "sRGB", "cHRM", "iCCP", "sBIT", "cICP", "mDCv", "pHYs", "tEXt", "zTXt",
            "iTXt", "tIME", "bKGD", "tRNS", "hIST", "sPLT", "oFFs", "pCAL", "sCAL", "sTER",
        ],
        prohibited_chunks: &[],
    },
    Profile {
        name: "minimal",
        title: "Minimal",
        description: "Minimal valid PNG with only critical chunks",
        required_chunks: &["IHDR", "IDAT", "IEND"],
        optional_chunks: &[],
        prohibited_chunks: &[],
    },
    Profile {
        name: "print",
        title: "Print",
        description: "High quality for printing",
        required_chunks: &["IHDR", "IDAT", "IEND", "pHYs"],
        optional_chunks: &[
            "gAMA", "sRGB", "cHRM", "iCCP", "sBIT", "tEXt", "zTXt", "iTXt", "tIME", "bKGD", "tRNS",
            "PLTE",
        ],
        prohibited_chunks: &[],
    },
    Profile {
        name: "strict",
        title: "Strict",
        description: "Full PNG specification compliance",
        required_chunks: &["IHDR", "IDAT", "IEND"],
        optional_chunks: &[
            "PLTE", "gAMA", "sRGB", "cHRM", "iCCP", "sBIT", "cICP", "mDCv", "pHYs", "tEXt", "zTXt",
            "iTXt", "tIME", "bKGD", "tRNS", "hIST", "sPLT", "oFFs", "pCAL", "sCAL", "sTER",
        ],
        prohibited_chunks: &[],
    },
    Profile {
        name: "web",
        title: "Web",
        description: "Optimized for web browsers",
        required_chunks: &["IHDR", "IDAT", "IEND"],
        optional_chunks: &[
            "gAMA", "sRGB", "pHYs", "tEXt", "zTXt", "iTXt", "tIME", "bKGD", "tRNS", "PLTE",
        ],
        prohibited_chunks: &["iCCP", "cHRM", "sBIT"],
    },
];

/// Find a profile by name.
pub fn find_profile(name: &str) -> Option<&'static Profile> {
    PROFILES.iter().find(|profile| profile.name == name)
}

#[cfg(test)]
mod tests {
    use super::{find_profile, PROFILES};

    #[test]
    fn names_are_sorted_unique_and_findable() {
        let mut names: Vec<&str> = PROFILES.iter().map(|profile| profile.name).collect();
        let sorted = {
            let mut sorted = names.clone();
            sorted.sort_unstable();
            sorted
        };
        assert_eq!(names, sorted);
        names.dedup();
        assert_eq!(names.len(), PROFILES.len());
        for profile in PROFILES {
            assert_eq!(find_profile(profile.name), Some(profile));
        }
        assert_eq!(find_profile("no-such-profile"), None);
    }

    #[test]
    fn every_profile_requires_the_critical_chunks() {
        for profile in PROFILES {
            for required in ["IHDR", "IDAT", "IEND"] {
                assert!(
                    profile.required_chunks.contains(&required),
                    "{} misses {required}",
                    profile.name
                );
            }
        }
    }

    #[test]
    fn web_is_the_only_profile_that_prohibits_chunks() {
        for profile in PROFILES {
            if profile.name == "web" {
                assert_eq!(profile.prohibited_chunks, ["iCCP", "cHRM", "sBIT"]);
            } else {
                assert!(profile.prohibited_chunks.is_empty());
            }
        }
    }
}
