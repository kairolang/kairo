// A pattern over a type pack as a type argument (`Tup<Box<T>...>`,
// `Tup<*T...>`) is one SC116E with a note at the pack, in a return type, a
// construction, a parameter, a field and a partial specialization's pattern.
// The type is refused where it is resolved, so the calls and member reads
// that use it add nothing after it. A bare pack (`Tup<T...>`) still expands.
class <T> Box { var v: i32 = 0 }
class <...T> Tup { var v: i32 = 0 }

fn <...T> wrap(...args: T) -> Tup<Box<T>...> { return Tup<Box<T>...>() }
fn <...T> unwrap_all(t: Tup<Box<T>...>) -> i32 { return t.v }
fn <...T> pointers(...args: T) -> Tup<*T...> { return Tup<*T...>() }
class <...T> Holder { var t: Tup<Box<T>...> }
struct <...A> Pick { var v: i32 = 0 }
struct <...A> Pick<Box<A>...> { var w: i32 = 1 }
fn <...T> bare(...args: T) -> Tup<T...> { return Tup<T...>() }

fn main() -> i32 {
    var w = wrap(1, true)
    var t = Tup<Box<i32>, Box<bool>>()
    var p = pointers(1, true)
    var h = Holder<i32, bool>()
    var k = Pick<Box<i32>>()
    var b = bare(1, true)
    return w.v + unwrap_all(t) + p.v + h.t.v + k.v + b.v
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --implicit-check-not=error --implicit-check-not=I003E --implicit-check-not=Internal
// RUN: test ! -e %t.exe
// CHECK: pack_pattern_type_args.k:9:35: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:9:39: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:9:59: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:9:63: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:10:29: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:10:33: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:11:39: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:11:40: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:11:59: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:11:60: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:12:34: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:12:38: note [SC116N]: the pattern repeats type pack 'T'; only a bare pack expands, as 'T...'
// CHECK: pack_pattern_type_args.k:14:20: error [SC116E]: a pack expansion over a pattern is not yet supported
// CHECK-NEXT: pack_pattern_type_args.k:14:24: note [SC116N]: the pattern repeats type pack 'A'; only a bare pack expands, as 'A...'
