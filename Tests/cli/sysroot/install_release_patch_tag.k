// Scripts/install-release with a pinned KAIRO_VERSION takes the release tagged v<version>; when
// there is none it takes the newest v<version>-patch.<N> (a published release cannot be changed, so
// a fixed one is published again under a patch tag). A directory tree stands in for GitHub:
// KAIRO_TEST_RELEASES_URL holds download/<tag>/ and KAIRO_TEST_API_URL is the releases list, one
// line of JSON as the API sends it.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/gh/download/v7.7.7 %t/gh/download/v7.8.9-patch.10 %t/empty
// RUN: for v in 7.7.7 7.8.9; do mkdir -p %t/src/kairo-$v-x86_64-linux-musl/bin && { echo '#!/bin/sh'; echo "echo kairo-$v"; } > %t/src/kairo-$v-x86_64-linux-musl/bin/kairo && chmod +x %t/src/kairo-$v-x86_64-linux-musl/bin/kairo; done
// RUN: cd %t/src && tar -cJf %t/gh/download/v7.7.7/kairo-7.7.7-x86_64-linux-musl.tar.xz kairo-7.7.7-x86_64-linux-musl && tar -cJf %t/gh/download/v7.8.9-patch.10/kairo-7.8.9-x86_64-linux-musl.tar.xz kairo-7.8.9-x86_64-linux-musl
// RUN: for d in v7.7.7 v7.8.9-patch.10; do cd %t/gh/download/$d && { sha256sum kairo-*.tar.xz || shasum -a 256 kairo-*.tar.xz; } > SHA256SUMS; done
// RUN: printf '[{"id":3,"tag_name":"v7.8.9-patch.2","draft":false},{"id":2,"tag_name":"v7.8.9-patch.10","assets":[{"name":"x"}]},{"id":1,"tag_name":"v7.8.9-patch.1"},{"id":9,"tag_name":"v7.8.90-patch.99"},{"id":8,"tag_name":"v7.8.9-patch.x"},{"id":7,"tag_name":"v7.8.9"}]' > %t/gh/releases.json
//
// The release v7.7.7 exists: no fallback.
// RUN: env KAIRO_VERSION=7.7.7 KAIRO_PREFIX=%t/exact KAIRO_TRIPLE=x86_64-linux-musl KAIRO_TEST_RELEASES_URL=file://%t/gh KAIRO_TEST_API_URL=file://%t/gh/releases.json sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s --check-prefix=EXACT
// EXACT: installing Kairo 7.7.7 for x86_64-linux-musl
// EXACT-NOT: no release tagged
// EXACT: installed to {{.*}}/exact/share/kairo/7.7.7
//
// No release v7.8.9: the highest patch number wins (10, not 2), a longer version (7.8.90) and a
// non-numeric suffix do not count.
// RUN: env KAIRO_VERSION=7.8.9 KAIRO_PREFIX=%t/patch KAIRO_TRIPLE=x86_64-linux-musl KAIRO_TEST_RELEASES_URL=file://%t/gh KAIRO_TEST_API_URL=file://%t/gh/releases.json sh %S/../../../Scripts/install-release 2>&1 | %FileCheck %s --check-prefix=PATCH
// PATCH: installing Kairo 7.8.9 for x86_64-linux-musl
// PATCH: no release tagged v7.8.9, using v7.8.9-patch.10
// PATCH: checksum ok
// PATCH: installed to {{.*}}/patch/share/kairo/7.8.9
// RUN: %t/patch/bin/kairo | %FileCheck %s --check-prefix=RAN
// RAN: kairo-7.8.9
//
// Neither tag exists: the message names both.
// RUN: { env KAIRO_VERSION=6.6.6 KAIRO_PREFIX=%t/none KAIRO_TRIPLE=x86_64-linux-musl KAIRO_TEST_RELEASES_URL=file://%t/gh KAIRO_TEST_API_URL=file://%t/gh/releases.json sh %S/../../../Scripts/install-release 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: error: could not get the checksums for this release
// NONE-NEXT: no release tagged v6.6.6 or v6.6.6-patch.<N> was found
//
// KAIRO_BASE_URL names the release itself: no tag is guessed.
// RUN: { env KAIRO_VERSION=7.8.9 KAIRO_PREFIX=%t/base KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/empty KAIRO_TEST_RELEASES_URL=file://%t/gh KAIRO_TEST_API_URL=file://%t/gh/releases.json sh %S/../../../Scripts/install-release 2>&1 || true; } | %FileCheck %s --check-prefix=BASE
// BASE: error: could not get the checksums for this release (file://{{.*}}/empty/SHA256SUMS)
// BASE-NOT: patch
