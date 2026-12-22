// Scripts/install-release reads a SHA256SUMS written in sha256sum's binary mode, where a "*"
// precedes each name: the archive is found and its checksum checked.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/src/kairo-7.8.9-x86_64-linux-musl/bin %t/rel
// RUN: printf '#!/bin/sh\necho kairo-7.8.9\n' > %t/src/kairo-7.8.9-x86_64-linux-musl/bin/kairo && chmod +x %t/src/kairo-7.8.9-x86_64-linux-musl/bin/kairo
// RUN: cd %t/src && tar -cJf ../rel/kairo-7.8.9-x86_64-linux-musl.tar.xz kairo-7.8.9-x86_64-linux-musl
// RUN: cd %t/rel && { sha256sum kairo-7.8.9-x86_64-linux-musl.tar.xz || shasum -a 256 kairo-7.8.9-x86_64-linux-musl.tar.xz; } | sed 's/ [ *]/ */' > SHA256SUMS
// RUN: env KAIRO_PREFIX=%t/latest KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s
// CHECK: found Kairo 7.8.9
// CHECK: checksum ok
// CHECK: installed to {{.*}}/latest/share/kairo/7.8.9
// RUN: { env KAIRO_PREFIX=%t/none KAIRO_TRIPLE=riscv64-linux-musl KAIRO_BASE_URL=file://%t/rel sh %S/../../../Scripts/install-release 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: available: x86_64-linux-musl
