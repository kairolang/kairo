// kld stops lld's worker threads once, before it ends: a link that worked also
// exits with 0. A pool stopped a second time, after its memory is freed, fails
// only on some runs and only on Windows, so the link runs many times

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kld, clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %clang_c --target=x86_64-linux-musl -c %S/../driver/inputs/abi_number.c -DNUMBER=1 -DFN=_start -o %t.d/one.o
// RUN: for i in 1 2 3 4 5 6 7 8; do for j in 1 2 3 4 5 6 7 8; do $(dirname %kairo_bin)/kld -flavor gnu %t.d/one.o -o %t.d/one.exe || exit 1; done; done
// RUN: test -e %t.d/one.exe
