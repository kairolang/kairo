// A `compile_error!` that each instance decides reports the value of its
// message, whole: past a colon, with quotes and text beyond ASCII, a raw
// string as written, parts joined, and the text a macro's argument or its
// own body gives. An empty one says nothing.

macro given!(m) { compile_error!(m) }
macro own!() { compile_error!("of the macro") }

fn <T> need(x: T) -> i32 {
    eval if sizeof T > 4 {
        compile_error!("wide: \"T\" is: too wide")
        compile_error!("café: naïve tail ✓")
        compile_error!(r"raw \d\n: tail")
        compile_error!("one " "two")
        compile_error!("")
        given!("from an argument: é")
        own!()
    }

    return 0
}

fn main() -> i32 {
    return need(1 as i32) + need(1 as i64)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | grep "error \[" | sed "s/.*: error/error/" | sort > %t.log
// RUN: %FileCheck %s --match-full-lines --strict-whitespace --implicit-check-not="error [" < %t.log
//      CHECK:error [CL001E]: static assertion failed
// CHECK-NEXT:error [CL001E]: static assertion failed: café: naïve tail ✓
// CHECK-NEXT:error [CL001E]: static assertion failed: from an argument: é
// CHECK-NEXT:error [CL001E]: static assertion failed: of the macro
// CHECK-NEXT:error [CL001E]: static assertion failed: one two
// CHECK-NEXT:error [CL001E]: static assertion failed: raw \d\n: tail
// CHECK-NEXT:error [CL001E]: static assertion failed: wide: "T" is: too wide
