// Scripts/install-release installs the latest release unless KAIRO_VERSION names one. The
// version it installs is the one in the archive's name, kairo-<version>-<triple>, so a release
// tagged v0.3.3-patch.1 that holds kairo-0.3.3-* archives installs as 0.3.3. A directory with a
// SHA256SUMS and one archive stands in for the release (KAIRO_BASE_URL, a file:// URL).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/src/kairo-7.8.9-x86_64-linux-musl/bin %t/rel
// RUN: printf '#!/bin/sh\necho kairo-7.8.9\n' > %t/src/kairo-7.8.9-x86_64-linux-musl/bin/kairo && chmod +x %t/src/kairo-7.8.9-x86_64-linux-musl/bin/kairo
// RUN: cd %t/src && tar -cJf %t/rel/kairo-7.8.9-x86_64-linux-musl.tar.xz kairo-7.8.9-x86_64-linux-musl
// RUN: cd %t/rel && { sha256sum kairo-7.8.9-x86_64-linux-musl.tar.xz || shasum -a 256 kairo-7.8.9-x86_64-linux-musl.tar.xz; } > SHA256SUMS
//
// No KAIRO_VERSION: the release's own archive for the target, installed under its version.
// RUN: env KAIRO_PREFIX=%t/latest KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s --check-prefix=LATEST
// LATEST: installing the latest Kairo release for x86_64-linux-musl
// LATEST: found Kairo 7.8.9
// LATEST: checksum ok
// LATEST: installed to {{.*}}/latest/share/kairo/7.8.9
// RUN: %t/latest/bin/kairo | %FileCheck %s --check-prefix=RAN
// RAN: kairo-7.8.9
//
// A version that names a patch tag, not the compiler: the archive's version wins.
// RUN: env KAIRO_VERSION=7.8.9-patch.1 KAIRO_PREFIX=%t/patch KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s --check-prefix=PATCH
// PATCH: installing Kairo 7.8.9-patch.1 for x86_64-linux-musl
// PATCH: found Kairo 7.8.9
// PATCH: installed to {{.*}}/patch/share/kairo/7.8.9
//
// An exact version is taken as given.
// RUN: env KAIRO_VERSION=7.8.9 KAIRO_PREFIX=%t/exact KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s --check-prefix=EXACT
// EXACT: installing Kairo 7.8.9 for x86_64-linux-musl
// EXACT-NOT: found Kairo
// EXACT: installed to {{.*}}/exact/share/kairo/7.8.9
//
// A target the release has no archive for lists the ones it has.
// RUN: { env KAIRO_PREFIX=%t/none KAIRO_TRIPLE=riscv64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: error: no archive for riscv64-linux-musl in this release
// NONE: available: x86_64-linux-musl
