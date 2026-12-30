// A guard that may change what is matched runs after its arm took the binders
// that cost nothing to copy: the guard and the arm read the value that matched.
import std::io::println

enum Color { Red, Green, Blue }

enum State {
    Count { n: i64 },
    Own { own: i64 },
    Seen { seen: i64 },
    Also { n: i64 },
    Maybe { m: i64? },
    Paint { c: Color },
    Name { v: string },
    Done,
}

class Job {
    pub var state: State
    pub var ticks: i64

    fn Job(self) {
        self.state = State::Done
        self.ticks = 0
    }

    fn over(self, yes: bool) -> bool {
        self.state = State::Count { n: 100 }
        return yes
    }

    fn odd(self, n: i64) -> bool {
        self.ticks += 1
        return n % 2 == 1
    }

    fn own(self) -> i64 {
        match self.state {
            case .Own(const own) where self.over(own < 50) { return own }
            case .Maybe(const m) where self.over(true)     { return if (m?) => (m) else => 0 }
            case .Paint(const c) where self.over(true) {
                return if (c == Color::Blue) => (3) else => 0
            } default {
                return -1
            }
        }
    }

    fn of_a_var(self) -> i64 {
        match self.state {
            case .Count(var n) where self.over(n < 50) {
                n += 1
                return n
            }
            default { return -1 }
        }
    }

    fn of_two(self) -> i64 {
        match self.state {
            case .Count(const n), .Also(const n) where self.over(n < 50) {
                return n
            }
            default { return -1 }
        }
    }

    fn as_a_value(self) -> i64 {
        return match self.state {
            case .Count(const n) where self.over(n < 50) => n
            default                                      => -1
        }
    }

    fn failed(self) -> i64 {
        match self.state {
            case .Count(const n) where self.odd(n) {
                return n * 10
            }
            default { return self.ticks }
        }
    }

    fn reads(const self) -> i64 {
        match self.state {
            case .Seen(const seen) where seen < 50 {
                return seen
            }
            default { return -1 }
        }
    }
}

fn main() -> i32 {
    var j = Job()
    j.state = State::Own { own: 1 }
    var a = j.own()
    j.state = State::Maybe { m: 2 }
    var b = j.own()
    j.state = State::Paint { c: Color::Blue }
    println(f"{a} {b} {j.own()}")
    j.state = State::Count { n: 3 }
    a       = j.of_a_var()
    j.state = State::Count { n: 5 }
    b       = j.of_two()
    j.state = State::Also { n: 6 }
    println(f"{a} {b} {j.of_two()}")
    j.state = State::Count { n: 7 }
    a       = j.as_a_value()
    j.state = State::Count { n: 8 }
    b       = j.failed()
    j.state = State::Seen { seen: 9 }
    println(f"{a} {b} {j.reads()}")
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
//      OUT: 1 2 3
// OUT-NEXT: 4 5 6
// OUT-NEXT: 7 1 9
// CXX: (__kairo_m0_v0 = __kairo_m0_s.__kairo_Own.own);
// CXX: const signed long{{( long)?}} & own = __kairo_m0_v0;
// CXX: const signed long{{( long)?}} & seen = __kairo_m0_s.__kairo_Seen.seen;
