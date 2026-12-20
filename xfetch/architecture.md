# xfetch architecture and programming model

This document defines the architectural constitution of the xfetch core binary
(`xfetch-cli/xfetch`) and maps the current code layout after the `cli/tui`
modularization. It is the working reference for adding or moving code without
turning modules back into monoliths.

## 1. Architectural constitution

These rules are intentionally strict. When a change needs an exception, record
it explicitly in this document and add a follow-up item instead of hiding it.

1. **Capability first, syntax second.** Top-level folders under `src/` own one
   capability (`config`, `info`, `ui`, `addons`, `wasm`, `update`, `cli`,
   `cli/tui`, ...). Inside a capability, split by feature or responsibility
   (`app/keys/editor`, `fields/draft`, `preview/policy`), never by "all structs
   in one file, all functions in another".
2. **One responsibility per file; short files by default.** A file should have
   one reason to change. Aim for a maximum of 200-300 lines and ideally fewer
   than 100 when a cohesive split is natural. A file that exceeds that size or
   combines distinct workflows becomes a module folder with a small `mod.rs`
   facade and focused submodules. Tests may sit in a sibling `tests.rs` or
   `tests/` subtree.
3. **`mod.rs` is a facade.** It declares submodules and re-exports the small
   crate-internal surface other modules need. Wiring and tiny glue are fine;
   business logic belongs in a named submodule.
4. **Visibility is a boundary.** Default to private. Use `pub(super)` for
   parent/sibling helpers and `pub(crate)` only for the actual internal API.
   Do not add `pub` items just because the crate is currently binary-only.
5. **Dependencies point inward.** The expected direction is:
   `main -> cli -> application/command modules -> domain and infrastructure`.
   Lower layers (`config`, `info`, `addons`, `wasm`, `update`) must not depend
   on `cli`, `cli::tui` or presentational helpers. `ui` consumes models and
   must not parse CLI arguments or install addons.
6. **Model, I/O and rendering are separated.**
   - `config` models and loads configuration; it does not print.
   - `info` collects probe data into `Info`; it does not format terminal UI.
   - `ui` renders `Info + Config`; it does not probe the system except through
     explicit data already provided.
   - `cli` parses flags and dispatches; handlers compose lower layers.
   - In the TUI, `App` holds state, key handlers mutate the model, and `draw`
     renders from state. `PreviewCache` is the single explicit boundary where
     a preview may probe system data; do not scatter hidden probes or side
     effects through draw helpers.
7. **Errors funnel through one type.** Modules return `Result<T, String>` or
   domain results and the CLI converts them to `XFetchError` with stable exit
   codes (`src/error.rs`). Do not call `process::exit` from domain/addon/UI
   helpers.
8. **Platform details stay at platform edges.** `cfg(unix)`, `cfg(windows)` and
   OS-specific code belong under `info/platform/`, `ui/win_daemon/`,
   `ui/daemon.rs`, `ui/live/`, `cli/tui/platform/`, `update/platform/` and
   `subprocess`. Domain and config logic stay portable.
9. **Addon families share infrastructure, not copy-paste.** Shared lifecycle
   logic lives in `src/addons/`; `plugins`, `effects`, `extensions`, `commands`
   and `layers` own only their execution and family-specific discovery/install
   details. New families must reuse catalog, prebuilt artifact, receipt,
   report and update modules.
10. **Security boundaries are explicit.**
    - Native addons run unsandboxed with user privileges; treat them as
      trusted code.
    - Wasm addons are deny-by-default by manifest policy
      (`capabilities`, `limits`) and run under the shared wasmtime engine.
    - Remote installs validate names/URLs, use isolated temp directories and
      atomic writes; artifacts verify SHA-256 when required.
    - Network and subprocess calls are bounded and timeouts kill the process
      tree.
11. **Features are additive.** `wasm` and `update` remain optional Cargo
    features; new optional functionality should follow the same pattern and
    keep `cargo check --no-default-features` green.
