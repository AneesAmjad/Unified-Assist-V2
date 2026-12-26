# Text Cleanup

Open Text Cleanup from the shared action catalogue (Floater, QAP, Pie Menu, Hot Corners, Action Palette), an optional configurable shortcut, the Text Actions menu, or the Quick Note / Scratchpad right-click menu. The original input is retained. Paste explicitly if the invoking application has no copyable selection.

## Presets

- **AI-ready Logs (default / balanced):** remove ANSI formatting, blank lines and trailing whitespace; compact structured JSON; group repeated recognized events, exact adjacent blocks and identical stack suffixes; retain duration ranges; mask common credentials.
- **Exact Log Cleanup (safe):** group only exactly identical recognized events, including stack frames, without normalizing timestamps or IDs.
- **Maximum Logs:** balanced plus consecutive recognized Docker BuildKit byte-progress compaction and reversible source-directory aliases.
- General Text: reuse the existing whitespace transformation and remove exact duplicate lines.
- Code Cleanup: trim trailing whitespace and terminal formatting; preserve indentation, internal spaces, blank lines and duplicates. It is not a language-aware formatter.
- Errors and Warnings: retain errors/warnings and unknown context; filter recognized, unambiguous INFO/DEBUG/TRACE events. Explicit HTTP failure statuses override low-severity envelopes.
- Custom: choose individual operations.

### Compression boundaries

- Recognizes conventional timestamp/level prefixes, browser console messages and source locations, Next.js HTTP access timings, Go timestamps and logfmt, common PowerShell/AHK diagnostics, npm/pnpm/yarn errors, Docker BuildKit and Compose messages. This is deterministic format recognition, not universal parsing.
- Recognizes one-line JSON and pretty-printed JSON objects with log fields (up to 64 lines and 64 KiB per record). Preserves exact scalar spelling, nested values, string spaces and field order. Only conventional top-level time fields and explicitly labeled hexadecimal/UUID correlation IDs are normalized for grouping. Grouped output is diagnostic text, not valid NDJSON. Invalid or unfamiliar data remains in the output.
- Similar events retain a first representative, occurrence count, first/last source line when affordable, last timestamp, and min/max of recognized terminal timings. Linked correlation IDs (shared across different event signatures in the input) remain separate; unlinked variable IDs may be represented by the first occurrence. Status codes, business IDs, paths and error types are not normalized. First-occurrence ordering is not full chronological history.
- Exact adjacent repeated blocks may contain unknown context and are compressed only when the entire sequence matches (up to 16 event records per block). Unique or ambiguous events are preserved.
- Identical full stack tails and common suffixes (2–16 shared frames for partial matches) use an explicit stack definition and reference, preserving unique frames and locations. References are used only if the output becomes shorter.
- Maximum mode retains first/last recognized BuildKit byte-progress samples and terminal outcomes. Path aliases are reversible through a full directory legend and apply only on known source-location lines when they save characters. No arbitrary progress, code, stack-frame or failure suppression.
- Grouping, stack references and path aliases check their actual character savings, including annotations. The UI reports character reduction and a rough chars/4 token estimate, not tokenizer measurements. Redaction itself can expand short secrets.
- Redaction remains best-effort. Review before sharing. Do not enable raw duplicate-line removal, whitespace collapse, spelling or translation on diagnostic code unless you intend those changes.

## Other actions

- Copy Result explicitly writes the clipboard. No automatic replacement or clipboard overwrite occurs during cleanup.
- Check Spelling uses the existing Windows spelling review; approved corrections modify output only, up to the existing engine's 16,000-character limit.
- Translate uses the existing MyMemory request transport with explicit per-operation consent, a separate in-memory phrase cache, up to 20 distinct phrases and 500 UTF-8 bytes per phrase. It translates matching Chinese, Japanese, Korean, Arabic, Urdu, Cyrillic or Devanagari runs to English. No general language detection or Latin-language translation is implied. A failed or canceled request leaves the previous output intact. Translation transmits selected script phrases externally; never send confidential text. No arbitrary note/log text is added to Smart Rename's persistent filename cache.
- Remove non-Latin letters is an explicit script-based operation, not English detection. Accented Latin letters, numbers and punctuation remain.
- Apply to Note is available only when opened from a Quick Note/Scratchpad; it verifies the original full editor snapshot before replacing the originally selected span (or entire note if no selection). Original input remains available in the workspace.

## Validation

Run 1- Running/Tests/QuickCapture.Tests.ps1 on Windows with AHK v2. Its focused Text Cleanup cases cover JSON payload distinctions, linked IDs, pretty JSON, repeated blocks, shared stack tails and suffixes, short-log non-expansion, Next.js duration ranges, Go, PowerShell, Docker BuildKit progress, reversible paths, browser and AHK logs, severity filtering, whitespace, case-sensitive duplicates, credential masking, script removal and stubbed translation. Manually smoke-test the GUI, action launcher, large pasted logs, note replacement, Windows spelling review, and consent/cancellation for translation. No live translation should be used for regression tests.
