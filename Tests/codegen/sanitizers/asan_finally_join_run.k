// A join of a path that moved a local and one that ended it with
// `finally()`, under AddressSanitizer: each local owns heap memory, and the
// whole assignment after the join builds the new value in place on both
// paths, destroying first only what the move path left there. An `op =`
// on the storage `finally()` emptied would free the old buffer a second
// time and copy into freed memory, and the new value would never be
// destroyed: the program stops with a report, or the counts differ. A move
// hands the value on and leaves a shell that counts nothing when destroyed.
// --heaplib=libc: under the default heap mimalloc replaces malloc in the
// executable and the instrumented program crashes before main.
import std::io::println

var made: i32 = 0
var gone: i32 = 0

/// COPY only: its moves are copies, never destructive.
class CBuf {
    var xs:   [i32]
    var owns: bool  = false
    fn CBuf(self, n: i32) {
        for var i: i32 = 0; i < n; ++i {
            self.xs.push(i)
        }
        self.owns = true
        made += 1
    }
    @copy fn CBuf(self, const other: Self) {
        self.xs   = other.xs.copy()
        self.owns = true
        made += 1
    }
    fn op finally(self) {
        if self.owns { gone += 1 }
    }
}

class MBuf {
    var xs:   [i32]
    var owns: bool  = false
    fn MBuf(self, n: i32) {
        for var i: i32 = 0; i < n; ++i {
            self.xs.push(i)
        }
        self.owns = true
        made += 1
    }
    @move fn MBuf(self, other: Self) {
        self.xs    = other.xs
        self.owns  = other.owns
        other.owns = false
    }
    fn op finally(self) {
        if self.owns { gone += 1 }
    }
}

fn keep_c(b: CBuf) -> usize { return b.xs.size() }

fn take_m(b: MBuf) -> usize { return b.xs.size() }

fn keep_m(@move b: MBuf) -> usize { return b.xs.size() }

fn c_join(c: bool) -> usize {
    var b = CBuf(100)
    var n: usize = 0
    if c { n = keep_c(std::move(b)) } else { b.finally() }
    b = CBuf(200)
    return n + b.xs.size()
}

fn c_join_swapped(c: bool) -> usize {
    var b = CBuf(300)
    var n: usize = 0
    if c { b.finally() } else { n = keep_c(std::move(b)) }
    b = CBuf(400)
    return n + b.xs.size()
}

fn m_join(c: bool) -> usize {
    var b = MBuf(500)
    var n: usize = 0
    if c { n = take_m(b) } else { b.finally() }
    b = MBuf(600)
    return n + b.xs.size()
}

fn m_param_join(c: bool) -> usize {
    var b = MBuf(700)
    var n: usize = 0
    if c { n = keep_m(b) } else { b.finally() }
    b = MBuf(800)
    return n + b.xs.size()
}

fn main() -> i32 {
    var sum: usize = 0
    sum += c_join(true)
    sum += c_join(false)
    sum += c_join_swapped(true)
    sum += c_join_swapped(false)
    sum += m_join(true)
    sum += m_join(false)
    sum += m_param_join(true)
    sum += m_param_join(false)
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
// CHECK: sum 5600
// CHECK-NEXT: made [[N:[0-9]+]] gone [[N]]
