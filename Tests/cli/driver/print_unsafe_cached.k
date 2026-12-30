// The list is the same from a cold cache and from a warm one, with the bundled
// library's part in it

import shared

fn main() -> i32 {
    var x = 1
    unsafe {
        x = 2
    }

    return shared::shared(&x)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -I %S/inputs/print_unsafe --cache-dir %t.d/c --print-unsafe=all > %t.d/cold
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -I %S/inputs/print_unsafe --cache-dir %t.d/c --print-unsafe=all > %t.d/warm
// RUN: cmp %t.d/cold %t.d/warm
// RUN: %FileCheck %s --input-file=%t.d/warm
// CHECK: {{[/]}}shared.k:2:9: pointer-type: var unsafe *q = unsafe &*p
// CHECK: {{[/]}}print_unsafe_cached.k:8:5: block: unsafe {
//
// A build that filled the cache first changes nothing either
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -I %S/inputs/print_unsafe --cache-dir %t.d/b -c -o %t.d/x.o
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -I %S/inputs/print_unsafe --cache-dir %t.d/b --print-unsafe=all > %t.d/built
// RUN: cmp %t.d/cold %t.d/built