12. **Tests travel with the code.** Unit tests live next to the module
    (`foo/tests.rs` or `foo/tests/`). User-visible contracts also get CLI or
    wasm integration tests in `tests/`. A refactor keeps the full gate green.

### Dependency exceptions to pay down

The current tree still contains a few edges that violate the target model. They
are documented honestly and should be fixed opportunistically (not by mixing
behavior changes into refactors):

- `src/themes/mod.rs` calls `crate::cli::jsonc_edit` to edit the `"theme"` key.
  JSONC editing belongs in an infrastructure/formatting module shared by `cli`
  and `themes`.
- `src/ui/nodes.rs` imports `crate::info::format` helpers; formatting is
  presentation-oriented and should eventually live on the presentation side
  or behind a shared value-format module.
- `src/ui/` also owns daemon/live runtime loops (`daemon.rs`, `live/`,
  `pidfile.rs`) as well as drawing. Splitting runtime orchestration from pure
  rendering is a future cleanup.
- `src/runtime.rs` stores process-wide flags in a `OnceLock`; it is a pragmatic
  global used by log/offline/no-color helpers across layers. Prefer explicit
  context passing in new code where practical.
- The crate is binary-only (`src/main.rs` declares modules). Adding a `lib.rs`
  with a narrow surface would enable external integration tests and stricter
  visibility enforcement.
- Addon family installers (`plugins/install.rs`, `effects/install.rs`,
  `extensions/install.rs`, `commands/install.rs`, `layers/install.rs`) still
  repeat pieces of the same source/prebuilt/wasm flow; shared pieces should
  continue moving into `src/addons/install.rs` and `prebuilt.rs`.
- JSONC array editing preserves comments but has edge cases when reordering or
  appending arrays, and its fallback serializer can drop formatting for unusual
  nested shapes. Keep new UI code aware of those limits.

## 2. Core module map

