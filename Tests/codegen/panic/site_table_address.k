// The code that registers the panic site table takes addresses with the
// builtin: an 'operator&' of a header that takes any class is not called. On
// Windows the table's ends are records of their own

import self::inputs::any_address
import std::io::println

fn main() -> i32 {
    println(f"calls {any_address::calls()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/run
// RUN: %t.exe | %FileCheck %s
// CHECK: calls 0
// RUN: cd %t.d && %kairo %s --target=x86_64-windows-gnu --print-ir -c --cache-dir %t.d/win 2>&1 | %FileCheck %s --check-prefix=WIN
// WIN-LABEL: __kairo_panic_site_table = {
// WIN-NEXT: (__builtin_addressof( ::__kairo_psites_first) + 1), __builtin_addressof( ::__kairo_psites_last), nullptr, 0
// WIN: ::kairo_rt_sites_register(__builtin_addressof( ::__kairo_panic_site_table));
