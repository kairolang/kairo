// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// A statement expression whose last expression builds a moved-from local of
// a move-only class again (`({ ...; r = mk(4); })`) has the rebuilt object as
// its value, which the block moves out of the local. Each value is destroyed
// once.
import std::io::println

var live: i32 = 0
class Res {
    pub var id: i32 = 0
    fn Res(self) { }
    fn Res(self, id: i32) {
        self.id = id
        live += 1
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            live -= 1
        }
    }
}

fn mk(k: i32) -> Res {
    return Res(k)
}

fn take(a: Res) { }

fn tail_remake() -> i32 {
    var r = mk(3)
    take(r)
    return ({ var k = 1; r = mk(3 + k); }).id
}

fn main() -> i32 {
    println(f"tail {tail_remake()} live {live}")
    return 0
}

// CHECK: tail 4 live 0
