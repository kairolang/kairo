// The Itanium C++ layout packs no base class: a '@packed' class is aligned as
// its base is, on macOS too, where a field of the same type is packed. SC518W
// says so at the base, with the size the class has and the size it would have
// packed. The Microsoft layout packs a base, so nothing is reported there. A
// base aligned to 1 costs nothing on any target, and an array field in place of
// the base is packed on every one

ffi "c++" import "inputs/packed_char_base.h"

class Big { pub var a: u8 = 0; pub var b: u32 = 0 }
class Low { pub var a: u8 = 0 }
class None_ { }
@packed class Tight { pub var a: u8 = 0; pub var b: u32 = 0 }
class <T> Any { pub var a: u8 = 0; pub var b: T }
class Virt { pub var a: u8 = 0; pub virtual fn f(self) -> i32 { return 1 } }

// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:27: warning [SC518W]: base 'Big' is not packed on this target: 'One' is 16 bytes; packed, it would be 13
@packed class One derives Big { pub var x: u8 = 0; pub var y: u32 = 0 }
// The first base is packed as it is, the second is not
// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:32: warning [SC518W]: base 'Big' is not packed on this target: 'Two' is 16 bytes; packed, it would be 10
@packed class Two derives Low, Big { pub var x: u8 = 0 }
// A record has one warning, and the base comes before the field
// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:28: warning [SC518W]: base 'Big' is not packed on this target: 'Both' is {{[0-9]+}} bytes; packed, it would be 17
@packed class Both derives Big { pub var x: u8 = 0; pub var i: Big = Big {} }
// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:27: warning [SC518W]: base 'Virt' is not packed on this target: 'Vir' is 16 bytes; packed, it would be 10
@packed class Vir derives Virt { pub var x: u8 = 0 }
// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:27: warning [SC518W]: base 'Big' is not packed on this target: the size of 'Own' is not known here
@packed class Own derives Big { pub var x: u8 = 0; @align(2) pub var y: u32 = 0 }
// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:31: warning [SC518W]: base 'Any<T>' is not packed on this target: 'Gen<u32>' is 16 bytes; packed, it would be 13
@packed class <T> Gen derives Any<T> { pub var x: u8 = 0; pub var y: u32 = 0 }

// ITANIUM-DAG: packed_base_not_packed.k:[[@LINE+1]]:27: warning [SC518W]: base 'WideBase' is not packed on this target: 'Cxw' is 16 bytes; packed, it would be 13
@packed class Cxw derives WideBase { pub var x: u8 = 0; pub var y: u32 = 0 }

// 'Both' with its base held as an array: the field is what is left, on Linux
// LINUX-DAG: packed_base_not_packed.k:[[@LINE+1]]:70: warning [SC518W]: field 'i' is not packed on this target: 'Rest' is 20 bytes; packed, it would be 17
@packed class Rest { pub var b: [Big; 1]; pub var x: u8 = 0;     pub var i: Big = Big {} }

@packed class Empty derives None_ { pub var x: u8 = 0; pub var y: u32 = 0 }
@packed class Lows  derives Low { pub var x: u8 = 0; pub var y: u32 = 0 }
@packed class Cxc   derives CharBase { pub var x: u8 = 0; pub var y: u32 = 0 }
@packed class Tights derives Tight { pub var x: u8 = 0; pub var y: u32 = 0 }
@packed class Held  { pub var b: [Big; 1]; pub var x: u8 = 0; pub var y: u32 = 0 }
class Plain derives Big { pub var x: u8 = 0 }

fn main() -> i32 {
    var a: Gen<u32>
    var b: Gen<u32>
    var c: Gen<u8>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --target=x86_64-linux-gnu 2>&1 | %FileCheck %s --check-prefixes=ITANIUM,LINUX --implicit-check-not='SC518W'
// RUN: %if sysroot-arm64-macosx %{ %kairo %s --type-check-only --target=arm64-apple-macosx 2>&1 | %FileCheck %s --check-prefix=ITANIUM --implicit-check-not='SC518W' %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --type-check-only --target=x86_64-windows-msvc 2>&1 | %FileCheck %s --check-prefix=MS --allow-empty %}
// MS-NOT: SC518
