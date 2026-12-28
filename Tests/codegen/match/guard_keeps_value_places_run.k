// A guard that writes what is matched, wherever the match is written: in a
// `finally`, a closure, a generic body, a loop, under a `try`, over a tuple. The
// arm reads the value its guard was given.
import std::io::println

enum State {
    Name { v: string },
    Count { n: i64 },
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
}

fn in_finally(@inout j: Job) -> i64 {
    var out: i64 = 0
    for var i = 0; i < 2; ++i {
        try {
            if i == 1 {
                return out
            }

            out += 1
        } catch {
            out = 9
        } finally {
            j.state = State::Count { n: 3 }
            match j.state {
                case .Count(const n) where j.over(true) {
                    j.ticks += n
                }
                default { }
            }
        }
    }

    return out
}

fn in_closure(@inout j: Job) -> i64 {
    var f = fn ()|*| -> i64 {
        match j->state {
            case .Count(const n) where j->over(true) {
                return n
            }
            default { return -1 }
        }
    }

    return f()
}

fn <T> generic(@inout j: Job, const t: T) -> i64 {
    return match j.state {
        case .Count(const n) where j.over(true) => n
        default => -1
    }
}

fn nested_loop(@inout j: Job) -> i64 {
    var sum: i64 = 0
    for var i: i64 = 1; i < 4; ++i {
        j.state = State::Count { n: i }
        match j.state {
            case .Count(const n) where j.over(true) {
                match j.state {
                    case .Count(_) where j.over(true) {
                        sum += n
                    }
                    default { }
                }
            }
            default { }
        }
    }

    return sum
}

struct Bad { pub var code: i32 }

fn boom(@inout j: Job, yes: bool) panic -> bool {
    j.over(true)
    if yes {
        panic Bad { code: 1 }
    }

    return true
}

fn run(@inout j: Job, yes: bool) -> i64 {
    try {
        match j.state {
            case .Count(const n) where boom(&j, yes) {
                return n
            }
            default { return -1 }
        }
    } catch {
        return -7
    }
}

fn shared(@inout j: Job, a: i64, b: i64) -> i64 {
    match (a, j.state, b) {
        case (1, .Count(const n), _) where j.over(true) {
            return n
        }
        case (_, .Count(_), 2) { return -7 }
        default {
            return -1
        }
    }
}

fn many_paths(@inout j: Job, a: i64) -> i64 {
    match (a, j.state) {
        case (1, .Done) { return 0 }
        case (_, .Count(const n)) where j.over(n < 50) {
            return n
        }
        case (2, _)     { return -2 }
        default         { return -1 }
    }
}

fn main() -> i32 {
    var j = Job()
    var a = in_finally(&j)
    println(f"{a} {j.ticks}")
    j.state = State::Count { n: 4 }
    println(f"{in_closure(&j)}")
    j.state = State::Count { n: 5 }
    println(f"{generic(&j, 1)}")
    println(f"{nested_loop(&j)}")

    j.state = State::Count { n: 3 }
    a       = run(&j, false)
    j.state = State::Count { n: 3 }
    println(f"{a} {run(&j, true)}")

    j.state = State::Count { n: 3 }
    a       = many_paths(&j, 1)
    j.state = State::Count { n: 4 }
    var b = many_paths(&j, 2)
    j.state = State::Count { n: 5 }
    println(f"{a} {b} {many_paths(&j, 7)}")
    j.state = State::Count { n: 70 }
    println(f"{many_paths(&j, 2)}")
    j.state = State::Count { n: 6 }
    println(f"{shared(&j, 1, 2)}")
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
//      OUT: 1 6
// OUT-NEXT: 4
// OUT-NEXT: 5
// OUT-NEXT: 6
// OUT-NEXT: 3 -7
// OUT-NEXT: 3 4 5
// OUT-NEXT: -2
// OUT-NEXT: 6
