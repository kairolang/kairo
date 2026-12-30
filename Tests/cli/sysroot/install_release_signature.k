// Scripts/install-release verifies a release's SHA256SUMS against SHA256SUMS.minisig when
// minisign is there: a release without a valid signature installs nothing unless KAIRO_VERSION
// pins one below 0.3.5, and without minisign the signature is reported as not checked. Keys made here stand in for the release key, in a copy of the installer

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, minisign
// RUN: rm -rf %t && mkdir -p %t/rel
// RUN: for v in 0.3.4 0.3.5; do d=kairo-$v-x86_64-linux-musl; mkdir -p %t/src/$d/bin %t/rel/$v && printf '#!/bin/sh\necho kairo\n' > %t/src/$d/bin/kairo && chmod +x %t/src/$d/bin/kairo && (cd %t/src && tar -cJf ../rel/$v/$d.tar.xz $d) && (cd %t/rel/$v && { sha256sum *.tar.xz || shasum -a 256 *.tar.xz; } > SHA256SUMS); done
// RUN: for k in release other; do minisign -G -E -W -f -p %t/$k.pub -s %t/$k.key || minisign -G -W -f -p %t/$k.pub -s %t/$k.key; done
// RUN: sed "s|^KAIRO_PUBKEY=.*|KAIRO_PUBKEY='$(tail -n 1 %t/release.pub)'|" %S/../../../Scripts/install-release > %t/install.sh
// RUN: printf 'rm -rf %t/p\nKAIRO_PREFIX=%t/p KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel/$1 KAIRO_TEST_MINISIGN=${2:-minisign} sh %t/install.sh 2>&1\nif [ -e %t/p/share/kairo ]; then echo INSTALLED; else echo NOTHING; fi\n' > %t/run.sh
//
// Unsigned: refused unpinned, whatever version the archive's name claims; installed only when the
// pin is below 0.3.5. A pinned 0.3.5 is not satisfied by an archive that calls itself 0.3.4
// RUN: sh %t/run.sh 0.3.5 | %FileCheck %s --check-prefix=UNSIGNED
// UNSIGNED: error: Kairo 0.3.5 has no signature
// UNSIGNED: set KAIRO_VERSION
// UNSIGNED: NOTHING
// RUN: sh %t/run.sh 0.3.4 | %FileCheck %s --check-prefix=NAMED
// NAMED: error: Kairo 0.3.4 has no signature
// NAMED: set KAIRO_VERSION
// NAMED: NOTHING
// RUN: env KAIRO_VERSION=0.3.4 sh %t/run.sh 0.3.4 | %FileCheck %s --check-prefix=OLD
// OLD: signature not checked: releases before 0.3.5 are not signed
// OLD: INSTALLED
// RUN: env KAIRO_VERSION=0.3.5 sh %t/run.sh 0.3.4 | %FileCheck %s --check-prefix=PINNED
// PINNED: error: Kairo 0.3.4 has no signature
// PINNED: NOTHING
//
// Signed with the release key
// RUN: minisign -S -s %t/release.key -m %t/rel/0.3.5/SHA256SUMS
// RUN: sh %t/run.sh 0.3.5 | %FileCheck %s --check-prefix=GOOD
// GOOD: signature of SHA256SUMS ok
// GOOD: checksum ok
// GOOD: INSTALLED
//
// Without minisign the same release installs, and says what was left out
// RUN: sh %t/run.sh 0.3.5 no-such-minisign | %FileCheck %s --check-prefix=WITHOUT
// WITHOUT: signature not checked: minisign is not installed
// WITHOUT: INSTALLED
//
// The list changed after it was signed, or another key signed it
// RUN: echo "extra" >> %t/rel/0.3.5/SHA256SUMS
// RUN: sh %t/run.sh 0.3.5 | %FileCheck %s --check-prefix=BAD
// RUN: minisign -S -s %t/other.key -m %t/rel/0.3.5/SHA256SUMS
// RUN: sh %t/run.sh 0.3.5 | %FileCheck %s --check-prefix=BAD
// BAD: error: the signature of SHA256SUMS is not valid
// BAD: NOTHING
