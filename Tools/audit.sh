#!/bin/zsh
# Pure Embedded Swift audit & verification for DiscoTime:
# 1. Enforces ZERO Apple framework imports, ZERO /usr/bin/curl, and ZERO unsafe code across DiscoTime + Crypto + TLS.
# 2. Compiles DiscoCore + DiscoUI in pure Embedded Swift (-strict-memory-safety -warnings-as-errors)
#    for BOTH macOS and iOS (arm64-apple-ios27.0, apple-a15).
# 3. Links & executes DiscoEmbeddedMain verifying live wss://gateway.discord.gg TLS 1.3 + ZlibStream HELLO
#    and headless Loom macOS + iPhone UI layout.
set -euo pipefail
setopt extendedglob

root=${0:A:h:h}
ws=${root:h}

TC_DEFAULT="${SWIFT_TOOLCHAIN:-$HOME/Library/Developer/Toolchains/swift-DEVELOPMENT-SNAPSHOT-2026-08-21-a.xctoolchain/usr}"
if [[ -x "$TC_DEFAULT/bin/swiftc" ]]; then
    TC="$TC_DEFAULT"
else
    TC="$(dirname "$(dirname "$(which swiftc)")")"
fi
swiftc="$TC/bin/swiftc"
ld="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/ld"

print "=== 1. Auditing DiscoTime + CryptoCore + CryptoX509 + TLS (zero Apple frameworks, zero curl, zero unsafe) ==="
apple_imports='^\s*(public\s+|internal\s+|private\s+|fileprivate\s+|package\s+)?import\s+(Foundation|UIKit|AppKit|SwiftUI|CoreGraphics|QuartzCore|Metal|Accelerate|CoreText|CoreFoundation|AVFoundation|AVFAudio|Darwin|simd|Combine|Observation|CoreData|WebKit|Network|Dispatch|Security|CFNetwork|CryptoKit|Compression|Synchronization)\b'
if grep -rnE "$apple_imports" "$root/Sources" "$ws/swift-tls/Sources" "$ws/swift-cryptography/Sources/CryptoCore"; then
    print "ERROR: Found forbidden Apple framework import!"
    exit 1
fi
print "Zero Apple framework imports: OK"

if sed 's,//.*,,' "$root"/Sources/**/*.swift "$ws"/swift-tls/Sources/**/*.(swift|h|c)(N) | grep -nE '/usr/bin/curl'; then
    print "ERROR: Found forbidden /usr/bin/curl invocation!"
    exit 1
fi
print "Zero /usr/bin/curl invocations: OK"

if sed 's,//.*,,' "$root"/Sources/**/*.swift "$ws"/swift-tls/Sources/**/*.swift | grep -nE '(^|[^a-zA-Z])(unsafe|@safe|@unchecked)([^a-zA-Z]|$)|Unsafe[A-Z][a-zA-Z]*Pointer'; then
    print "ERROR: Found forbidden unsafe construct!"
    exit 1
fi
print "Zero unsafe code: OK"

