pub struct Config {
    pub var size: i32
    pub var label: string
    eval fn Config(self, size: i32, label: string) {
        self.size = size
        self.label = label
    }
}

eval SMALL = Config(4, "small")

class <eval C: Config> Widget {
    fn Widget(self) { }
}

fn main() -> i32 {
    var a = Widget<Config(4, "small")>()
    var b: Widget<SMALL> = a
    var d: Widget<Config(5, "small")> = b
    return 0
}

// A class with a `string` field is structural for a value argument: the
// builtin string's bytes are the argument, and its private fields
// do not make the class one. Line 18 accepts (the call is SMALL); a
// different field value is a different type.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: class_value_string_field.k:19:41: error [SC028E]: cannot convert 'Widget<Config { size: 4, label: "small" }>' to 'Widget<Config { size: 5, label: "small" }>'
