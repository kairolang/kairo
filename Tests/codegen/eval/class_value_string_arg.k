// EVAL.md 7e: a class that holds a `string` is not structural, so it cannot be
// the type of a generic value parameter: C++ needs a class-type template
// parameter to have only public members, and string's are private.
// A string literal in the argument does not change that.

pub struct Config {
    pub var size: i32
    pub var label: string
    eval fn Config(self, size: i32, label: string) {
        self.size = size
        self.label = label
    }
}

class <eval C: Config> Widget {
    fn Widget(self) { }
    fn size(const self) -> i32 { return C.size }
}

fn main() -> i32 {
    var a = Widget<Config(4, "small")>()
    return a.size()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG: class_value_string_arg.k:{{[0-9]+}}:{{[0-9]+}}: error [SC183E]: 'Config' cannot be the type of a generic value parameter: its field 'label' is a 'string'
// DIAG: note [SC183N]: declared here
