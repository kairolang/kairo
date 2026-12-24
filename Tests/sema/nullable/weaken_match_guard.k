// A guard may write what a null check before the match found. An arm after it
// starts from what the guard leaves where it is false, so a use there needs its
// own check; a guard that only reads ends nothing.
enum Kind { A, B }

class Box {
    pub var n: i32? = null

    fn Box(self) { }

    fn clear(self) -> bool {
        self.n = null
        return false
    }

    fn look(const self) -> bool { return false }
}

fn later_arm(@inout b: Box, k: Kind) -> i32 {
    if !b.n? { return 0 }
    match k {
        case .A where b.clear() { return 1 }
        default { return b.n }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }
}

fn later_value(@inout b: Box, k: Kind) -> i32 {
    if !b.n? { return 0 }
    return match k { case .A where b.clear() => 1 default => b.n + 1 }
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
}

fn in_a_loop(@inout b: Box, k: Kind) -> i32 {
    if !b.n? { return 0 }
    var s = 0
    for var i = 0; i < 3; ++i {
        s += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
        match k {
            case .A where b.clear() { return s }
            default { s += 1 }
        }
    }

    return s
}

fn only_reads(@inout b: Box, k: Kind) -> i32 {
    if !b.n? { return 0 }
    match k {
        case .A where b.look() { return b.n }
        default { return b.n }
    }
}

fn tests_again(@inout b: Box, k: Kind) -> i32 {
    if !b.n? { return 0 }
    match k {
        case .A where b.n? { return b.n }
        default { return b.n }
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
