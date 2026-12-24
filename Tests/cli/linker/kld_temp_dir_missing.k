// kld run by hand links with a TMPDIR that does not exist or cannot be written,
// and leaves nothing beside the output

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kld, clang, host-linux
// DEFINE: %{kld} = $(dirname %kairo_bin)/kld -flavor gnu
// RUN: rm -rf %t.d && mkdir -p %t.d/out %t.d/ro && chmod 555 %t.d/ro
// RUN: echo 'void _start(void) {}' > %t.d/start.c
// RUN: %clang_c --target=x86_64-linux-musl -c %t.d/start.c -o %t.d/start.o
// RUN: env TMPDIR=%t.d/absent %{kld} %t.d/start.o -o %t.d/out/a
// RUN: env TMPDIR=%t.d/ro %{kld} %t.d/start.o -o %t.d/out/a
// RUN: test "$(ls -A %t.d/out)" = a
