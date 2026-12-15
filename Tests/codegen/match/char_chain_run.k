// A match on a char tests its literals in order: the first unguarded arm of a
// literal takes it, a guard that declines falls to the arms under it, and an
// arm of alternatives takes each of them.

fn plain(c: char) -> i32 {
    match c {
        case 'a' { return 1 }
        case 'b', 'c' { return 2 }
        case 'd' { return 3 }
        default { return 0 }
    }
}

fn guarded(c: char, on: bool) -> i32 {
    match c {
        case 'a' { return 1 }
        case 'b' where on { return 2 }
        case 'c' { return 3 }
        case 'b' { return 4 }
        default { return 0 }
    }
}

fn ranges(n: i32, on: bool) -> i32 {
    match n {
        case 0..10 where on { return 1 }
        case 5..20 { return 2 }
        case 30..40 { return 3 }
        case 0..5 { return 4 }
        default { return 0 }
    }
}

fn main() -> i32 {
    if plain('a') != 1 || plain('b') != 2 || plain('c') != 2 { return 1 }
    if plain('d') != 3 || plain('e') != 0 { return 2 }
    if guarded('a', true) != 1 || guarded('b', true) != 2 || guarded('b', false) != 4 { return 3 }
    if guarded('c', false) != 3 || guarded('z', true) != 0 { return 4 }
    if ranges(0, true) != 1 || ranges(9, true) != 1 || ranges(10, true) != 2 { return 5 }
    if ranges(0, false) != 4 || ranges(5, false) != 2 || ranges(19, false) != 2 { return 6 }
    if ranges(20, true) != 0 || ranges(30, true) != 3 || ranges(40, true) != 0 { return 7 }
    if ranges(-1, true) != 0 { return 8 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
