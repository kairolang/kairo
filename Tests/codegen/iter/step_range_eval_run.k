// An 'eval for' over a range of a Step type that is not an integer steps it
// at compile time and expands one copy per value: char ranges, '..' and
// '..=', reversed (no copy), and a user type whose 'op l++', 'op ==' and
// 'op <=>' are eval fns, its bounds eval bindings. In each copy the binder
// is a constant ('eval if' on it). Inside an eval fn the loop is an ordinary
// one that runs at compile time.

struct Lap {
    var n: i32
}

extend Lap {
    pub eval fn op l++ (self) -> Lap {
        self.n += 1
        return self
    }

    pub eval fn op == (const self, const o: Lap) -> bool {
        return self.n == o.n
    }

    pub eval fn op <=> (const self, const o: Lap) -> Ordering {
        return self.n <=> o.n
    }
}

eval FIRST = Lap { n: 2 }
eval LAST  = Lap { n: 5 }

eval fn letters() -> u32 {
    var s: u32 = 0
    eval for c in 'a'..='c' {
        s += c as u32
    }

    return s
}

eval LETTERS = letters()

fn main() -> i32 {
    // 'a', 'b': two copies, in order
    var copies     = 0
    var code:  u32 = 0
    eval for c in 'a'..'c' {
        copies += 1
        code = code * 1000 + (c as u32)
    }

    if copies != 2 || code != 97098 {
        return 1
    }

    // 'a', 'b', 'c', and 'b' is a constant in its copy
    copies = 0
    var mid = 0
    eval for c in 'a'..='c' {
        copies += 1
        eval if c == 'b' {
            mid += 1
        }
    }

    if copies != 3 || mid != 1 {
        return 2
    }

    // reversed: no copy
    eval for c in 'c'..'a' {
        copies += 100
    }

    if copies != 3 {
        return 3
    }

    // a user type stepped at compile time: 2 + 3 + 4
    var s = 0
    eval for l in FIRST..LAST {
        s += l.n
    }

    if s != 9 {
        return 4
    }

    if LETTERS != 97 + 98 + 99 {
        return 5
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
