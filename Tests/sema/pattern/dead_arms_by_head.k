// An arm is dead only for what the arms before it cover, whatever shape its
// head has: a variant's payload, a range, a tuple, an alternative. An arm
// with a guard covers nothing.

enum E {
    A { x: i32 },
    B { x: i32 },
    C,
}

fn variants(const e: E) -> i32 {
    match e {
        case .A(1) { return 1 }
        case .B(var x) where x > 3 { return x }
        case .A(var x) { return x }
        case .A(2) { return 2 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case .B(var x) { return x }
        case .C { return 0 }
    }
}

fn ranges(n: i32) -> i32 {
    match n {
        case 0..10 { return 1 }
        case 20..30 { return 2 }
        case 5..25 { return 3 }
        case 10..20 { return 4 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case 2..4 { return 5 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case -5..0 { return 6 }
        default { return 0 }
    }
}

fn tuples(a: i32, b: i32) -> i32 {
    match (a, b) {
        case (1, 1) { return 1 }
        case (2, 1) { return 2 }
        case (1, 1) { return 3 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case (_, 5) { return 4 }
        case (3, 5) { return 5 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case (1, 2) { return 6 }
        default { return 0 }
    }
}

fn chars(c: char) -> i32 {
    match c {
        case 'a' { return 1 }
        case 'b' where c == 'b' { return 2 }
        case 'a' { return 3 }
// DIAG: dead_arms_by_head.k:[[@LINE-1]]:9: error [SC121E]: this arm can never match: the arms before it already cover every value it matches
        case 'b' { return 4 }
        default { return 0 }
    }
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
