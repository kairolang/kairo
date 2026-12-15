// `if` and `match` arms that are untyped integer literals, some negated,
// passed to a signed parameter take its type: each arm's value reaches the
// callee.

fn take(x: i16) -> i16 = x
fn take8(x: i8) -> i8 = x
fn take_u(x: u16) -> u16 = x

fn neg_if(ro: bool) -> i16 = take(if (ro) => -1 else => 2)

fn neg_match(k: i32) -> i16 {
    return take(match k {
        case 0 => -300
        case 1 => 7
        default => -1
    })
}

fn pos_match(k: i32) -> u16 {
    return take_u(match k {
        case 0 => 40000
        default => 2
    })
}

fn main() -> i32 {
    if neg_if(true) != -1 || neg_if(false) != 2 {
        return 1
    }

    if neg_match(0) != -300 || neg_match(1) != 7 || neg_match(5) != -1 {
        return 2
    }

    if pos_match(0) != 40000 || pos_match(3) != 2 {
        return 3
    }

    // The lowest i8 and the highest i8 are both arms of one argument.
    var ro = false
    if take8(if (ro) => -128 else => 127) != 127 {
        return 4
    }

    return 42
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
