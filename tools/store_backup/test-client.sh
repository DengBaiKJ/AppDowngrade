#!/bin/bash
set -euo pipefail
script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
project_dir=$(CDPATH='' cd -- "$script_dir/../.." && pwd)
test_dir=$(mktemp -d /tmp/AppDowngrade-store-tests.XXXXXX)
trap 'rm -rf "$test_dir"' EXIT

python3 - "$test_dir/sample.ipa" <<'PY'
import plistlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w', zipfile.ZIP_DEFLATED) as archive:
    archive.writestr('Payload/Sample.app/Info.plist', plistlib.dumps({
        'CFBundleIdentifier': 'org.example.backup', 'CFBundleShortVersionString': '2.0',
        'CFBundleVersion': '20', 'CFBundleName': 'Sample'}))
    archive.writestr('iTunesMetadata.plist', plistlib.dumps({
        'itemId': 42, 'softwareVersionExternalIdentifier': 1001}))
PY
xcrun swiftc -swift-version 5 -warnings-as-errors -parse-as-library \
    "$project_dir/demo/app/original_ipa_info.swift" \
    "$project_dir/demo/app/original_ipa_store.swift" \
    "$script_dir/prototype/store_backup_client.swift" \
    "$script_dir/prototype/store_backup_client_tests.swift" \
    -o "$test_dir/client-tests"
"$test_dir/client-tests" "$test_dir/sample.ipa"