```text
src/
├── main.rs                  thin entrypoint: parse CLI, call cli::run
├── error.rs                 XFetchError + stable exit codes + exit_on_error
├── runtime.rs               process-wide flags: log level/json, offline, colors
├── cli/
│   ├── mod.rs               Context + module wiring
│   ├── dispatch.rs          subcommand dispatch and early-exit flags
│   ├── args/                clap derive definitions (root, config, addons, misc)
│   ├── addon_cmd/           unified addon install/update/manage handlers
│   ├── backup_cmd/, backup_restore/   config backup and restore
│   ├── config_cmd/          config get/set/validate/print/edit
│   ├── doctor/              diagnostics, checks, benchmark, platform info
│   ├── fetch/               default fetch command and output modes
│   ├── template/            template parser/renderer
│   ├── theme_cmd/           theme management commands
│   ├── tui/                 interactive configuration editor (see section 3)
│   ├── jsonc_edit.rs        comment-preserving JSONC edits
│   ├── output.rs, overrides.rs, settings.rs, share.rs, ... command handlers
├── config/
│   ├── mod.rs               facade + path helpers
│   ├── model.rs             Config, ModuleConfig, addon config structs, overrides
│   ├── load.rs              JSONC load, theme merge, config providers, cache
│   └── generate.rs          starter config generation
├── info/
│   ├── mod.rs, types.rs, collect.rs   Info model and parallel probe pipeline
│   ├── hardware.rs, software.rs, system.rs
│   ├── extra/               extended sinf probes and formatters
│   │   ├── mod.rs, util.rs, cpu.rs, virtualization.rs, cgroup.rs, disk.rs,
│   │   ├── network.rs, power.rs, sensors.rs
│   │   └── inventory/       firmware.rs, memory.rs, pci.rs, displays.rs, storage.rs
│   ├── format/              byte/row/value formatting helpers
│   └── platform/            linux/, macos/, windows/, shared/
├── ui/
│   ├── mod.rs, public.rs    UI facade / public entrypoints
│   ├── draw.rs              fetch rendering pipeline (logo, content, effects)
│   ├── nodes.rs             Info + Config -> RenderNode tree
│   ├── layout.rs            built-in layouts dispatch
│   ├── renders/             classic/compact/minimal renderers
│   ├── custom_x/            custom-x template engine and renderer
│   ├── logo/                ASCII/image logo loading, style, print, frames
│   ├── image/               kitty graphics native path and transfer helpers
│   ├── print/               terminal writer, frames, output, daemon output
│   ├── frames.rs            animation frame file loading
│   ├── daemon.rs, live/, pidfile.rs, win_daemon/   daemon runtimes
│   └── x.rs                 path expansion and default ASCII art
├── addons/                  shared addon infrastructure
│   ├── model/               AddonKind, AddonEntry, runtime, snippets
│   ├── catalog.rs           remote index search/available + layer routing
│   ├── prebuilt.rs          xfetch-artifacts.json / artifact_url resolution
│   ├── install.rs           direct wasm/URL installs, name inference
│   ├── receipt.rs           .install.json receipts
│   ├── report.rs            install --all report and guidance
│   └── update/              update/check/rollback/install_all/receipt helpers
├── plugins/  effects/  extensions/  commands/  layers/
│   └── install/manage/run (+ runner/hooks/types as needed)
├── wasm/
│   ├── detect.rs, inspect.rs, policy.rs, manifest/
│   ├── engine.rs, host/     sandboxed wasmtime runtime and host calls
│   ├── runner/              component/core guest dispatch
│   └── install/             artifact plan/download/build/install
├── update/
│   ├── flow.rs, github.rs, version.rs, receipt.rs
│   ├── install/, platform/, provenance/, signature.rs
├── themes/                  theme list/set/remove/policy
├── logos.rs                 logo catalog fetch/validation
├── cache.rs                 JSON disk cache (packages, public IP)
├── atomic_fs.rs, hash.rs, net.rs, subprocess.rs, install_support.rs
└── templates/               embedded config template
```

## 3. TUI architecture (`src/cli/tui`)

The TUI is organized around state, event handling, editable drafts, and a
policy-controlled preview. Files stay short and responsibilities are split by
interaction area:

```text
src/cli/tui/
├── mod.rs                 CLI surface (--tui/--config validation) + run
├── app/
│   ├── mod.rs             App state, run/event loop, draw, help overlay
│   ├── state.rs           construction, context load/restore, theme choices
│   ├── save.rs            dirty detection, save orchestration, base refresh
│   ├── keys/
│   │   ├── mod.rs         handle_key dispatch + paste/filter entry
│   │   ├── confirm.rs     unsaved-changes confirmation and quit flow
│   │   ├── filter.rs      filter editing, palette, menu jump, refresh
│   │   ├── navigation.rs  back/move, main adjustments, preview_addons
│   │   ├── toggle.rs      addon/module toggles, detail/resources open
│   │   ├── modules.rs     module rows movement, groups, share toggles
│   │   ├── describe.rs    command/layer describe
│   │   └── editor/
│   │       ├── mod.rs     editor open for fields/addons/layers
│   │       ├── detail.rs  detail toggle/adjust behavior
│   │       └── apply.rs   editor key handling and validation/apply
│   └── menu/
│       ├── mod.rs         cursors, visible rows, palette rows
│       ├── filter.rs      menu lengths, filter matching, index mapping
│       ├── palette.rs     command palette actions
│       ├── text.rs        main/module/share/resource rows
│       └── addons.rs      plugin/effect/extension/layer/command rows
├── fields/
│   ├── mod.rs             facade + top-level FIELDS list
│   ├── enums.rs           Field, Cursor, Menu
│   ├── targets.rs         advanced/logo/custom_x/addon/layer/editor targets
│   ├── editor.rs          cursor-aware single-line editor + undo/paste/display
│   └── draft/
│       ├── mod.rs         ConfigDraft state, dirty set, apply/extras
│       ├── advanced.rs    advanced field text/set/cycle/apply/value
│       ├── logo.rs        logo fields text/set/cycle/apply/value
│       ├── custom_x.rs    custom_x field mapping/values
│       └── helpers.rs     parsing, cycling, value helpers
├── addons/
│   ├── mod.rs             AddonItem/AddonState, discovery from disk
│   ├── plugins.rs         plugin activation/options
│   ├── effects.rs         effect activation/options/value list
│   ├── extensions.rs      extension activation/options
│   ├── layers.rs          layer hook/args/timeout draft state
│   └── values.rs          extras/JSONC updates, option parsers
├── modules/
│   ├── mod.rs             ModulePlan, core/plugin module keys, public surface
│   ├── edit.rs            toggle, move, group/indent/outdent operations
│   └── tree.rs            rows, append extras, filter tree
├── preview/
│   ├── mod.rs             PreviewCache: probe cache, logo/image cache, render
│   ├── compose.rs         arrangement/styles and ANSI composition
│   ├── policy.rs          preview execution policy (disables side effects)
│   └── signature.rs       logo/frame cache signatures
├── save.rs                JSONC-preserving write + config validation + atomic
├── logo.rs                TUI logo loader (configured/default/frames/placeholder)
├── style.rs               per-module style overrides merged over themes
├── draw.rs                screen layout and ANSI fitting
└── platform/              terminal session, panic restore, bracketed paste, widths
```

