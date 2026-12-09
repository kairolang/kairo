// KAIRO_OBJECT_STORE names the object store on its own: the objects go there
// and not under the cache root, while the runtime objects stay under the
// cache root. --cache-dir wins over it, --no-cache and KAIRO_NO_CACHE=1 leave
// it untouched, and a relative value is taken from the working directory.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/root KAIRO_OBJECT_STORE=%t.d/store %kairo %s -o %t.d/p1
// RUN: %t.d/p1; test $? -eq 7
// RUN: test -n "$(find %t.d/store -path '*kairo-cache-v*/objects/*.o')"
// RUN: test -z "$(find %t.d/root -path '*kairo-cache-v*')"
// RUN: test -n "$(find %t.d/root -type f)"
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/root KAIRO_OBJECT_STORE=%t.d/store2 %kairo %s --cache-dir %t.d/cd -o %t.d/p2
// RUN: test -n "$(find %t.d/cd -path '*kairo-cache-v*/objects/*.o')"
// RUN: test ! -e %t.d/store2
// RUN: env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/root KAIRO_OBJECT_STORE=%t.d/store3 %kairo %s --no-cache -o %t.d/p3
// RUN: env KAIRO_NO_CACHE=1 KAIRO_CACHE_DIR=%t.d/root KAIRO_OBJECT_STORE=%t.d/store3 %kairo %s -o %t.d/p4
// RUN: %t.d/p4; test $? -eq 7
// RUN: test ! -e %t.d/store3
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/root KAIRO_OBJECT_STORE=rel %kairo %s -o %t.d/p5
// RUN: test -n "$(find %t.d/rel -path '*kairo-cache-v*/objects/*.o')"
// RUN: rm -rf %t.d
