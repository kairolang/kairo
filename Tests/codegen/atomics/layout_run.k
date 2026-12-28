// The layout the compiler computes for an atomic field is the one the program
// has: in a record, in an array and in an enum with payloads, whose size is
// asserted in the build. On 32-bit x86 a plain i64 is aligned to 4.
import std::io::println

struct Pair { var a: u8 = 7; var n: atomic i64 = 5 }

enum <T> Slot { Empty, Full { v: T } }

fn main() -> i32 {
    var s              = Slot<Pair>::Full { v: Pair() }
    var row: [Pair; 2] = [Pair(), Pair()]
    println(
        f"{sizeof(atomic i64)} {alignof(atomic i64)} {sizeof(Pair)} {alignof(Pair)}",
    )

    println(
        f"{(&row[1].n as usize) % 8} {(&row[1] as usize) - (&row[0] as usize)}",
    )

    match s {
        case .Full(const v) {
            println(f"{v.a} {v.n} {(&v.n as usize) % 8}")
        } case .Empty {
            println("empty")
        }
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.i686.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %if sysroot-i686-linux-musl %{ %kairo %s --target=i686-linux-musl -o %t.i686.exe %}
// RUN: %if run-i686-linux-musl %{ %t.i686.exe | %FileCheck %s --match-full-lines %}
// CHECK:      8 8 16 8
// CHECK-NEXT: 0 16
// CHECK-NEXT: 7 5 0
