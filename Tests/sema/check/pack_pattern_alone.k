// A pattern over a pack that is the program's only problem (`[T]...` as a
// pack parameter's type, `*T...` as a type argument) is refused before
// lowering: no CallLowering abort, no backend error.
class <...T> Tup { var v: i32 = 0 }

fn <...T> sizes(...args: [T]...) -> i32 { return 0 }
fn <...T> pointers(...args: T) -> Tup<*T...> { return Tup<*T...>() }

fn main() -> i32 {
    var xs: [i32] = [1]
    var ys: [bool] = [true]
    var p = pointers(1, true)
    return sizes(xs, ys) + p.v
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not=I003E --implicit-check-not=Internal --implicit-check-not=CL001E
// RUN: test ! -e %t.exe
// CHECK: pack_pattern_alone.k:6:26: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_alone.k:6:27: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_alone.k:7:39: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_alone.k:7:40: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_alone.k:7:59: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_alone.k:7:60: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
