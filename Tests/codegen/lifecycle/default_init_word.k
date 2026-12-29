// `= default` starts a variable or a field from its type's default, as a
// declaration with no initializer does: the same values, the same
// constructor and destructor calls in the same order, and the same code.
// `plain` below is this file with the word taken out of every declaration
import std::io::println

var made:  i32 = default
var ended: i32 = default

class Res {
    var id: i32 = default
    fn Res(self) {
        made += 1
        self.id = made
        println(f"Res {self.id}")
    }

    @copy fn Res(self, const other: Self) = delete
    fn op finally(self) {
        ended += 1
        println(f"~Res {self.id}")
    }
}

enum Level { Low = 0, High = 1 }

struct Pod {
    var n:    i32      = default
    var name: string   = default
    var next: *Pod?    = default
    var kind: Level    = default
    var grid: [i32; 3] = default
    var set:  i32      = 7
}

// a part with no value to assume stays unset until the local sets it
struct Part { var ok: bool; var n: i32 = 2 }
struct Whole { var part: Part = default; var n: i32 = default }

class Held {
    static s:   i64 = default
    var    r:   Res = default
    var    x:   f64 = default
    const  tag: i32 = default
    fn Held(self, tag: i32) {
        self.tag = tag
    }
}

union Word {
    var i: u32 = default
    var f: f32
}

interface Start {
    fn Start(self)
}

class Seed {
    var n: i32 = 11
    pub fn Seed(self) { }
}

fn <T impl Start> started() -> T {
    var t: T = default
    return t
}

struct Two { var a: i32 = 4; var b: i32 = default }

fn <T impl Copyable> filled(y: T) -> [T] {
    var xs: [T] = default
    xs.push(y)
    return xs
}

class <T> Slot {
    var many: [T] = default
    var n:    i32 = default
}

var    g_text:   string = default
static g_static: i32    = default
const  G_CONST:  i32    = default
thread g_thread: i32    = default

fn counted() -> i32 {
    static n: i32 = default
    thread t: i32 = default
    n += 1
    t += 2
    return n * 10 + t
}

fn locals() {
    var   i:    i32           = default
    var   f:    f64           = default
    var   s:    string        = default
    var   v:    [i32]         = default
    var   m:    {string: i32} = default
    var   a:    [u8; 4]       = default
    var   t:    (i32, string) = default
    var   p:    *i32?         = default
    var   q:    i32?          = default
    const c:    i32           = default
    var   wide: i32           = default
    println(
        f"{i} {f} '{s}' {v.size()} {m.size()} {a[3]} {t.0} '{t.1}' {c} {wide}",
    )

    println(f"{p == null} {q == null}")
}

fn records() {
    var a: Res = default
    println("between")
    {
        var b: Res = default
        println("inner")
    }

    var h = Held(9)
    println(f"{h.x} {h.tag} {h.r.id} {Held::s}")
    var p: Pod = default
    println(
        f"{p.n} '{p.name}' {p.next == null} {p.kind == Level::Low} {p.grid[2]} {p.set}",
    )

    var w: Whole = default
    w.part.ok = true
    println(f"{w.part.ok} {w.part.n} {w.n}")
    var u: Word = default
    println(f"{u.i}")
    var x: Slot<bool> = default
    println(f"{x.many.size()} {x.n}")
    var y: Two = default
    println(f"{y.a} {y.b} {started<Seed>().n}")
}

fn main() -> i32 {
    locals()
    records()
    for var i: i32 = default; i < 2; ++i {
        println(f"i {i}")
    }

    for var r: Res = default; r.id < 5; r.id += 1 {
        println("loop")
    }

    var last = counted() + counted()
    println(f"{last} '{g_text}' {g_static} {G_CONST} {g_thread}")
    println(f"{filled(3).size()} {filled<string>("a").size()}")
    println(f"made {made} ended {ended}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d/word %t.d/plain
// RUN: cp %s %t.d/word/m.k
// RUN: python3 -c "import re,sys; t=open(sys.argv[1]).read(); open(sys.argv[2],'w').write(re.sub(r'( =\n? *default)\b', lambda m: '\n' * m[1].count('\n'), t.split('// --- lit')[0]))" %s %t.d/plain/m.k
// RUN: grep -v "^//" %t.d/plain/m.k | not grep "default"
//
// RUN: cd %t.d/word && %kairo m.k -o w.exe && ./w.exe > out.txt
// RUN: cd %t.d/plain && %kairo m.k -o p.exe && ./p.exe > out.txt
// RUN: diff %t.d/word/out.txt %t.d/plain/out.txt
// RUN: %FileCheck %s --match-full-lines < %t.d/word/out.txt
//
// RUN: cd %t.d/word && %kairo m.k --emit llvm-ir -o m.ll
// RUN: cd %t.d/plain && %kairo m.k --emit llvm-ir -o m.ll
// RUN: diff -I DIFile %t.d/word/m.ll %t.d/plain/m.ll
//
// CHECK:      0 0 '' 0 0 0 0 '' 0 0
// CHECK-NEXT: true true
// CHECK-NEXT: Res 1
// CHECK-NEXT: between
// CHECK-NEXT: Res 2
// CHECK-NEXT: inner
// CHECK-NEXT: ~Res 2
// CHECK-NEXT: Res 3
// CHECK-NEXT: 0 9 3 0
// CHECK-NEXT: 0 '' true true 0 7
// CHECK-NEXT: true 2 0
// CHECK-NEXT: 0
// CHECK-NEXT: 0 0
// CHECK-NEXT: 4 0 11
// CHECK-NEXT: ~Res 3
// CHECK-NEXT: ~Res 1
// CHECK-NEXT: i 0
// CHECK-NEXT: i 1
// CHECK-NEXT: Res 4
// CHECK-NEXT: loop
// CHECK-NEXT: ~Res 5
// CHECK-NEXT: 36 '' 0 0 0
// CHECK-NEXT: 1 1
// CHECK-NEXT: made 4 ended 4