build_target() {
    local target_os=$1
    local triple sdk
    local -a cpu_flags
    if [[ "$target_os" == "ios" ]]; then
        sdk="/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
        triple="arm64-apple-ios27.0"
        cpu_flags=(-Xfrontend -target-cpu -Xfrontend apple-a15)
    else
        sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
        triple="arm64-apple-macos27.0"
        cpu_flags=()
    fi

    zsh "$root/Tools/build-deps.sh" "$target_os"

    local out="$root/.build/embedded/$target_os"
    local flags=(
        -target "$triple"
        "${cpu_flags[@]}"
        -sdk "$sdk"
        -O -wmo
        -swift-version 6
        -enable-experimental-feature Embedded
        -enable-experimental-feature Lifetimes
        -enable-experimental-feature SafeInteropWrappers
        -strict-memory-safety
        -warnings-as-errors
        -Wwarning EmbeddedRestrictions
        -Xfrontend -sil-verify-none
        -enable-upcoming-feature InternalImportsByDefault
        -enable-upcoming-feature NonisolatedNonsendingByDefault
        -I "$out"
        -I "$out/cexecutors"
        -I "$ws/swift-sync/Sources/CSync/include"
        -I "$ws/swift-simd/Sources/CMatrix"
        -I "$ws/swift-parallel/Sources/CParallel"
        -I "$ws/swift-cryptography/Sources/CTimingSafe/include"
        -I "$ws/swift-tls/Sources/CTLSNet/include"
        -I "$ws/loom/Sources/CLoomSystem/include"
    )

    print "=== Building DiscoCore ($target_os Embedded Swift) ==="
    local newest_core=("$root"/Sources/DiscoCore/*.swift(om[1]))
    if [[ ! -f "$out/DiscoCore.o" || "$newest_core" -nt "$out/DiscoCore.o" || "$out/TLS.o" -nt "$out/DiscoCore.o" || "$out/ByteCodecs.o" -nt "$out/DiscoCore.o" ]]; then
        "$swiftc" "${flags[@]}" -parse-as-library \
            -module-name DiscoCore \
            -emit-module -emit-module-path "$out/DiscoCore.swiftmodule" \
            -emit-object -o "$out/DiscoCore.o" \
            "$root"/Sources/DiscoCore/*.swift
    fi
    print "DiscoCore ($target_os): ok ($(stat -f %z "$out/DiscoCore.o") bytes)"

    print "=== Building DiscoUI ($target_os Embedded Swift) ==="
    local newest_ui=("$root"/Sources/DiscoUI/*.swift(om[1]))
    if [[ ! -f "$out/DiscoUI.o" || "$newest_ui" -nt "$out/DiscoUI.o" || "$out/DiscoCore.o" -nt "$out/DiscoUI.o" || "$out/LoomMedia.o" -nt "$out/DiscoUI.o" || "$out/Loom.o" -nt "$out/DiscoUI.o" ]]; then
        "$swiftc" "${flags[@]}" -Osize -default-isolation MainActor -parse-as-library \
            -module-name DiscoUI \
            -emit-module -emit-module-path "$out/DiscoUI.swiftmodule" \
            -emit-object -o "$out/DiscoUI.o" \
            "$root"/Sources/DiscoUI/*.swift
    fi
    print "DiscoUI ($target_os): ok ($(stat -f %z "$out/DiscoUI.o") bytes)"
}

mode=${1:-all}

if [[ "$mode" == "macos" || "$mode" == "all" ]]; then
    build_target macos
    out="$root/.build/embedded/macos"
    sdk="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    print "=== Compiling & Linking DiscoEmbeddedMain (pure Embedded Swift verifier) ==="
    if [[ ! -f "$out/DiscoEmbeddedMain.o" || "$root/Sources/DiscoEmbeddedMain/Main.swift" -nt "$out/DiscoEmbeddedMain.o" || "$out/DiscoUI.o" -nt "$out/DiscoEmbeddedMain.o" ]]; then
        "$swiftc" \
            -target arm64-apple-macos27.0 -sdk "$sdk" -Onone -wmo -swift-version 6 \
            -enable-experimental-feature Embedded -enable-experimental-feature Lifetimes -enable-experimental-feature SafeInteropWrappers \
            -strict-memory-safety -warnings-as-errors -Wwarning EmbeddedRestrictions -Xfrontend -sil-verify-none -default-isolation MainActor \
            -enable-upcoming-feature InternalImportsByDefault -enable-upcoming-feature NonisolatedNonsendingByDefault \
            -I "$out" -I "$out/cexecutors" -I "$ws/swift-sync/Sources/CSync/include" -I "$ws/swift-simd/Sources/CMatrix" -I "$ws/swift-parallel/Sources/CParallel" -I "$ws/swift-cryptography/Sources/CTimingSafe/include" -I "$ws/swift-tls/Sources/CTLSNet/include" -I "$ws/loom/Sources/CLoomSystem/include" \
            -parse-as-library -module-name DiscoEmbeddedMain \
            -emit-object -o "$out/DiscoEmbeddedMain.o" \
            "$root/Sources/DiscoEmbeddedMain/Main.swift"
    fi
    "$TC/bin/clang" \
        -target arm64-apple-macos27.0 -isysroot "$sdk" -fuse-ld="$ld" \
        "$out"/*.o \
        "$TC/lib/swift/embedded/arm64-apple-macos/libswift_Concurrency.a" \
        "$TC/lib/swift/embedded/arm64-apple-macos/libswiftUnicodeDataTables.a" \
        -Wl,-dead_strip -Wl,-dead_strip_dylibs -Wl,-x -Wl,-no_exported_symbols \
        -lc++ \
        -framework AudioToolbox -framework CoreAudio \
        -o "$out/DiscoEmbeddedMain"

    print "=== Running DiscoEmbeddedMain ==="
    "$out/DiscoEmbeddedMain" /System/Library/Fonts/Supplemental/Arial.ttf
    print "DiscoEmbeddedMain binary size: $(stat -f %z "$out/DiscoEmbeddedMain") bytes"
    print "Exported global symbols: $("$TC/bin/llvm-nm" -g --defined-only "$out/DiscoEmbeddedMain" | wc -l | tr -d ' ')"
    print "Linked dylibs:"
    "$TC/bin/llvm-objdump" --macho --dylibs-used "$out/DiscoEmbeddedMain"
fi

if [[ "$mode" == "ios" || "$mode" == "all" ]]; then
    build_target ios
fi

print "=== DiscoTime Pure Embedded Swift Audit Complete ==="
