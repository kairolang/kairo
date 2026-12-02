// `@create(in: A)` and `@try_create(in: A)` take the block from A, and
// `@destroy(in: A)` gives it back to A. The block is allocated after every
// argument (or initializer field value) that can panic has run, so one that
// panics leaves no block behind: A's count of live blocks is back to zero,
// and no constructor ran.

import std::io::println
import std::mem::System

static allocs: i32 = 0
static frees: i32 = 0
static ctors: i32 = 0
static fails: i32 = 0

class Counting {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { allocs += 1; return System::alloc(size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { frees += 1; System::free(ptr, size, align) }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return &null }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { allocs += 1; return System::alloc_zeroed(size, align) }
}

class BadInput {
    pub var at: i32
    fn BadInput(self, at: i32) { self.at = at }
}

class Pair {
    pub var a: i32
    pub var b: i32
    fn Pair(self, a: i32, b: i32) { self.a = a; self.b = b; ctors += 1 }
}

struct PS {
    pub var a: i32
    pub var b: i32
}

fn parse(s: string) panic(BadInput) -> i32 {
    if s == "" {
        panic BadInput(0)
    }

    return s.size() as i32
}

fn check(c: bool, what: string) {
    if !c {
        println(f"FAIL: {what}")
        fails += 1
    }
}

fn routes() {
    var *p = @create(in: Counting) Pair(1, 2)
    check(allocs == 1 && frees == 0, f"@create(in: Counting) allocates from Counting: {allocs} {frees}")
    @destroy(in: Counting) p
    check(frees == 1, f"@destroy(in: Counting) frees to Counting: {frees}")

    var *q = try @try_create(in: Counting) Pair(3, 4) catch e: AllocError => @create(in: Counting) Pair(0, 0)
    check(allocs == 2 && q->b == 4, f"@try_create(in: Counting) allocates from Counting: {allocs}")
    @destroy(in: Counting) q
    check(frees == 2, f"and its block goes back: {frees}")
}

fn panicking_arg(s: string) panic(BadInput) -> i32 {
    var *p = @create(in: Counting) Pair(parse(s), 7)
    var r = p->a + p->b
    @destroy(in: Counting) p
    return r
}

fn panicking_second_arg(s: string) panic(BadInput) -> i32 {
    var *p = @create(in: Counting) Pair(1, parse(s))
    var r = p->a + p->b
    @destroy(in: Counting) p
    return r
}

fn panicking_field(s: string) panic(BadInput) -> i32 {
    var *p = @create(in: Counting) PS { a: 1, b: parse(s) }
    var r = p->a + p->b
    @destroy(in: Counting) p
    return r
}

fn leaves_nothing() {
    allocs = 0
    frees = 0
    ctors = 0
    var r = try panicking_arg("abc") catch e: BadInput => -1
    check(r == 10 && allocs == 1 && frees == 1, f"a served argument: {r} {allocs} {frees}")

    var s = try panicking_arg("") catch e: BadInput => -1
    check(s == -1, f"the first argument panics: {s}")
    check(allocs == 1 && frees == 1, f"no block left behind by the first argument: {allocs} {frees}")

    var t = try panicking_second_arg("") catch e: BadInput => -1
    check(t == -1, f"the second argument panics: {t}")
    check(allocs == 1 && frees == 1, f"no block left behind by the second argument: {allocs} {frees}")
    check(ctors == 1, f"no constructor ran for a panicking argument: {ctors}")

    var u = try panicking_field("ab") catch e: BadInput => -1
    check(u == 3 && allocs == 2 && frees == 2, f"a served field: {u} {allocs} {frees}")
    var v = try panicking_field("") catch e: BadInput => -1
    check(v == -1, f"a field value panics: {v}")
    check(allocs == 2 && frees == 2, f"no block left behind by a field value: {allocs} {frees}")
}

fn main() -> i32 {
    routes()
    leaves_nothing()
    println(f"done, {fails} failures")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: done, 0 failures
