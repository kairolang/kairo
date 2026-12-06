// `DenseMap<u64, Entry>::find` with a key no conversion reaches is SC063E,
// and each candidate note names the key parameter as `const u64&`, never as
// an unresolved foreign type. `-c` reports exactly what --type-check-only
// does. A usize key passes: an imported C++ parameter takes `usize -> u64`
// by the C/C++ boundary rule.

ffi "c++" import "llvm/ADT/DenseMap.h"

class Entry { pub var v: i32 = 7 }

fn main() -> i32 {
    var m:         llvm::DenseMap<u64, Entry>
    var s:         usize                      = 4
    var bad_str                               = m.find("x")
    var ok_size                               = m.find(s)
    var bad_signed                            = m.find(-1 as i64)
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -I %S/../../../Lib/llvm-runtimes/llvm/include -I %S/../../../build/llvm/include 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='<ffi type>'
// RUN: rm -rf %t.d %t.o
// RUN: { %kairo %s -c -o %t.o --cache-dir %t.d -I %S/../../../Lib/llvm-runtimes/llvm/include -I %S/../../../build/llvm/include 2>&1 || true; } | %FileCheck %s --implicit-check-not='error [' --implicit-check-not='<ffi type>'
// CHECK: densemap_u64_find_key_reject.k:14:49: error [SC063E]: no matching overload for call to 'find'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'string' to parameter 'Val' of type 'const u64&'
// CHECK: densemap_u64_find_key_reject.k:16:49: error [SC063E]: no matching overload for call to 'find'
// CHECK: note [I900N]: candidate not viable: cannot convert argument of type 'i64' to parameter 'Val' of type 'const u64&'
