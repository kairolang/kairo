// The elements of a zero-sized array's literal are built once each, where the
// array is, in the order written: an element type that can be neither copied
// nor moved is accepted in a module's variable, a local, an argument, a field
// and an array of arrays, as one with storage is.

import std::io::println

var log: string

fn note(c: char) {
    log.push(c)
}

fn pick(c: char) -> char {
    note(c)
    return c
}

fn flush(const what: string) {
    println(f"{what}: {log}")
    log = ""
}

// zero-sized: no fields
class Pin {
    fn Pin(self) {
        note('0')
    }

    fn Pin(self, k: char) {
        note(k)
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
    fn op finally(self) {
        note('~')
    }
}

struct Row {
    var g: [Pin; 2]
    var n: char
}

struct Grid {
    var g: [[Pin; 2]; 2]
    var n: char
}

var shared: [Pin; 2] = [Pin('a'), Pin('b')]

fn rows(const a: [[Pin; 2]; 2]) -> usize {
    return a.size() * 10 + a[0].size()
}

fn main() -> i32 {
    flush("module")
    {
        var a: [Pin; 2] = [Pin('a'), Pin('b')]
        note('|')
    }

    flush("local")
    {
        var a: [[Pin; 2]; 2] = [[Pin('a'), Pin('b')], [Pin('c'), Pin('d')]]
        note('|')
    }

    flush("nested")
    if rows([[Pin('a'), Pin('b')], [Pin('c'), Pin('d')]]) != 22 {
        return 1
    }

    flush("argument")
    {
        var r = Row { g: [Pin('a'), Pin('b')], n: pick('n') }
        note('|')
    }

    flush("field")
    {
        var r = Row { n: pick('n'), g: [Pin(pick('1')), Pin('b')] }
        note('|')
    }

    flush("field-order")
    {
        var r = Grid { n: pick('n'), g: [[Pin('a'), Pin('b')], [Pin('c'), Pin('d')]] }
        note('|')
    }

    flush("field-nested")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: {{^}}module: ab{{$}}
// CHECK-NEXT: {{^}}local: ab|~~{{$}}
// CHECK-NEXT: {{^}}nested: abcd|~~~~{{$}}
// CHECK-NEXT: {{^}}argument: abcd~~~~{{$}}
// CHECK-NEXT: {{^}}field: abn|~~{{$}}
// CHECK-NEXT: {{^}}field-order: n11b|~~{{$}}
// CHECK-NEXT: {{^}}field-nested: nabcd|~~~~{{$}}
