# Contributing

Open an issue before a large change, so we can agree on it first. Do the same for any change, however small, to certificates (`ProxyEngine/Sources/ProxyEngine/Certificate`), the privileged helper (`LensHelper`) or `.github/workflows`. Issues can be in English or Korean. Report a vulnerability as [SECURITY.md](SECURITY.md) says, not in an issue.

## Build

Lens needs macOS 26, Xcode 26 and [mise](https://mise.jdx.dev).

```bash
mise install
TUIST_DEVELOPMENT_TEAM=<your team ID> tuist generate
```

Your team ID is in Xcode › Settings › Accounts; a free Apple Account works. With a team of your own the app is built without iCloud sync, because the iCloud container belongs to this project's team. A development build keeps its data in `~/Library/Application Support/Lens Dev`, apart from an installed Lens. Only the root certificate is shared: both use the one in `~/Library/Application Support/Lens`, so rotating it in a development build replaces it for the installed Lens too.

Build and run the `Lens-Development` scheme. The app can't register its helper in a Debug build, so load it once with `./load_helper.sh` (it asks for your password) to let Lens turn the system proxy on and off.

Signing in needs the development backend's publishable key, which isn't in the repository. Lens works without an account.

To build without signing, as CI does, add `CODE_SIGNING_ALLOWED=NO` to `xcodebuild`.

## Test

```bash
cd ProxyEngine && swift test
cd LensMCP && swift test
xcodebuild test -workspace Lens.xcworkspace -scheme Lens-Development -only-testing:LensTests -skipMacroValidation
```

## Before a pull request

```bash
mise exec -- swiftformat .
mise exec -- swiftlint lint
scripts/check-rules.py
```

- `CLAUDE.md` describes the architecture and the rules for code, comments and documents. They hold for people as much as for agents.
- `DESIGN.md` decides how the UI looks. `docs/localization.md` covers new text; Korean can be left to us.
- After changing a package, run `scripts/third-party-notices.py --checkouts <DerivedData>/SourcePackages/checkouts`.

## The pull request

- Write the title, description, commits and review replies in English.
- Title it `type(scope): summary`, such as `fix(proxy): close idle connections`. It becomes the commit on `main`.
- Make one change per pull request.
- Fill in every section of the template. Under Testing, give the commands you ran and their results, and what you could not test.

## Using AI

AI-assisted changes are welcome and held to the same standard. You are the author: read every line before you ask for a review (open a draft until then), and be ready to explain it and answer reviews yourself. Name the tool and what it did under AI use. We close pull requests that claim tests nobody ran, or whose author can't explain them.

## License

Contributions are under the [Apache License 2.0](LICENSE), as its section 5 says. There is nothing to sign.
