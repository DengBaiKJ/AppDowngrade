#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
PROJECT_DIR=$(CDPATH='' cd -- "$SCRIPT_DIR/../.." && pwd)
BUILD_DIR="$PROJECT_DIR/build/store-backup"
DEPENDENCIES="$BUILD_DIR/dependencies"
IPATOOL_REVISION=001d889896fcb118546443c5dfe0997d11b74f56
UNICORN_REVISION=a53ddc9ac6d65b24936d4a37917333fcd816cfd0
IPATOOL_SOURCE="$BUILD_DIR/source/ipatool-$IPATOOL_REVISION"
UNICORN_SOURCE="$BUILD_DIR/source/unicorn-$UNICORN_REVISION"
UNICORN_FRAMEWORK="$DEPENDENCIES/unicorn-2.1.4-xcf-a53ddc9/Unicorn.xcframework"

prepare() {
    mkdir -p "$DEPENDENCIES" "$BUILD_DIR/source" "$BUILD_DIR/products"
    python3 - "$DEPENDENCIES" "$BUILD_DIR/source" <<'PY'
from pathlib import Path
from urllib.request import urlopen
import hashlib, tarfile, zipfile
deps, source = map(Path, __import__('sys').argv[1:])
items = [
    ('Unicorn-2.1.4-xcf-a53ddc9.xcframework.zip',
     'https://github.com/mahee96/unicorn/releases/download/2.1.4-xcf-a53ddc9/Unicorn.xcframework.zip',
     '52e4ac9e2d704c4941adc2c381df8706aabf673dc843611a90b33ad349d562db'),
    ('unicorn-a53ddc9ac6d65b24936d4a37917333fcd816cfd0.tar.gz',
     'https://codeload.github.com/mahee96/unicorn/tar.gz/a53ddc9ac6d65b24936d4a37917333fcd816cfd0',
     '92d45a779879c1ddb541c40407980ad3573d4ee050e4a1679d0cec18ad9460c3'),
]
for name, url, digest in items:
    path = deps / name
    if not path.exists():
        stage = path.with_suffix(path.suffix + '.partial')
        with urlopen(url, timeout=60) as response, stage.open('wb') as output:
            while chunk := response.read(1024 * 1024):
                output.write(chunk)
        with stage.open('rb') as f:
            if hashlib.file_digest(f, 'sha256').hexdigest() != digest:
                raise RuntimeError(f'Checksum mismatch: {name}')
        stage.rename(path)
    with path.open('rb') as f:
        if hashlib.file_digest(f, 'sha256').hexdigest() != digest:
            raise RuntimeError(f'Checksum mismatch: {name}')
framework = deps / 'unicorn-2.1.4-xcf-a53ddc9'
if not framework.exists():
    with zipfile.ZipFile(deps / items[0][0]) as archive:
        for item in archive.infolist():
            p = Path(item.filename)
            if p.is_absolute() or '..' in p.parts or (item.external_attr >> 16) & 0o170000 == 0o120000:
                raise RuntimeError('Unsafe archive entry')
        archive.extractall(framework)
unicorn = source / 'unicorn-a53ddc9ac6d65b24936d4a37917333fcd816cfd0'
if not unicorn.exists():
    with tarfile.open(deps / items[1][0]) as archive:
        archive.extractall(source, filter='data')
print('Pinned Unicorn artifacts verified.')
PY
    if [ ! -f "$IPATOOL_SOURCE/.archive-revision" ]; then
        local local_cache=${IPATOOL_LOCAL_CACHE:-/Users/jinjin/登拜助手/.build/store-helper/ipatool-$IPATOOL_REVISION}
        local source_tar="$DEPENDENCIES/ipatool-$IPATOOL_REVISION.tar"
        if [ ! -f "$source_tar" ]; then
            git -C "$local_cache" cat-file -e "$IPATOOL_REVISION^{commit}"
            git -C "$local_cache" archive --format=tar -o "$source_tar" "$IPATOOL_REVISION"
        fi
        mkdir -p "$IPATOOL_SOURCE"
        tar -xf "$source_tar" -C "$IPATOOL_SOURCE"
        printf '%s\n' "$IPATOOL_REVISION" > "$IPATOOL_SOURCE/.archive-revision"
    fi
    test "$(cat "$IPATOOL_SOURCE/.archive-revision")" = "$IPATOOL_REVISION"
}

build_macos_tci() {
    local native_build="$BUILD_DIR/unicorn-macos-tci"
    cmake -S "$UNICORN_SOURCE" -B "$native_build" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DUNICORN_ARCH=aarch64 \
        -DUNICORN_ENABLE_TCI=ON -DBUILD_SHARED_LIBS=OFF \
        -DUNICORN_BUILD_TESTS=OFF -DUNICORN_INSTALL=OFF
    cmake --build "$native_build" --parallel 4
}

