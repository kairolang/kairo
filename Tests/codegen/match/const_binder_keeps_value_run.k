// A `const` binder of a number, a `bool`, a `char`, a pointer, a slice, an enum
// with no payload or a nullable of one keeps the value the arm matched when the
// arm then changes the scrutinee. An arm that only reads takes it in place.
import std::io::println

enum Color { Red, Green, Blue }

enum Cell {
    Int { v: i64 },
    Kept { kept: i64 },
    Read { read: i64 },
    Flag { v: bool },
    Letter { v: char },
    Ptr { v: *const i64 },
    Items { v: [i64;] },
    Paint { v: Color },
    Maybe { v: i64? },
    Real { v: f64, w: f64 },
}

extend Cell {
    fn reset(self) { self = Cell::Real { v: 1.5, w: 2.5 } }
}

@no_inline
fn written(@inout c: Cell) -> i64 {
    match c {
        case .Int(const v) { c.reset(); return v }
        case .Flag(const v) { c.reset(); return if (v) => (1) else => 0 }
        case .Letter(const v) { c.reset(); return v }
        case .Ptr(const v) { c.reset(); return *v }
        case .Items(const v) { c.reset(); return v[0] + v[1] }
        case .Paint(const v) { c.reset(); return if (v == Color::Blue) => (6) else => 0 }
        case .Maybe(const v) { c.reset(); return if (v?) => (v) else => 0 }
        default { return -1 }
    }
}

@no_inline
fn by_type(@inout c: Cell) -> i64 {
    match c {
        case .Kept(const kept) { Cell::reset(c); return kept }
        default { return -1 }
    }
}

@no_inline
fn read_only(const c: Cell) -> i64 {
    match c {
        case .Read(const read) { return read }
        default { return -1 }
    }
}

// The pointer is to the payload, not to a copy that ends with the arm.
@no_inline
fn address(const c: *const Cell) -> *const i64? {
    match *c {
        case .Int(const v) { return const &v }
        default { return null }
    }
}

fn main() -> i32 {
    var n: i64 = 4
    var xs: [i64; 2] = [2, 3]
    var a = Cell::Int { v: 1 }
    var b = Cell::Flag { v: true }
    var d = Cell::Letter { v: 'A' }
    var e = Cell::Ptr { v: const &n }
    var f = Cell::Items { v: xs }
    var g = Cell::Paint { v: Color::Blue }
    var h = Cell::Maybe { v: 7 }
    println(f"{written(&a)} {written(&b)} {written(&d)} {written(&e)}")
    println(f"{written(&f)} {written(&g)} {written(&h)}")
    var k = Cell::Int { v: 8 }
    var r = Cell::Read { read: 9 }
    var t = Cell::Kept { kept: 10 }
    println(f"{*unwrap!(address(const &k))} {read_only(r)} {by_type(&t)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
//      OUT: 1 1 65 4
// OUT-NEXT: 5 6 7
// OUT-NEXT: 8 9 10
// CXX: const signed long{{( long)?}} kept = __kairo_m0_s.__kairo_Kept.kept;
// CXX: const signed long{{( long)?}} & read = __kairo_m0_s.__kairo_Read.read;
