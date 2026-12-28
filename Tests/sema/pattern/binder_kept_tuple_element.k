// A binder matched in one element of a tuple variable, and a write to another element: the
// two do not meet, in the arm, in a guard or behind a pointer.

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

fn counted(@inout n: i32) -> bool {
    n += 1
    return true
}

fn by_its_guard(@inout t: (State, i32)) -> usize {
    match t {
        case (.Name(const v), _) where counted(&t.1) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn by_an_earlier_guard(@inout t: (State, i32)) -> usize {
    match t {
        case (.Name(_), _) where counted(&t.1) && t.1 == 70 {
            return 1
        } case (.Name(const v), _) {
            return v.size()
        }
        case _ { return 0 }
    }
}

fn the_element_alone(@inout t: (State, i32)) -> usize {
    match t.0 {
        case .Name(const v) {
            t.1 = 3
            return v.size()
        }
        case _ { return 0 }
    }
}

struct Held { pub var pair: (i32, State) = (0, State::Done) }

fn in_a_field(@inout h: Held) -> usize {
    match h {
        case Held((_, .Name(const v))) {
            h.pair.0 = 3
            return v.size()
        }
        case _ { return 0 }
    }
}

fn through_a_pointer(p: *Held) -> usize {
    match p->pair {
        case (_, .Name(const v)) {
            p->pair.0 = 3
            return v.size()
        }
        case _ { return 0 }
    }
}

fn main() -> i32 {
    var t: (State, i32) = (State::Name { v: "four" }, 1)
    var h               = Held { pair: (1, State::Name { v: "four" }) }
    var right = f(&t) == 4
        && by_its_guard(&t) == 4
        && by_an_earlier_guard(&t) == 4
        && the_element_alone(&t) == 4
        && in_a_field(&h) == 4
        && through_a_pointer(&h) == 4
    return if right => 0 else => 1
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe
