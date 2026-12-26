import std::io::*

fn half(x: F512) -> F512 {
    return x
}

fn main() -> i32 {
    var a? = F256::from_string("1.5")
    var b? = "2.5".parse<F512>()
    var c  = F8E4M3::from_bits(0x38)
    if a? && b? {
        var h = half(b)
        println(f"ok {c.bits}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// A file that names a wide float class (F256, F512, F8E4M3) with no f256 /
// f512 / f8 keyword or literal imports the class file implicitly, as a file
// that writes the keyword does: the names bind in type and expression
// position, and the program compiles and runs. Each class file shows as a
// prelude-shaped import of the file, beside the builtin root's own.
// RUN: { %kairo %s --type-check-only --print-imports 2>&1 || true; } | %FileCheck %s --check-prefix=IMP --implicit-check-not="error ["
// IMP: -- overlays:
// IMP-NEXT: fid 0: {{[0-9]+}} overlay key(s)
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// IMP-NEXT: <prelude> import builtin::* (src=fid
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: ok 56
