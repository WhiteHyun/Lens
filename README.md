# Lens

A macOS HTTP/HTTPS debugging proxy built with SwiftUI and Swift NIO. It captures, inspects and changes the traffic of this Mac, iOS simulators and devices, and Android.

## Features

- **Capture** HTTP, HTTPS and WebSocket traffic, decrypted with a certificate made for each host
- **Rules** that answer locally (Map Local), change (Rewrite) or pause (Breakpoints) a request or response, for all traffic or only chosen devices
- **Collections** of saved requests with variables, environments, auth and OAuth 2.0
- **Spaces** that keep each project's rules, collections and theme apart, synchronized with iCloud
- **AI clients** read the traffic and, when allowed, change rules through a built-in MCP server and the `lens` command
- **Crash-safe system proxy**: a helper turns the system proxy off if Lens quits unexpectedly

## Install

Lens needs macOS 26 or later. [Download it](https://lens.whitehyun.com/download/) or use Homebrew:

```bash
brew install --cask whitehyun/lens/lens-proxy
```

## Build

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to build, run and test Lens. [SECURITY.md](SECURITY.md) explains how to report a vulnerability.

## Structure

| Path | Contents |
| --- | --- |
| `Lens/` | The macOS app |
| `LensCore/` | The background process that runs the proxy |
| `LensHelper/` | The privileged helper for the system proxy |
| `Modules/` | Features, UI, clients and shared logic as Tuist modules |
| `ProxyEngine/` | The proxy engine, a Swift package on Swift NIO |
| `LensMCP/` | The MCP server and the `lens` command |
| `backend/` | The account API |
| `website/` | The website |

## License

Lens is under the [Apache License 2.0](LICENSE). The name, the icon and the music aren't; see [NOTICE](NOTICE). The software Lens includes is listed in [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).
