// Names the user did not spell get no SC388W: a declaration a macro
// expansion makes, and a constructor written in an extension, which is
// SC376E alone.
// RUN: { %kairo %s --type-check-only -W SC388 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC388W

macro make_getter!() {
    fn GetFromMacro() -> i32 { return 7 }
}

macro local_counter!() {
    var MacroLocal = 1
}

make_getter!()

struct Pt {
    var x: i32
}

extend Pt {
    fn Pt(self, v: i32) { self.x = v }
    // CHECK-DAG: naming_conventions_exempt.k:[[@LINE-1]]:{{[0-9]+}}: error [SC376E]: a constructor of 'Pt' cannot be declared in an extension; an extension adds no constructors
}

// The user's own spelling beside them still warns.
fn ReadAll() -> i32 {
    // CHECK-DAG: naming_conventions_exempt.k:[[@LINE-1]]:{{[0-9]+}}: warning [SC388W]: function 'ReadAll' is not snake_case; the convention is 'read_all'
    local_counter!()
    return GetFromMacro() + MacroLocal
}

fn main() -> i32 {
    return ReadAll()
}
