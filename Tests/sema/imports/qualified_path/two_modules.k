// Each module is counted on its own: four uses of std::io warn once, three
// of the file beside this one (self::lib::count) stay silent.

fn main() -> i32 {
    var n = self::lib::count::one()
    std::io::println("a")
    n += self::lib::count::one()
    std::io::println("b")
    std::io::println("c")
    n += self::lib::count::one()
    std::io::println("d")
    return n - 3
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: two_modules.k:11:5: warning [R079W]: 'std::io' is named by its full path 4 times in this file, with no import of it
