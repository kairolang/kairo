// An if-expression whose arms are integer literals takes the join type Sema
// gave it (the field's), so it initializes a narrower or unsigned integer
// field inside braces, an else-if chain included, and keeps its value.

import std::io::println

struct Mode {
    var mode: u16
}

struct Flags {
    var flags: u32
}

struct Small {
    var small: i8
}

struct Wide {
    var wide: u64
}

struct M {
    var mode: u16
    var flags: u32
    var small: i8
    var wide: u64
}

fn pick(ro: bool, n: i32) -> M {
    var m = Mode { mode: if (ro) => 0o444 else => 0o666 }
    var f = Flags { flags: if (n == 0) => 1 else if (n == 1) => 2 else => 3 }
    var s = Small { small: if (ro) => -1 else => 1 }
    var w = Wide { wide: if (ro) => 5 else => 6 }
    return M { mode: m.mode, flags: f.flags, small: s.small, wide: w.wide }
}

fn main() -> i32 {
    var a = pick(true, 1)
    var b = pick(false, 7)
    println(f"{a.mode} {a.flags} {a.small} {a.wide}")
    println(f"{b.mode} {b.flags} {b.small} {b.wide}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 292 2 -1 5
// CHECK-NEXT: 438 3 1 6
