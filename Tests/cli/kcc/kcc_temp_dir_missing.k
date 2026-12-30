// kcc links with a TMPDIR that does not exist or cannot be written, and leaves
// nothing beside the output

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/c %t.d/cxx %t.d/ro && chmod 555 %t.d/ro
// RUN: echo 'int main(void) { return 0; }' > %t.d/main.c
// RUN: echo 'int main() { return 0; }' > %t.d/main.cpp
// RUN: cd %t.d/c && env TMPDIR=%t.d/absent %kcc %t.d/main.c -o a
// RUN: env TMPDIR=%t.d/ro %kcc %t.d/main.c -o %t.d/c/a
// RUN: cd %t.d/cxx && env TMPDIR=%t.d/absent %kcc %t.d/main.cpp -o a
// RUN: test "$(ls -A %t.d/c)" = a
// RUN: test "$(ls -A %t.d/cxx)" = a
