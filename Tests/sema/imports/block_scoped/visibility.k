// An import written in a block is seen from the import to the end of that
// block, nested blocks included: not before it, not after the block closes,
// and not in another function.

fn before() {
    io::println("a")
}

fn f() {
    io::println("b")
    import std::io
    io::println("c")
    {
        io::println("d")
    }
}

fn sibling() {
    io::println("e")
}

fn main() -> i32 {
    {
        import std::io
        io::println("f")
    }
    io::println("g")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: visibility.k:6:5: error [R020E]: use of undeclared identifier 'io'
// CHECK: visibility.k:10:5: error [R020E]: use of undeclared identifier 'io'
// CHECK: visibility.k:19:5: error [R020E]: use of undeclared identifier 'io'
// CHECK: visibility.k:27:5: error [R020E]: use of undeclared identifier 'io'
