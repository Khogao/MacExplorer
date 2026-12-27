# MacExplorer — Mandatory Build, ECC & Design Critique Rules

These rules apply unconditionally to every session working on `/Users/phile/Antigravity/MacExplorer`.
The 4 canonical Karpathy rules live verbatim in `.agents/rules/karpathy-guidelines.md` (auto-loaded unconditionally); all rules below are subordinate to it.

## 1. Mandatory End-of-Build Gate (Karpathy-Aligned)
Before bundling `/Applications/MacExplorer.app` or pushing to GitHub, ALL automated gates (1–4) MUST pass with **0 failures and 0 warnings**:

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
5. **Diff-Scoped ECC & Design Critique Review (End of Build):**
   - **Scope (Surgical):** Review ONLY the `git diff` and directly affected surfaces. Note pre-existing debt without drive-by refactoring (unless P0 data loss/crash).
   - **Trigger:** Always run **ECC** on logic/I/O/concurrency changes; run **Design Critique** whenever UI/UX files are touched (skip Design Critique for trivial typo/backend-only changes).
   - **Binary Pass Criteria (Block on P0/P1 only; log P2 as optional):**
     - **ECC:** atomic staging + `replaceItemAt` on file replace (never delete destination before copy completes), 0 main-thread sync I/O, 0 deadlocks/races, 0 force-unwraps (`!`).
     - **Design Critique:** Light/Dark WCAG AA contrast, 0 overlapping overlays (HUD/Toast/sheets), 0 clipping/truncation across **`A-/A+` font-size offset (`-2pt` to `+4pt`)**, AND **Multi-Resolution / Aspect-Ratio Responsive Pass** across the full device spectrum:
       - **iPhone / Compact Mobile (`375–430pt`, portrait & landscape)**: single-column adaptive flow, safe-area insets, `>=44pt` touch targets, 0 horizontal overflow.
       - **iPad / Split-Screen Tablet (`744–1024pt`)**: adaptive 2-pane layout, collapsible sidebar/preview, 0 toolbar collisions.
       - **Standard Mac / PC (16:9 & 16:10, Retina / HiDPI, `960–1440pt` logical)**: proportional panel width budgets (main file pane MUST NEVER collapse below `240pt` even with Sidebar + Dual-Pane + Preview Pane open), RTL controls reserved before scrollable/truncated text, 0 toolbar collisions.
       - **Ultrawide & Super-Ultrawide (21:9 & 32:9, `3440×1440` / `5120×1440`, `2000–3840pt+`)**: fluid flexible Grid tile counts, generous proportional panel max-widths, rightmost Details column snapped flush to Preview Pane with 0 dead voids.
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
