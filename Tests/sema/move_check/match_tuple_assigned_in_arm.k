// A tuple that a match tests is never built, so a binder in an element names the
// value where it is: reading it after the arm assigned that element is an error.
// `std::move` puts the element into the match, and the binder reads it there.
import std::io::println

enum State { Name { v: string }, Done }

fn named(const s: string) -> State {
    return State::Name { v: s.copy() }
}

eval if defined!(IN_PLACE) {
    fn assigned(n: i32) -> usize {
        var s = named("longer than a string keeps in place")
        match (n, s) {
            case (1, .Name(const v)) {
                s = State::Done
                return v.size()
                // DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC001E]: 'v' is read after a change to 's', which it was matched in
                // DIAG: note [I900N]: 's' may be changed here
                // DIAG: note [I900N]: 'v' names the value inside 's', not a copy of it; read it before the change, or keep a copy: 'var mine = v.copy()'
            }
            default { return 0 }
        }
    }
} else {
    fn assigned(n: i32) -> usize {
        var s = named("longer than a string keeps in place")
        match (n, std::move(s)) {
            case (1, .Name(const v)) {
                s = State::Done
                return v.size()
            }
            default { return 0 }
        }
    }
}

fn main() -> i32 {
    println(f"{assigned(1)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s -DIN_PLACE --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 35
