// gdb shows an enum that keeps a dataless variant in a spare value of its
// one payload, and a nullable of it, by variant name: such a value has no tag,
// whether the payload is a pointer, a closed enum or a `bool`. A byte that is
// neither a value nor a variant's prints as an invalid tag.
//
// REQUIRES: gdb
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe
// RUN: %kairo-gdb -nx -batch %t.exe -ex 'break stop' -ex run -ex up -ex 'info locals' -ex 'set var *(char *)&tone = -112' -ex 'print tone' | FileCheck %s --implicit-check-not='Python Exception'

enum <T> Opt { Some { v: T }, None }
enum Color derives u8 { Red, Green, Blue }
enum Tone derives i8 { Low, High }
enum Slot { Has { p: *i32 }, Empty }
enum Mark { Set { c: Color }, Clear, Blank }

type Twice = (bool?)?

fn stop() { }

fn main() -> i32 {
    var x:     i32        = 7
    var pp:    Opt<*i32>  = Opt<*i32>::None
    var cs:    Opt<Color> = Opt<Color>::Some { v: Color::Green }
    var cz:    Opt<Color> = Opt<Color>::None
    var tone:  Opt<Tone>  = Opt<Tone>::None
    var slot:  Slot       = Slot::Empty
    var mark:  Mark       = Mark::Blank
    var held:  Mark?      = Mark::Clear
    var gone:  Mark?      = null
    var bs:    Opt<bool>  = Opt<bool>::Some { v: true }
    var bz:    Opt<bool>  = Opt<bool>::None
    var bn:    Opt<bool>? = null
    var bh:    Opt<bool>? = bz
    var flag:  bool?      = false
    var unset: bool?      = null
    var outer: Twice      = null
    stop()
    return x - 7
}

// CHECK: pp = Opt<*i32>::None
// CHECK: cs = Opt<{{.*}}Color>::Some { v: {{.*}}Green }
// CHECK: cz = Opt<{{.*}}Color>::None
// CHECK: tone = Opt<{{.*}}Tone>::None
// CHECK: slot = Slot::Empty
// CHECK: mark = Mark::Blank
// CHECK: held = Mark::Clear
// CHECK: gone = null
// CHECK: bs = Opt<bool>::Some { v: true }
// CHECK: bz = Opt<bool>::None
// CHECK: bn = null
// CHECK: bh = Opt<bool>::None
// CHECK: flag = false
// CHECK: unset = null
// CHECK: outer = null
// CHECK: = Opt<{{.*}}Tone>::<invalid tag>
