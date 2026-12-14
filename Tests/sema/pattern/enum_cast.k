// `x as E` for a Kairo enum with `derives` needs `x` to have exactly E's
// underlying type; anything else is SC127E, with a fix-it that casts to the
// underlying type first. A closed enum without `derives` (Direction) takes
// any integer, checked against its variants.

enum Direction { North, East, South, West }
enum Opcode derives u8 { Nop, Halt }

fn casts(a: i64, b: u32, c: u8) {
    var d = a as Direction
    var e = b as Direction
    var o = c as Opcode
    var p = b as Opcode
// DIAG:      enum_cast.k:[[@LINE-1]]:13: error [SC127E]: casting 'u32' to 'Opcode' needs its underlying type 'u8'; cast to 'u8' first
// DIAG-NEXT: fix-it:"{{.*}}enum_cast.k":{[[@LINE-2]]:13-[[@LINE-2]]:14}:"(b as u8)"
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
