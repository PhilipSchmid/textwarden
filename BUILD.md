# Building TextWarden

TextWarden combines a Swift macOS app with a Rust static library. The standard build creates a universal grammar engine for Intel and Apple Silicon, generates the Apple Help Book, then builds the app with Xcode.

## Prerequisites

- Xcode 26 or later, including the Command Line Tools
- Rust 1.95 or later, installed with [rustup](https://rustup.rs/)
- The `x86_64-apple-darwin` and `aarch64-apple-darwin` Rust targets
- [Pandoc](https://pandoc.org/) for the Help Book
- [`web-ext`](https://extensionworkshop.com/documentation/develop/getting-started-with-web-ext/) and Mozilla API credentials for release builds

The app's deployment target is macOS 14. Apple Intelligence code uses the macOS 26 SDK behind availability checks. CI builds and tests on macOS 26 (Apple Silicon) and macOS 15 (Intel), retaining the macOS 14 deployment target and Xcode 16.2 compatibility check. GitHub retired macOS 14 runners, so runtime testing on macOS 14 requires a separate Mac. Newer APIs and their checks are availability-gated.

Install the tools and targets:

```bash
xcode-select --install
rustup update stable
rustup target add x86_64-apple-darwin aarch64-apple-darwin
brew install pandoc web-ext
```

SwiftFormat and SwiftLint are also required for the local CI checks:

```bash
brew install swiftformat swiftlint
```

Confirm the active toolchain:

```bash
xcodebuild -version
rustc --version
rustup target list --installed
pandoc --version
```

## Build from the Command Line

Run the repository's build target:

```bash
make build
```

This target performs two steps in order:

1. `Scripts/build-rust.sh` builds `GrammarEngine` for Intel and Apple Silicon, then combines both archives as `GrammarEngine/target/libgrammar_engine_universal.a`.
2. `make build-swift` builds the `TextWarden` scheme in Release configuration. Its Help Book phase regenerates and bundles `CONFIGURATION.md` and `TROUBLESHOOTING.md` with Pandoc on every build, including archives.

The first build also resolves Cargo and Swift Package Manager dependencies.

## Build and Run

Local Debug and Release builds both use **TextWarden Dev**. Look for the diagonal **DEV** ribbon on the app icon. Quit the release before
live testing so only one copy monitors typing. Run the following command to build, install, and launch Dev.

```bash
make run
```

On the first run, grant **TextWarden Dev** access under **System Settings → Privacy
& Security → Accessibility**. Choose `/Applications/TextWarden Dev.app` if you need
to add it. Leave the TextWarden release entry enabled. Use the same Apple
Development signing identity for subsequent builds. A different certificate or
ad hoc signing can require another grant.

Xcode Run uses the same Dev identity from DerivedData. Local installs replace
only `/Applications/TextWarden Dev.app`. Dev uses the `io.textwarden.TextWarden.Dev`
preferences domain and separate TextWarden Dev folders in Application Support
and Logs. It leaves automatic updates and browser registration to the release.
The maintainer release script explicitly selects the production name and ID for
the archive. A local Release build still uses the Dev identity.

Other useful targets:

| Command | Purpose |
| --- | --- |
| `make run-only` | Launch the installed Dev app without rebuilding |
| `make install` | Install the local Dev build in `/Applications` |
| `make kill` | Stop TextWarden Dev |
| `make status` | Show whether TextWarden Dev is running |
| `make xcode` | Open `TextWarden.xcodeproj` |

## Browser Extension

The app build includes the shared extension files, native messaging helper, and Safari app extension. Use the installed release for live browser connections. Open **Settings → Browser Extensions** and choose **Install Extension…** beside your browser. Chrome, Brave, and Vivaldi use Developer mode, and Firefox/Zen development builds use temporary add-ons. Release builds include a Mozilla-signed Firefox/Zen XPI. Safari development builds require an appropriate signing identity; unsigned builds additionally require Safari’s development setting for unsigned extensions. See the [extension guide](BrowserExtension/README.md).

`make test-browser` checks the browser runtime and packaging with Node.js and Python 3.

## Build in Xcode

Open `TextWarden.xcodeproj` and select the **TextWarden** scheme. The Xcode project builds the Rust library and regenerates the Help Book automatically. Pandoc must be installed before building:

```bash
open TextWarden.xcodeproj
```

Then press `⌘B` to build or `⌘R` to run.

## Tests and Checks

Run both the locked Rust test suite and the selected Swift unit and integration tests:

```bash
make test
```

Run the same formatting, linting, testing, and build gates used before a commit:

```bash
make ci-check
```

The seven local gates are Rust formatting, Clippy, SwiftFormat, SwiftLint, Rust tests, Swift tests, and a full build.

Targeted commands are also available:

```bash
make test-rust
make test-swift
make test-desktop  # Includes tests that open windows on the current desktop
make lint
make fmt
```

Local Swift tests skip the visible Quick Rewrite, Compose, and onboarding checks by default, including when run from Xcode or `make ci-check`. Both macOS CI test jobs enable those checks. Use `make test-desktop` to include them in a local Swift run. See the [live testing guide](docs/testing/README.md) for checks that drive other apps.

Run `make grammar-eval` to compare the selected-engine pipeline with each engine's direct corrections. It reports correction F1, clean controls and latency in Release. Use `EVAL_ENGINE=Harper` to run just the built-in engine. The LanguageTool evaluation uses a server on the same Mac and also works without internet access once installed. [Corpus and scoring](docs/testing/GRAMMAR-ENGINE-COMPARISON.md)

Run `make grammar-memory` with the Homebrew `languagetool` formula installed to measure the physical memory used during English checks. It starts a fresh TextWarden test host for each engine and a temporary loopback LanguageTool server on a separate port.

Run `make harper-memory` on macOS to isolate Harper. It measures the library alone and TextWarden’s Rust analyzer with its optional word lists on and off. Each configuration runs in a fresh process on the same English passages. This target requires only the Rust build prerequisites.

With the Homebrew LanguageTool service listening on localhost:8081, run `TEST_RUNNER_TEXTWARDEN_TEST_LANGUAGETOOL=1 make test-swift` to check Automatic and explicit language choices against misspelled and corrected passages in nine non-English languages. The live tests cover replacement ranges after emoji, Swiss and German spelling, Portuguese regional spelling, and English dialect and dictionary settings. The suite also starts a temporary HTTP server to test timeouts, cancellations, redirects and invalid or oversized replies.

### Testing writing providers

TextWarden Dev uses a separate usage file and keeps API keys in memory until quit. It needs no provisioning profile for writing providers. The release app uses a private Keychain group. Developer ID exports need the matching Developer ID distribution profile installed on the release Mac. If it is missing, an authorized maintainer can export the production archive once in Xcode Organizer with automatic signing enabled. Subsequent local exports use the installed profile. The unsigned CI configuration can exercise provider behavior with synthetic inputs. Set `TEST_RUNNER_TEXTWARDEN_TEST_KEYCHAIN=1` when running the Swift tests under the provisioned release identity to exercise Keychain save, replacement and removal.

To exercise the local writing provider, start Ollama with a downloaded text model and run the opt-in test. This uses synthetic passages, temporary settings and a separate usage file. The example tag is a local alias for the text weights from [Google’s Gemma 4 E4B release](https://huggingface.co/google/gemma-4-E4B-it-qat-q4_0-gguf). Replace the tag and port to match the local server.

```sh
TEST_RUNNER_TEXTWARDEN_TEST_OLLAMA_PORT=11434 \
TEST_RUNNER_TEXTWARDEN_TEST_OLLAMA_MODEL=google/gemma4:e4b-qat \
xcodebuild test -scheme TextWarden -destination 'platform=macOS' \
  -only-testing:TextWardenTests/WritingProviderTests/testLiveLoopbackWriting
```

The test exercises model discovery, generation, structured review, Quick Rewrite, both Compose modes, token accounting and the automatic review cooldown. Inspect the synthetic outputs in the test attachment for changes in meaning.

## Clean Builds

```bash
make clean          # Clean the Xcode build
make clean-derived  # Remove TextWarden DerivedData
make clean-all      # Clean Cargo, Xcode, and DerivedData outputs
```

`make clean-all` removes local build artifacts. It does not delete source files.

## Troubleshooting

### A Rust target is missing

```bash
rustup target add x86_64-apple-darwin aarch64-apple-darwin
```

### Cargo uses the wrong Rust installation

If both Homebrew Rust and rustup are installed, check which binaries your shell resolves:

```bash
which rustup
which rustc
rustup show active-toolchain
```

The build script prefers the active rustup toolchain. If Homebrew's `rust` package is shadowing it, remove that package or fix your `PATH`, then run `rustup update stable`.

### The universal Rust library is missing

Build it directly and inspect its architectures:

```bash
make build-rust
lipo -info GrammarEngine/target/libgrammar_engine_universal.a
```

The result should contain `x86_64` and `arm64`.

### Pandoc is missing

```bash
brew install pandoc
make help-book
```

### Accessibility permission does not update

Development builds can appear as a new app identity after signing or location changes. Check that **TextWarden Dev** is enabled in **System Settings → Privacy & Security → Accessibility** and matches the copy you launched. Leave the release entry alone.

See [CONTRIBUTING.md](CONTRIBUTING.md) for the development workflow and [ARCHITECTURE.md](ARCHITECTURE.md) for the Swift, Rust, and Accessibility design.
