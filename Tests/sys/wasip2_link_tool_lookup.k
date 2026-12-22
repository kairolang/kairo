// A wasm32-wasip2 link runs the wasm-component-ld the toolchain ships in
// its own bin/ ahead of one on PATH, so a stock install builds components;
// with none in the tree it falls back to PATH. $KAIRO_WASM_COMPONENT_LD
// names a file that beats both. The wasm-ld it runs is the tree's too.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-wasm32-wasip2
// The fake tools are shell scripts; a Windows host looks for wasm-component-ld.exe.
// UNSUPPORTED: system-windows
// The dry run builds no sysroot: a compile builds the root first.
// RUN: %kairo --target=wasm32-wasip2 -c %s -o %t.o
// A tree mirrored with links around a hard link (or copy) of the compiler, so
// the compiler's own bin/ is one the test controls; the tools are fakes, and
// only the dry run reads them. --no-default-libs: the line does not depend on
// whether this tree has wasip2 compiler-rt builtins (a missing one is an error
// otherwise, even in a dry run).
// RUN: rm -rf %t.d %t.path %t.env && mkdir -p %t.d/bin %t.path %t.env
// RUN: for e in $(dirname %kairo_bin)/../*; do [ "$(basename $e)" = bin ] || ln -s "$(realpath $e)" %t.d/; done
// RUN: for e in $(dirname %kairo_bin)/*; do ln -s "$e" %t.d/bin/; done
// RUN: rm -f %t.d/bin/kairo %t.d/bin/wasm-component-ld && { ln %kairo_bin %t.d/bin/kairo 2>/dev/null || cp %kairo_bin %t.d/bin/kairo; }
// RUN: for d in %t.d/bin %t.path %t.env; do printf '#!/bin/sh\nexit 0\n' > $d/wasm-component-ld && chmod +x $d/wasm-component-ld; done
// RUN: env -u KAIRO_WASM_COMPONENT_LD PATH=%t.path %t.d/bin/kairo --target wasm32-wasip2 --no-default-libs --print-jobs %s -o %t.wasm | %FileCheck --check-prefix=TREE %s
// RUN: env KAIRO_WASM_COMPONENT_LD=%t.env/wasm-component-ld PATH=%t.path %t.d/bin/kairo --target wasm32-wasip2 --no-default-libs --print-jobs %s -o %t.wasm | %FileCheck --check-prefix=ENV %s
// RUN: rm %t.d/bin/wasm-component-ld
// RUN: env -u KAIRO_WASM_COMPONENT_LD PATH=%t.path %t.d/bin/kairo --target wasm32-wasip2 --no-default-libs --print-jobs %s -o %t.wasm | %FileCheck --check-prefix=ONPATH %s
// RUN: rm -rf %t.d %t.path %t.env
// TREE: {{.*}}.d/bin/wasm-component-ld --wasm-ld-path {{.*}}.d/bin/wasm-ld
// ENV: {{.*}}.env/wasm-component-ld --wasm-ld-path
// ONPATH: {{.*}}.path/wasm-component-ld --wasm-ld-path
