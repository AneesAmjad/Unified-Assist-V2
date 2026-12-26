# Radify vendoring notes

- Upstream: https://github.com/JoyHak/Radify
- Commit: `eba0519d5517b80c1aa02059ce678f9a0d609f0a`
- Audited/vendor date: 2026-08-22
- Upstream library version declared by `Radify.ahk`: 1.1.0
- License: MIT; the unmodified upstream `LICENSE` is included beside this file.

Only the runtime files needed by Unified Assist are vendored:

- `Radify.ahk`
- `Lib/Gdip_All.ahk`
- `Lib/Sub.ahk`
- the selected Minimal skin assets

Unified Assist integration and action callbacks live in
`Modules/PieLauncher.ahk`; no upstream source file was modified.
