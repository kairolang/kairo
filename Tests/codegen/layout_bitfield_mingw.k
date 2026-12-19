// Kairo's layout of `@fieldwidth` records follows Microsoft's bit-field rule on
// windows-gnu, as MinGW's C and C++ compilers do: a bit-field shares the open
// unit only when its declared type has the unit's size and the bits are left,
// and the field after it starts after the whole unit. The `eval if`s fold
// Kairo's own layout against the size, alignment and offset the same C struct
// has there; an ADT over each record has its predicted size pinned by a
// static_assert, so a build without errors is the backend agreeing.

enum Mode { Off, Low, High }
enum Wide derives u16 { A, B }

struct Inner { var a: u16; var b: u8 }

// Units of one and of four bytes, d in a unit of its own.
struct Mixed {
    @fieldwidth(3) var  a: u8
    @fieldwidth(4) var  b: u8
    @fieldwidth(20) var c: u32
    @fieldwidth(20) var d: u32
    var               e: u8
}

// Types of different sizes never share; a bool and a u8-sized enum do.
struct Sizes { @fieldwidth(4) var a: u8; @fieldwidth(4) var b: u16; var c: u8 }
struct Flags {
    @fieldwidth(1) var a: bool
    @fieldwidth(2) var b: Mode
    @fieldwidth(9) var c: Wide
    var              d: u8
}

// The unit is whole: one bit of a u64 takes eight bytes.
struct Whole { @fieldwidth(1) var a: u64; var b: u8 }

// A plain field closes the unit, before and after a bit-field.
struct Split { @fieldwidth(4) var a: u32; var b: u8; @fieldwidth(4) var c: u32; var d: u8 }
struct Nest { @fieldwidth(3) var a: u16; var b: Inner; @fieldwidth(3) var c: u16; var d: u8 }

// Packed: units at the next byte, still whole.
@packed struct Packed {
    var               a: u8
    @fieldwidth(33) var b: u64
    @fieldwidth(31) var c: u64
    @fieldwidth(1) var  d: u16
    var               e: u8
}

@pack(2) struct Pack2 { @fieldwidth(3) var a: u8; @fieldwidth(3) var b: u16; var c: u32; var d: u8 }
@align(16) struct Aligned { @fieldwidth(3) var a: u8; @fieldwidth(3) var b: u32; var c: u8 }

enum <T> Opt { Some { v: T }, None }

eval if (sizeof Mixed == 16) && (alignof Mixed == 4) && (offsetof Mixed.e == 12) {
    fn mixed() -> i32 {
        return 1
    }
} else {
    fn mixed() -> i32 {
        return 0
    }
}

eval if (sizeof Sizes == 6) && (alignof Sizes == 2) && (offsetof Sizes.c == 4) {
    fn sizes() -> i32 {
        return 1
    }
} else {
    fn sizes() -> i32 {
        return 0
    }
}

eval if (sizeof Flags == 6) && (alignof Flags == 2) && (offsetof Flags.d == 4) {
    fn flags() -> i32 {
        return 1
    }
} else {
    fn flags() -> i32 {
        return 0
    }
}

eval if (sizeof Whole == 16) && (alignof Whole == 8) && (offsetof Whole.b == 8) {
    fn whole() -> i32 {
        return 1
    }
} else {
    fn whole() -> i32 {
        return 0
    }
}

eval if (sizeof Split == 16) && (alignof Split == 4) && (offsetof Split.d == 12) {
    fn split() -> i32 {
        return 1
    }
} else {
    fn split() -> i32 {
        return 0
    }
}

eval if (sizeof Nest == 10) && (alignof Nest == 2) && (offsetof Nest.d == 8) {
    fn nest() -> i32 {
        return 1
    }
} else {
    fn nest() -> i32 {
        return 0
    }
}

eval if (sizeof Packed == 12) && (alignof Packed == 1) && (offsetof Packed.e == 11) {
    fn packed() -> i32 {
        return 1
    }
} else {
    fn packed() -> i32 {
        return 0
    }
}

eval if (sizeof Pack2 == 10) && (alignof Pack2 == 2) && (offsetof Pack2.d == 8) {
    fn pack2() -> i32 {
        return 1
    }
} else {
    fn pack2() -> i32 {
        return 0
    }
}

eval if (sizeof Aligned == 16) && (alignof Aligned == 16) && (offsetof Aligned.c == 8) {
    fn aligned() -> i32 {
        return 1
    }
} else {
    fn aligned() -> i32 {
        return 0
    }
}

fn main() -> i32 {
    var o1 = Opt<Mixed>::None
    var o2 = Opt<Sizes>::None
    var o3 = Opt<Flags>::None
    var o4 = Opt<Whole>::None
    var o5 = Opt<Split>::None
    var o6 = Opt<Nest>::None
    var o7 = Opt<Packed>::None
    var o8 = Opt<Pack2>::None
    var o9 = Opt<Aligned>::None
    return mixed() + sizes() + flags() + whole() + split() + nest() + packed() + pack2() + aligned()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu, sysroot-i686-windows-gnu, sysroot-aarch64-windows-gnu
// RUN: rm -rf %t.d
// RUN: %kairo %s --target=x86_64-windows-gnu --print-ir-no-deps -c -o %t.x64.o --cache-dir %t.d > %t.x64 2>&1
// RUN: %FileCheck %s --input-file=%t.x64
// RUN: %kairo %s --target=i686-windows-gnu --print-ir-no-deps -c -o %t.x86.o --cache-dir %t.d > %t.x86 2>&1
// RUN: %FileCheck %s --input-file=%t.x86
// RUN: %kairo %s --target=aarch64-windows-gnu --print-ir-no-deps -c -o %t.a64.o --cache-dir %t.d > %t.a64 2>&1
// RUN: %FileCheck %s --input-file=%t.a64
// CHECK-LABEL: mixed() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: sizes() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: flags() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: whole() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: split() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: nest() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: packed() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: pack2() noexcept {
// CHECK-NEXT: return 1;
// CHECK-LABEL: aligned() noexcept {
// CHECK-NEXT: return 1;
// CHECK-DAG: static_assert(sizeof({{ ?}}::{{.*}}Opt<{{ ?}}::{{.*}}Mixed>) == 20);
// CHECK-DAG: static_assert(sizeof({{ ?}}::{{.*}}Opt<{{ ?}}::{{.*}}Sizes>) == 8);
// CHECK-DAG: static_assert(sizeof({{ ?}}::{{.*}}Opt<{{ ?}}::{{.*}}Whole>) == 24);
// CHECK-DAG: static_assert(sizeof({{ ?}}::{{.*}}Opt<{{ ?}}::{{.*}}Split>) == 20);
// CHECK-DAG: static_assert(sizeof({{ ?}}::{{.*}}Opt<{{ ?}}::{{.*}}Packed>) == 13);