TUI rules:

- `App` is the single mutable state; key handlers only mutate state or call
  explicit service boundaries (`save`, `cache`, `describe`).
- `PreviewCache` owns the only probe/disk-cache boundary; its policy disables
  effects, config providers, animations, daemons and layer hooks. Only
  `preview_addons` may run info plugins, explicitly.
- Editable values are modeled as drafts (`ConfigDraft`, `AddonState`,
  `ModuleStyleState`, `ModulePlan`) so untouched values are not written back;
  save only emits changed fields and refreshes `base` after success.
- Platform-specific terminal behavior stays in `platform/`; the rest of the
  TUI is portable.

## 4. Startup and data flow

1. `main` parses the CLI (`cli::args`) and delegates to `cli::dispatch::run`.
2. Dispatch handles early exits and commands; normal fetch loads config:
   defaults -> config file -> theme -> config providers -> CLI overrides ->
   layer `pre_fetch` hooks.
3. `Info::with_config` runs only probes needed by configured modules; sinf
   containers, packages, IP, plugins and extended probes run concurrently where
   independent, using the bounded cache for packages/public IP.
4. `ui` builds render nodes from `Info + Config`, renders layouts/logo, runs
   layer `post_render` hooks, effects/logo animations when enabled, and prints.
5. Addon commands resolve catalogs, prefer prebuilt artifacts, fall back to
   source builds/wasm plans, write atomic artifacts and receipts.
6. `xfetch --tui` loads the raw config, applies theme/drafts for preview, keeps
   side effects disabled, and saves precise JSONC updates atomically.

## 5. Adding code: checklist

- Put new behavior in the owning capability folder; create a feature subfolder
  and `mod.rs` facade when a file would exceed ~300 lines or mixes workflows.
- Re-export only the narrow crate-internal surface needed by callers.
- Add unit tests next to the module; add CLI/wasm integration tests for
  user-visible contracts.
- Keep platform `cfg` at platform edges.
- Do not add dependencies from lower layers to `cli`/`ui` or duplicate addon
  lifecycle logic.
- Update `docs/` (English) and this context document when architecture or
  contracts change.
- Run `cargo fmt --all -- --check`, `cargo clippy --all-targets -- -D warnings`,
  `cargo test --all-targets`, and `cargo audit --deny warnings` before claiming
  completion.
