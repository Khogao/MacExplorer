# MacExplorer — Mandatory Build, ECC & Design Critique Rules

These rules apply unconditionally to every session working on `/Users/phile/Antigravity/MacExplorer`.

## 1. Mandatory End-of-Build Gate (EVERY Build — No Exceptions)
Before finishing ANY code change, bundling `/Applications/MacExplorer.app`, or pushing to GitHub, ALL 5 gates MUST pass with **0 failures and 0 warnings**:

1. **Rust Core Tests (Strict):**
   ```bash
   cd /Users/phile/Antigravity/MacExplorer/rust-core && RUSTFLAGS="-D warnings" cargo test --quiet
   ```
2. **Swift Unit & FFI Tests:**
   ```bash
   cd /Users/phile/Antigravity/MacExplorer && swift test
   ```
3. **Automated macOS QA Trap Scanner (`macos-qa-tester`):**
   ```bash
   python3 ~/.gemini/config/skills/macos-qa-tester/scripts/qa_macos_app.py /Users/phile/Antigravity/MacExplorer
   ```
4. **Automated macOS 27 HIG & ECC Audit (`macos27-ui-audit`):**
   ```bash
   python3 ~/.gemini/config/skills/macos27-ui-audit/scripts/audit_macos27_ui.py /Users/phile/Antigravity/MacExplorer
   ```
5. **Independent ECC & Design Critique Check (MANDATORY at the end of EVERY build):**
   - Run an independent `ux-ui-critic` / ECC & Design Critique review combining `design-critique`, `tastemaker`, and `macos27-ui-audit` against all changed code and UI surfaces.
   - Verify:
     - **ECC (Engineering, Concurrency & Crash safety):** no data loss on file ops (atomic staging + `replaceItemAt`), no main-thread sync I/O, no race conditions/deadlocks, proper error handling, zero force-unwraps (`!`).
     - **Design Critique & UX:** hierarchy, Light/Dark WCAG AA contrast, zero overlapping overlays (HUD/Toast/sheets), clean alignment/spacing, and full compatibility with the user's dynamic **`A-/A+` font-size preference (`-2pt` to `+4pt`)**.
   - Fix **100% of P0/P1 findings**, re-run Gates 1–4, then bundle, sign, install, and push.

> Note: `./scripts/bundle_app.sh` enforces Gates 1–4 automatically before packaging and signing.

## 2. Packaging, Signing & Deployment
- Always package and sign using `./scripts/bundle_app.sh` with the persistent local signing identity **`Khogao Local Code Signing`**.
- Install to `/Applications/MacExplorer.app`, verify with `codesign --verify --deep --strict /Applications/MacExplorer.app`, and relaunch.

## 3. Dual-Repo Parity Sync
- Whenever a new feature or UX improvement is added to MacExplorer, update BOTH porting funclists and push both repos:
  - `/Users/phile/Antigravity/MacExplorer/docs/windows-porting-funclist.md`
  - `/Users/phile/Antigravity/Rustplorer/docs/macexplorer-porting-funclist.md`

## 4. Toolchain & Platform Guardrails (macOS 27 Apple Silicon, CLT Swift 6)
- **Never use `@State`** in SwiftUI views (CommandLineTools lacks `SwiftUIMacros`) — use `@StateObject` with a small `ObservableObject` box or `@Published` on `ExplorerViewModel`.
- **Never use `XCTest`** — use Swift Testing (`import Testing`, `@Test`, `#expect`).
- **macOS Arrow Keys:** never check `modifierFlags.isEmpty` directly (arrow keys set `.numericPad`/`.function`); always intersect with `[.command, .option, .control, .shift]`.
- **2D `ScrollView` Anchoring (`QA-10`):** always anchor `ScrollView([.vertical, .horizontal])` with `.frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .topLeading)`.
