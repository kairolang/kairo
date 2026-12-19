// An eval context reads a string's byte length and emptiness: size() and
// is_empty() run at compile time on a literal, on an eval binding and on
// the field of an eval class value, and give what they give at run time.
// The same calls from ordinary code are plain run-time calls.

eval NAME          = "Kairo"
eval EMPTY: string = ""

pub class Config {
    pub var label: string
    pub var n:     i32
    eval fn Config(self, label: string, n: i32) {
        self.label = label
        self.n     = n
    }
}

eval CFG = Config("cfg", 4)

eval fn width(s: string) -> usize {
    return s.size()
}

eval fn blank(s: string) -> bool {
    return s.is_empty()
}

eval fn name_width() -> usize {
    return NAME.size()
}

eval fn cfg_width() -> usize {
    return CFG.label.size()
}

eval W  = width("hello")
eval B  = blank("")
eval NB = blank("x")
eval CW = cfg_width()

fn main() -> i32 {
    var rt = "hello"
    if W != rt.size() {
        return 1
    }

    if width("héllo") != 6 { // bytes, not characters
        return 2
    }

    if !B || NB {
        return 3
    }

    if name_width() != 5 || name_width() != NAME.size() {
        return 4
    }

    if CW != 3 || cfg_width() != CFG.label.size() {
        return 5
    }

    if EMPTY.size() != 0 || !EMPTY.is_empty() || NAME.is_empty() {
        return 6
    }

    if rt.is_empty() {
        return 7
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
