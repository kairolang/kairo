// A pack parameter typed by a pattern over its pack (`Box<T>...`, `[T]...`,
// `*T...`, or `Box<T>` without the `...`) is one SC116E with a note at the
// pack. The parameter's type is refused where it is resolved, so the call,
// the `for` over the pack and code generation add nothing after it.
class <T> Box { var v: i32 = 0 }

fn <...T> count(...args: Box<T>...) -> i32 {
    var n = 0
    for a in args { n += 1 }
    return n
}
fn <...T> vectors(...args: [T]...) -> i32 { return 0 }
fn <...T> arrays(...args: [T; 2]...) -> i32 { return 0 }
fn <...T> pointers(...args: *T...) -> i32 { return 0 }
fn <...T> const_pointers(...args: *const T...) -> i32 { return 0 }
fn <...T> unexpanded(...args: Box<T>) -> i32 { return 0 }

fn main() -> i32 {
    var a = 1
    var b = true
    var xs: [i32] = [1]
    var ys: [bool] = [true]
    var p: [i32; 2] = [1, 2]
    var q: [bool; 2] = [true, false]
    var n = count(Box<i32>(), Box<bool>()) + unexpanded(Box<i32>())
    n += vectors(xs, ys) + arrays(p, q)
    return n + pointers(&a, &b) + const_pointers(&a, &b)
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not=I003E --implicit-check-not=Internal
// RUN: test ! -e %t.exe
// CHECK: pack_pattern_params.k:7:26: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:7:30: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_params.k:12:28: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:12:29: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_params.k:13:27: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:13:28: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_params.k:14:29: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:14:30: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_params.k:15:35: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:15:42: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_params.k:16:31: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_params.k:16:35: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
