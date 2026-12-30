# Store backup build dependencies

This bridge integrates the ordinary account/download API only. It does not use
the reference application's helper, private entitlements, installation code,
local patches, account synchronization, or kernel facilities.

## ipatool

- Repository: <https://github.com/majd/ipatool>
- Commit: `001d889896fcb118546443c5dfe0997d11b74f56`
- License: MIT, retained as `LICENSE` in the clean source archive.
- Source: <https://github.com/majd/ipatool/archive/001d889896fcb118546443c5dfe0997d11b74f56.tar.gz>
- Build input is `git archive` of this commit, not a copy of an edited worktree.
  Set `IPATOOL_LOCAL_CACHE` to a Git checkout containing this commit on another
  machine. All generated files are under `build/store-backup`.
- Upstream `go.mod` and `go.sum` pin Go dependencies; the required Go version is
  1.26.5. This integration does not modify upstream authentication code.

## Unicorn interpreter

- Repository: <https://github.com/mahee96/unicorn>
- Release: `2.1.4-xcf-a53ddc9`
- Commit: `a53ddc9ac6d65b24936d4a37917333fcd816cfd0`
- License: GPL-2.0, see source `COPYING` and retained source headers. Retain the
  corresponding source archive and build instructions with binary distribution.
- Source: <https://codeload.github.com/mahee96/unicorn/tar.gz/a53ddc9ac6d65b24936d4a37917333fcd816cfd0>
- Source archive SHA-256:
  `92d45a779879c1ddb541c40407980ad3573d4ee050e4a1679d0cec18ad9460c3`
- XCFramework: <https://github.com/mahee96/unicorn/releases/download/2.1.4-xcf-a53ddc9/Unicorn.xcframework.zip>
- XCFramework SHA-256:
  `52e4ac9e2d704c4941adc2c381df8706aabf673dc843611a90b33ad349d562db`
- Download size: 9,064,475 bytes; source archive: 4,268,712 bytes.

The release's iOS device and simulator slices use its existing
`UNICORN_ENABLE_TCI=ON` configuration. The macOS release slice uses JIT and is
deliberately not used here. For macOS verification, the script builds this same
unmodified source with the documented interpreter option and `UNICORN_ARCH=aarch64`.
No executable-memory privilege or private entitlement is added.

The public `unicorn.h` and `arm64.h` are byte-for-byte identical to Unicorn
2.1.4 used by the reference. This confirms header compatibility, not runtime
correctness. A generic AArch64 addition smoke exercises the interpreter without
accounts, authentication payloads, downloaded apps, or device access.

## Commands

```sh
bash tools/store_backup/build.sh prepare
bash tools/store_backup/build.sh smoke
bash tools/store_backup/build.sh build ios-arm64 simulator-arm64 macos-arm64
```

Build outputs are C static archives plus generated C headers. Final consumers
must link the appropriate interpreter archive (path recorded alongside each
output) and export its `uc_*` symbols for the upstream library loader. This does
not change the main application's target architecture. arm64e compatibility and
real-account behavior require separate verification; a successful arm64 build
alone does not establish either.

## Verification and current integration blocker

- macOS arm64, unmodified interpreter build: the generic AArch64 addition smoke
  passed (`19 + 23 = 42`); log: `build/store-backup/smoke-build.log`.
- The production Go bridge built for iOS arm64 as
  `products/ios-arm64/libStoreBackup.a` (73,034,912 bytes at this check).
  Exported API: `DGStoreRequest`, `DGStoreFree`, `DGStoreCancel`.
- A tiny iOS arm64 C consumer with local dummy Keychain callbacks links this
  archive. This test does not call authentication or download anything.
- The same consumer built for **arm64e fails ordinary linking**: the linker
  rejects arm64 object files and cannot resolve the bridge functions.
- Independently, a pure-C arm64 dynamic library containing only an addition
  function also fails ordinary linking into an arm64e consumer. Switching to a
  dynamic framework is therefore not an established solution.
- The release's iOS and simulator object files declare minimum OS **26.5**;
  consumers targeting 16.0 receive deployment-version warnings. Supporting an
  older deployment target would require rebuilding the same unmodified
  interpreter with that target, after resolving the Go/arm64e blocker.
- No iOS simulator runtime is installed here. iOS device/simulator execution,
  real accounts, and real downloads are not verified. Main project architecture
  and settings remain untouched. No Mach-O subtype modification, private loader,
  ignored architecture check, or additional privilege is used.

Relevant platform references:
[Go supported architectures](https://go.dev/doc/install/source),
[Apple pointer-authentication guidance](https://developer.apple.com/documentation/security/preparing-your-app-to-work-with-pointer-authentication).
