# App-owned original IPA backup bridge

**Status: unintegrated prototype.** The app target currently uses `arm64e`; the Go library builds as `arm64` and cannot be linked into that target through the standard build. This directory is not connected to the app's backup button and does not provide a usable download feature. No real Apple account login or download has been tested. The app architecture, authentication implementation, and existing kernel components have not been changed to work around this limitation.

This Go package is built inside the pinned ipatool module by the app's build tooling. It calls the upstream public API for normal account authentication and licensed original-package downloads. It does not install apps, read the system Apple account, purchase apps, choose a replacement version, or change authentication/DRM algorithms.

The app supplies `DGStoreKeychainRead`, `DGStoreKeychainWrite`, and `DGStoreKeychainRemove`. One `vault-v1` Keychain value owns the account session, cookies, and installation identity. Password fields are stripped before writing. Only sanitized status codes and a masked email cross back to Swift.

Every JSON request needs a UUID `operationID`. Actions are `status`, `login`, `logout`, and `download`. Downloads take positive `appStoreID` and `versionID`, a `bundleID`, `name`, and a new `.ipa` `outputPath` inside the app's temporary directory. Swift must validate the returned package's app ID and external version ID before publishing it as a successful local backup.

Successful replies use `ok:true, code:"ok"`. An empty account status uses `ok:true, code:"no_account"`. Errors use `ok:false` with `no_account`, `auth_code_required`, `auth_rejected`, `session_expired`, `app_not_owned`, `cancelled`, `storage`, `download_failed`, `login_failed`, `busy`, or `invalid_request`. A successful download additionally returns `path` equal to the requested output path.

`DGStoreCancel(operationID)` cancels only that request. The public upstream download API accepts a context. Its login API does not, so a cancelled login remains active until it returns and its result is then discarded. A failed login never replaces a previously saved account. Verification-code retries reuse the same in-memory client and cookies for up to five minutes.

State tests use a fake Apple client and synthetic files only. Run with `go test -tags storebridge_test` from this package after staging it inside the fixed upstream module. Passing these tests does not verify real Apple login, on-device library execution, or a real account download.
