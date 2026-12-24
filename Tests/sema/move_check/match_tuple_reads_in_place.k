// A tuple that a match tests is never built: each element is read where it is,
// so none is moved away, in a match statement as in a match value.
import std::io::println

enum State { Name { v: string }, Count { n: i64 } }

struct Point { pub var x: i32; pub var y: i32 }

@no_inline
fn by_statement(@inout s: State, n: i32) -> usize {
    var out: usize = 0
    match (n, s) {
        case (1, .Name(const v)) { out = v.size() }
        case (_, .Name(const v)) { out = v.size() + 1 }
        default {
            out = 0
        }
    }

    match s {
        case .Name(const v) { return out + v.size() }
        default             { return out }
    }
}

@no_inline
fn by_value(@inout s: State, n: i32) -> usize {
    var out: usize = match (n, s) {
        case (1, .Name(const v)) => v.size()
        default => 0
    }

    match s {
        case .Name(const v) { return out + v.size() }
        default             { return out }
    }
}

// A const value cannot be moved, and the match does not ask to.
fn of_a_const(const s: State, const p: Point) -> usize {
    match (s, p) {
        case (.Name(const v), const q) {
            return v.size() + (q.x as usize)
        }
        default { return 0 }
    }
}

fn main() -> i32 {
    var s = State::Name { v: "longer than a string keeps in place" }
    println(f"{by_statement(&s, 1)} {by_statement(&s, 2)} {by_value(&s, 1)}")
    println(f"{of_a_const(s, Point { x: 5, y: 6 })}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
//      OUT: 70 71 70
// OUT-NEXT: 40
