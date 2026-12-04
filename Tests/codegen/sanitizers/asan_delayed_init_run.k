// Delayed initialization under AddressSanitizer: a local declared without
// an initializer whose type has no default owns heap memory once a whole
// assignment builds it. The storage holds no object before that, so
// nothing may be destroyed or assigned over there: an exit that never
// built it frees nothing, the first assignment constructs in place, and
// one reached with the object maybe there frees it first. A destructor run
// on the empty storage, or an assignment over it, frees or reads memory
// that was never allocated, which stops the program with a report. Every
// object built is destroyed exactly once. --heaplib=libc: under the default
// heap mimalloc replaces malloc in the executable and the instrumented
// program crashes before main.
import std::io::println

var made: i32 = 0
var gone: i32 = 0

class Buf {
    var xs: [i32]
    fn Buf(self, n: i32) {
        for var i: i32 = 0; i < n; ++i {
            self.xs.push(i)
        }
        made += 1
    }
    @move fn Buf(self, other: Self) = default
    fn op finally(self) {
        gone += 1
    }
}

fn len(b: *Buf) -> usize {
    return b->xs.size()
}

fn may(x: i32) panic -> i32 {
    if x > 0 { panic "boom" }
    return x
}

fn both(c: bool) -> usize {
    var b: Buf
    if c { b = Buf(100) } else { b = Buf(200) }
    return len(&b)
}

fn one_branch(c: bool) {
    var b: Buf
    if c { b = Buf(300) }
}

fn early(c: bool) -> usize {
    var b: Buf
    if c { return 0 }
    b = Buf(400)
    return len(&b)
}

fn in_loop() -> usize {
    var b: Buf
    var total: usize = 0
    for var i: i32 = 0; i < 3; ++i {
        b = Buf(500 + i)
        total += len(&b)
    }
    return total
}

fn panics_between(x: i32) panic -> usize {
    var b: Buf
    var v = may(x)
    b = Buf(600 + v)
    return len(&b)
}

fn caught(x: i32) -> usize {
    try {
        return panics_between(x)
    } catch {
        return 1
    }
}

fn try_local(x: i32) -> usize {
    var b: Buf
    try {
        b = Buf(700 + may(x))
    } catch {
        b = Buf(800)
    }
    return len(&b)
}

fn then_finally() {
    var b: Buf
    b = Buf(900)
    b.finally()
}

fn main() -> i32 {
    var sum: usize = 0
    sum += both(true)
    sum += both(false)
    one_branch(true)
    one_branch(false)
    sum += early(true)
    sum += early(false)
    sum += in_loop()
    sum += caught(1)
    sum += caught(0)
    sum += try_local(0)
    sum += try_local(1)
    then_finally()
    println(f"sum {sum}")
    println(f"made {made} gone {gone}")
    return made - gone
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: asan-runtime, run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --target=x86_64-linux-gnu -g -fsanitize-address --heaplib=libc --sanitizer-runtime-dir=%sanitizer_rt -o %t.exe --cache-dir %t.d/k
// RUN: env ASAN_OPTIONS=detect_leaks=0 %t.exe > %t.d/out.txt 2>&1
// RUN: %FileCheck %s < %t.d/out.txt
// CHECK-NOT: AddressSanitizer
// CHECK: sum 4304
// CHECK-NEXT: made 11 gone 11
