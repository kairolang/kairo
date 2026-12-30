// Scripts/install-release says that it clears the macOS quarantine mark, and why, before it does.
// A zip with one program stands in for a macOS release, and a script for xattr

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// The path is macOS's, and a Windows runner has no unzip for it
// UNSUPPORTED: system-windows
// RUN: rm -rf %t && mkdir -p %t/src/kairo-0.3.4-arm64-apple-macosx11.0/bin %t/rel %t/path
// RUN: printf '#!/bin/sh\necho kairo\n' > %t/src/kairo-0.3.4-arm64-apple-macosx11.0/bin/kairo && chmod +x %t/src/kairo-0.3.4-arm64-apple-macosx11.0/bin/kairo
// RUN: cd %t/src && python3 -m zipfile -c ../rel/kairo-0.3.4-arm64-apple-macosx11.0.zip kairo-0.3.4-arm64-apple-macosx11.0
// RUN: printf '#!/bin/sh\necho "xattr ran: $1 $2"\n' > %t/path/xattr && chmod +x %t/path/xattr
// RUN: env "PATH=%t/path:$PATH" KAIRO_PREFIX=%t/p KAIRO_NO_SYSROOT=1 sh %S/../../../Scripts/install-release --archive %t/rel/kairo-0.3.4-arm64-apple-macosx11.0.zip 2>&1 | %FileCheck %s
// CHECK: clearing the macOS quarantine mark: these programs are not notarized by Apple
// CHECK-NEXT: xattr ran: -dr com.apple.quarantine
