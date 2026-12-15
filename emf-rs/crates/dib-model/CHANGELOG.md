# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Other

- Publish the emf workspace: crate emf (was emf-core), versions 0.1.0, release-plz wiring
- Keep the DIB structural round trip on the declared header length
- Bound DIB pixel decode by the pixel surface, not the height
- Make header-declared pixel buffers fallibly allocated
- Add corpus parity fixtures and byte-exact replay tests
- Add png-model, dib-model, and the dib-png transformer
