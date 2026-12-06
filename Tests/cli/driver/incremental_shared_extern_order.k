// One object cache serves several programs (kairo, kcc and kfmt share one),
// so a TU that only lists an instance `extern` must key the same object in
// every graph that holds it, wherever the graph puts that instance's home.
// Mid.k lists Box<i32> and Box<u8> and homes neither. In One.k's graph both
// are homed in Low.k; Two.k's graph adds Aaa.k, which moves Box<i32>'s home
// and leaves Box<u8>'s. Mid.k's tier-3 lines must keep their order, so the
// second run reuses Mid.k's object, links, and runs.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/shared_extern_order/app -I %S/inputs/shared_extern_order/lib %S/inputs/shared_extern_order/app/One.k -o %t.d/a1 --cache-dir %t.d/c
// RUN: %t.d/a1; test $? -eq 10
// RUN: cd %t.d && { env KAIRO_NO_CACHE=0 %kairo -I %S/inputs/shared_extern_order/app -I %S/inputs/shared_extern_order/lib %S/inputs/shared_extern_order/app/Two.k -o %t.d/a2 --cache-dir %t.d/c -v 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error [
// CHECK: incremental: reused Mid (
// CHECK-NOT: error [
// RUN: %t.d/a2; test $? -eq 15
