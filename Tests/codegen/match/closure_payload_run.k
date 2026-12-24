// An `fn` payload owns the closure it holds: a `const` binder of it names the
// payload where it is, so the match copies no capture, in a guard or an arm.
import std::io::println

class Token {
    pub var id: i64

    fn Token(self, id: i64) {
        self.id = id
    }

    fn op finally (self) {
        println(f"end {self.id}")
    }
}

enum Kind {
    Run { f: fn() -> usize },
    Idle,
}

class Job {
    pub var kind:  Kind
    pub var ticks: i64

    fn Job(self) {
        self.kind  = Kind::Idle
        self.ticks = 0
    }

    fn over(self, yes: bool) -> bool {
        self.kind = Kind::Idle
        return yes
    }

    fn tick(self) -> bool {
        self.ticks += 1
        return true
    }
}

fn run(const k: Kind) -> usize {
    match k {
        case .Run(const f) { return f() }
        default            { return 0 }
    }
}

fn then_changed(@inout j: Job) -> usize {
    match j.kind {
        case .Run(const f) {
            var n = f()
            j.over(true)
            return n
        }
        default { return 0 }
    }
}

fn read_by_the_guard(@inout j: Job) -> usize {
    match j.kind {
        case .Run(const f) where j.over(f() > 3) {
            return 1
        }
        default { return 0 }
    }
}

fn read_by_nothing(@inout j: Job) -> usize {
    match j.kind {
        case .Run(const f) where j.tick() {
            return 2
        }
        default { return 0 }
    }
}

// The string moves into the closure, which then cannot be copied.
fn sized(s: string) -> Kind {
    var t = s
    return Kind::Run { f: fn ()|t| -> usize { return t.size() } }
}

fn main() -> i32 {
    var k = sized("a string that is longer than one kept in place")
    println(f"{run(k)} {run(k)}")
    var j = Job()
    j.kind = sized("a string that is longer than one kept in place")
    println(f"{then_changed(&j)}")
    j.kind = sized("a string that is longer than one kept in place")
    println(f"{read_by_the_guard(&j)}")
    j.kind = sized("a string that is longer than one kept in place")
    println(f"{read_by_nothing(&j)}")

    var t = Token(7)
    var h = Kind::Run { f: fn ()|t| -> usize { return t.id as usize } }
    println("made")
    println(f"{run(h)}")
    println("called")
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
//      OUT: 46 46
// OUT-NEXT: 46
// OUT-NEXT: 1
// OUT-NEXT: 2
//      OUT: made
// OUT-NEXT: 7
// OUT-NEXT: called
// OUT-NEXT: end 7
// OUT-NEXT: end 7
//  OUT-NOT: end
