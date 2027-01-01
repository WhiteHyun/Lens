# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Lens is a macOS HTTP/HTTPS debugging proxy (like Proxyman/Charles Proxy) built with SwiftUI and Swift NIO. It intercepts, inspects, and modifies network traffic in real-time using MITM with on-the-fly per-host certificate generation.

## Build & Development

**Requirements:** macOS 26+, Xcode 26+, Swift 6+ (the app deployment target is macOS 26, so Liquid Glass APIs — `glassEffect`, `GlassEffectContainer` — are available without availability guards; the ProxyEngine package stays at macOS 15)

```bash
# Generate the Xcode project from Project.swift (Tuist, pinned in .mise.toml), then open it.
# Lens.xcodeproj / Lens.xcworkspace are generated and not committed; edit Project.swift instead.
mise install
tuist generate

# Build/run ProxyEngine package tests (Swift Testing framework)
cd ProxyEngine && swift test

# Run a single test
cd ProxyEngine && swift test --filter ProxyEngineTests.CertificateAuthorityTests

# Build/run LensMCP package tests (MCP server, bridge, socket round trip)
cd LensMCP && swift test

# Run app tests
xcodebuild test -workspace Lens.xcworkspace -scheme Lens

# Run UI tests (isolated app build as com.whitehyun.Lens.IntroQA; plain
# `xcodebuild test -scheme Lens` makes every UI test stop at launch)
scripts/ui-tests.sh

# Format code (SwiftFormat 0.61.0 via mise)
swiftformat .

# Lint code (SwiftLint 0.63.2 via mise)
swiftlint lint

# Check comments outside Swift and the list of documents. CI runs it.
scripts/check-rules.py

# After a build: check that Lens/Localizable.xcstrings has every string the code
# uses (--write adds new keys and drops unused ones). CI runs the check.
scripts/check-localization.py
```

The git pre-commit hook (`.githooks/pre-commit`) auto-formats with SwiftFormat and blocks on SwiftLint violations.

Only the Release configuration builds `com.whitehyun.Lens`. Debug, Debug-Production and Release-Development build `com.whitehyun.Lens.dev` (core `com.whitehyun.Lens.core.dev`, data in `~/Library/Application Support/Lens Dev`), so a development build never touches the installed app's Login Items record, settings or core socket.

Package versions are pinned in `Lens.xcworkspace/xcshareddata/swiftpm/Package.resolved` (the one committed file inside the generated workspace). Build through the workspace: `-project Lens.xcodeproj` ignores those pins.

## Localization

English is the source language and Korean (`ko`) is translated; wording rules and the glossary are in `docs/localization.md`. The app and every module share `Lens/Localizable.xcstrings`: modules are static frameworks, so their strings resolve in the app bundle. A literal passed to SwiftUI (`Text("…")`) or to Lens's own APIs (`lensTooltip("…")`, `lensAlert`, `LensSearchField`) is a catalog key. Text built as a `String` is not translated: return a `LocalizedStringResource` or use `String(localized: "…")` with a literal. To turn a `LocalizedStringResource` into a `String`, use `catalogText(_:)`, never `String(localized: resource)`: outside English, that re-reads the whole string table on every call (SwiftLint `no_string_localized_resource`). Never localize what agents and scripts read (LensMCP, the `lens` CLI, logs, raw values). When you add or change UI text, build, run `scripts/check-localization.py --write`, and add the Korean text for keys in the translated paths.

## Code Style

- **SwiftFormat config:** `.swiftformat` — max line width 120, indent 4, `before-first` wrapping
- **SwiftLint config:** `.swiftlint.yml` — formatting rules delegated to SwiftFormat; line length warning at 120/error at 200
- Swift 6 strict concurrency is enabled
- **Comments:** write none. Say it with a name, a type, a test or a lint rule. The one exception is behavior forced from outside (a platform, a library, a protocol): one English line that names the cause, such as `// AppKit: …` or `// RFC 6455 5.4: …`. SwiftLint `comment_names_outside_cause` enforces this for Swift, `scripts/check-rules.py` for the other languages. A new cause goes on the list in both.
- **Documents:** keep only what someone has to follow by hand and no tool checks (`docs/releasing.md`, `docs/localization.md`, `backend/docs/deployment.md`). Reasons for a change go in its pull request. `scripts/check-rules.py` refuses a document that isn't on its list.

## Pull Requests

Follow [CONTRIBUTING.md](CONTRIBUTING.md). Titles, descriptions, commits and review replies are in English, whatever language you talk with your user in.

- Fill in every section of `.github/pull_request_template.md`. `.github/automation/pull_request_text.py` checks the title and the sections.
- Under Testing, list only commands you ran, with their real results. Say what you did not or could not test.
- Under AI use, name yourself and what you did. Open a draft until your user has read the whole change.

## Architecture

The project is split into two layers, plus the LensMCP package for AI-client access:

### ProxyEngine (Swift Package — networking backend)

A standalone SPM library with no UI dependencies. Uses Swift NIO for async networking.

