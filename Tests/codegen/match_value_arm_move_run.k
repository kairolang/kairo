// A `match` expression arm naming a move-only local or by-value parameter
// moves it into the value: the program builds and each value is destroyed
// once. Covered: a plain enum match, a match whose other arm is a payload
// binder, and an arm under a guard.

var drops: i32 = 0

class Box {
    pub var v: i32
    pub var live: bool = true
    fn Box(self, v: i32) { self.v = v }
    @move
    fn Box(self, other: Self) {
        self.v = other.v
        other.live = false
    }
    fn op finally(self) {
        if self.live { drops += 1 }
    }
}

enum Pick { A, B }
enum Slot { Full { b: Box }, Empty }

fn plain(p: Pick) -> i32 {
    var a = Box(1)
    var b = Box(2)
    var r = match p {
        case .A => a
        case .B => b
    }
    return r.v
}

fn binder(s: Slot, fallback: Box) -> i32 {
    var r = match s {
        case .Full(var b) => b
        default => fallback
    }
    return r.v
}

fn guarded(n: i32) -> i32 {
    var a = Box(10)
    var b = Box(20)
    var r = match n {
        case 1 where n > 0 => a
        default => b
    }
    return r.v
}

fn main() -> i32 {
    var t = plain(Pick::B)                          // 2
    t += binder(Slot::Full{b: Box(3)}, Box(4))         // 3
    t += binder(Slot::Empty, Box(5))                // 5
    t += guarded(1)                                 // 10
    if t != 20 { return 1 }
    // Each value is destroyed once, the moved-from ones not at all: plain
    // drops r and the arm not taken; binder r and the unused fallback, then
    // r alone (the fallback moved into it); guarded r and the other arm.
    if drops != 7 { return 2 + drops }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.e
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.e
// RUN: %t.o2.exe