smoke() {
    build_macos_tci
    local smoke_dir="$BUILD_DIR/smoke"
    mkdir -p "$smoke_dir"
    cat > "$smoke_dir/add.c" <<'C'
#include <stdio.h>
#include <stdint.h>
#include <unicorn/unicorn.h>

int main(void) {
    uc_engine *engine = NULL;
    uc_err result = uc_open(UC_ARCH_ARM64, UC_MODE_ARM, &engine);
    if (result != UC_ERR_OK) return 1;
    const uint8_t add[] = {0x02, 0x00, 0x01, 0x8b};
    uint64_t x0 = 19, x1 = 23, x2 = 0;
#define CHECK(call) do { result = (call); if (result != UC_ERR_OK) { \
    fprintf(stderr, "CPU smoke: %s\n", uc_strerror(result)); uc_close(engine); return 2; } } while (0)
    CHECK(uc_mem_map(engine, 0x1000, 4096, UC_PROT_ALL));
    CHECK(uc_mem_write(engine, 0x1000, add, sizeof(add)));
    CHECK(uc_reg_write(engine, UC_ARM64_REG_X0, &x0));
    CHECK(uc_reg_write(engine, UC_ARM64_REG_X1, &x1));
    CHECK(uc_emu_start(engine, 0x1000, 0x1004, 0, 1));
    CHECK(uc_reg_read(engine, UC_ARM64_REG_X2, &x2));
    CHECK(uc_close(engine));
    if (x2 != 42) return 3;
    puts("Unicorn TCI AArch64 smoke passed: 19 + 23 = 42");
    return 0;
}
C
    xcrun clang -arch arm64 -mmacosx-version-min=13.0 \
        -I "$UNICORN_SOURCE/include" "$smoke_dir/add.c" \
        "$BUILD_DIR/unicorn-macos-tci/libunicorn.a" -lpthread -lm -o "$smoke_dir/add"
    "$smoke_dir/add"
}

build_bridge() {
    local platform="$1" sdk goos target slice
    case "$platform" in
        ios-arm64) sdk=iphoneos; goos=ios; target=arm64-apple-ios16.0; slice=ios-arm64 ;;
        simulator-arm64) sdk=iphonesimulator; goos=ios; target=arm64-apple-ios16.0-simulator; slice=ios-arm64_x86_64-simulator ;;
        macos-arm64) sdk=macosx; goos=darwin; target=arm64-apple-macos13.0; slice=macos-arm64_x86_64 ;;
        *) printf 'Unknown platform: %s\n' "$platform" >&2; exit 2 ;;
    esac
    local adapter="$IPATOOL_SOURCE/cmd/appdowngrade-bridge"
    mkdir -p "$adapter" "$BUILD_DIR/products/$platform"
    python3 - "$SCRIPT_DIR" "$adapter" <<'PY'
import pathlib, shutil, sys
source, destination = map(pathlib.Path, sys.argv[1:])
files = [p for p in source.iterdir() if p.suffix in ('.go', '.c', '.h', '.m') and not p.name.endswith('_test.go')]
if not any(p.suffix == '.go' for p in files):
    raise SystemExit('Go adapter source is not available yet.')
for p in files:
    shutil.copy2(p, destination / p.name)
PY
    local sdk_path compiler
    sdk_path=$(xcrun --sdk "$sdk" --show-sdk-path)
    compiler=$(xcrun --sdk "$sdk" --find clang)
    (
        cd "$IPATOOL_SOURCE"
        GOOS="$goos" GOARCH=arm64 CGO_ENABLED=1 CC="$compiler" \
        CGO_CFLAGS="-target $target -isysroot $sdk_path" \
        CGO_LDFLAGS="-target $target -isysroot $sdk_path" \
        go build -mod=readonly -trimpath -buildmode=c-archive \
            -o "$BUILD_DIR/products/$platform/libStoreBackup.a" ./cmd/appdowngrade-bridge
    )
    if [ "$platform" = macos-arm64 ]; then
        build_macos_tci
        printf '%s\n' "$BUILD_DIR/unicorn-macos-tci/libunicorn.a" > "$BUILD_DIR/products/$platform/unicorn-library.txt"
    else
        printf '%s\n' "$UNICORN_FRAMEWORK/$slice/libunicorn.a" > "$BUILD_DIR/products/$platform/unicorn-library.txt"
    fi
    printf 'Built %s\n' "$BUILD_DIR/products/$platform/libStoreBackup.a"
}

action=${1:-build}
prepare
case "$action" in
    prepare) ;;
    smoke) smoke ;;
    build)
        shift || true
        if [ "$#" = 0 ]; then set -- ios-arm64 simulator-arm64 macos-arm64; fi
        for platform in "$@"; do build_bridge "$platform"; done
        ;;
    *) printf 'Usage: %s {prepare|smoke|build [ios-arm64 simulator-arm64 macos-arm64]}\n' "$0" >&2; exit 2 ;;
esac
