// The binder reads the first element of 't' and the arm writes the second. Refused while
// a write to one element of a tuple counts for the whole tuple.

enum State { Name { v: string }, Done }

fn f(@inout t: (State, i32)) -> usize {
    match t {
        case (.Name(const v), _) {
            t.1 = 3
            return v.size()
        }
        case _ { return 0 }
    }
}

fn main() -> i32 {
    var t: (State, i32) = (State::Name { v: "four" }, 1)
    return if f(&t) == 4 => 0 else => 1
}

// --- lit wiring ---
// XFAIL: *
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