It holds what the engine itself, Lens's core and LensMCP use. Logic only the app uses goes in `Modules/` (pure logic in `Modules/Foundation`, or the module that uses it): `ModelCodeKit`, `LensFoundation`'s `CurlCommandParser` and `TransactionDetailUI`'s `JSONNode` live there for that reason. LensMCP is an SPM package and can't reach Tuist modules, so what it shares with the app (the `Formatting/` helpers, the filter language) stays here.

- **Handlers/** — NIO channel pipeline handlers. The pipeline chain is: `HTTPProxyHandler` → `ConnectHandler` → `MITMHandler` → capture handlers (`RequestCaptureHandler`, `ResponseCaptureHandler`, `WebSocketCaptureHandler`). `GlueHandler` bridges client↔server channels. `BreakpointHandler` pauses traffic for modification.
- **Certificate/** — `CertificateAuthority` generates the root CA; `CertificateStore` caches per-host certs; `CertificateExporter` exports for device installation.
- **Decoders/** — Content decoders for compressed bodies; WebSocket frame reassembly lives with the capture handler.
- **Models/** — `HttpTransaction` tracks one request/response pair (main-actor mutated). `BreakpointRule`, `FilterRule`, `TrafficFilter` define matching logic; filters evaluate any `FilterableTransaction`.
- **Formatting/** — pure helpers shared by the app and LensMCP: `HTTPBodyDecoder`, `HTTPCharset`, `JSONPrettyPrinter`, `SensitiveHeaderClassifier`, `CurlCommandBuilder`.
- **Key classes:** `ProxyServer` (starts/stops the NIO server), `TrafficStore` (live capture in `transactions`), `BreakpointEngine` (rule evaluation and traffic pausing).

### LensMCP (Swift Package — MCP server for AI clients)

Lets AI agents (Claude Code, Codex, Cursor) read captured traffic.

- **LensMCPProtocol** (Foundation only) — `MCPSession` (legacy `initialize`-based JSON-RPC), `LensToolCatalog`, the bridge ↔ app wire format and Unix-socket `LineChannel`.
- **LensMCPServer** (app side) — `MCPToolbox.call(name, arguments)` runs the tools on a `TrafficSnapshot`; `MCPSocketServer` serves bridges at `~/Library/Application Support/Lens/mcp.sock` (`LENS_MCP_SOCKET` overrides).
- **LensMCPBridge** — the stdio bridge and the `lens` CLI, one executable built by the `LensMCPBridgeTool` Xcode target into `Lens.app/Contents/MacOS/lens-mcp` (CLI when named `lens` or given arguments). `swift run lens-mcp-dev` runs it from the package.
- App side: `MCPController` (in `LensCoreKit`, owned by `AppState`, started by `activateMCP()` after launch, never in test hosts) and Settings › MCP.

### LensHelper (XPC Privileged Helper Daemon)

A launchd daemon registered via `SMAppService.daemon`. Runs `networksetup` commands as root for system proxy management.

- **HelperToolProtocol** — XPC interface (duplicated in both Lens and LensHelper targets, must be kept in sync).
- DEBUG builds require `load_helper.sh` for manual daemon registration (SMAppService requires Developer ID signing).

### Lens (SwiftUI macOS app — UI layer)

- **ProxyCoordinator** (in the `LensCoreKit` module, `Modules/Core/`) bridges ProxyEngine ↔ SwiftUI. It owns `ProxyServer`, `TrafficStore`, `BreakpointEngine` and applies rules through `setRules` and `applyFolderSwitches`. `LensCoreKit` also holds `MCPController`, `RequestSender`, the agent breakpoint watchdog and network approval. The headless core (`LensCore`) runs them.
- **AppState** holds app-wide observable state including `SystemProxyManager`, `CertificateTrustManager`, `NetworkMonitor`.
- **SystemProxyManager** — XPC-based system proxy control with crash-safe recovery (process watching) and orphan detection at app startup (`checkAndCleanOrphanedProxy`).
- **NetworkMonitor** — `NWPathMonitor` wrapper detecting VPN activity and network state changes in real time.
- Uses `@Observable` macro (not `ObservableObject`) and `@MainActor` for thread safety. NIO event loop callbacks use `nonisolated` wrappers to dispatch to the main actor.
- Views organized by feature: Sidebar, TrafficList, Detail, Breakpoint, Certificate, Settings, Health, DeviceSetup.

### Key Patterns

- **NIO pipeline handler ordering is critical** — encoder must be added before decoder
- **HTTPProxyHandler uses an enum-based state machine** (idle → connecting → relaying)
- **SessionTracker** is a shared object for request/response UUID matching across handlers
- **Crash-safe proxy recovery** — Belt + suspenders: Layer 1 (ProcessWatcher monitors app PID via DispatchSource, instantly disables proxy on crash) + Layer 2 (orphan detection at app startup).
- Tests use `NIOEmbedded` for handler testing and Swift Testing framework (`@Test`, `#expect`) not XCTest.

## Design System
Always read DESIGN.md before making any visual or UI decisions.
All font choices, colors, spacing, and aesthetic direction are defined there.
Do not deviate without explicit user approval.
In QA mode, flag any code that doesn't match DESIGN.md.
