// kcc links finished objects with the Kairo library its own -D words ask
// for: one cache holds the library with KAIRO_HASH_SEED and the one without,
// and each link takes its own
ffi "c++" import "library_cache_seed.h"

import std::io

fn main() -> i32 {
    io::println(f"pinned: {seed_is_pinned()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot, host-linux
// DEFINE: %{env} = env KAIRO_NO_CACHE=0 KAIRO_CACHE_DIR=%t.d/c
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{env} %kcc -I%S/../driver/inputs -c %s -o %t.d/m.o
// RUN: %{env} %kcc %t.d/m.o -o %t.d/a.exe
// RUN: %t.d/a.exe | %FileCheck %s --check-prefix=FREE
// RUN: %{env} %kcc -DKAIRO_HASH_SEED %t.d/m.o -o %t.d/b.exe
// RUN: %t.d/b.exe | %FileCheck %s --check-prefix=PINNED
// RUN: %{env} %kcc %t.d/m.o -o %t.d/c.exe
// RUN: %t.d/c.exe | %FileCheck %s --check-prefix=FREE
// FREE: pinned: false
// PINNED: pinned: true
// RUN: rm -rf %t.d
