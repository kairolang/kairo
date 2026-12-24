// A record built field by field, in the order written, is borrowed as a
// receiver where nothing else in the file needs storage of its own.

import std::io::println

class Pin {
    var a: [i32; 4]

    fn Pin(self) {
        self.a = [0, 0, 0, 0]
    }

    fn Pin(self, a: i32) {
        self.a = [a, a, a, a]
    }

    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete

    fn op finally(self) {
        say(f"~{self.a[1]}")
        self.a[0] = -100
    }
}

struct Late {
    var a: i32
    var m: Pin
}

extend Late {
    fn one(const self) -> i32 {
        return self.a
    }
}

var out: string = ""

fn say(const s: string) {
    out.push_string(s)
    out.push_string(" ")
}

fn n(x: i32) -> i32 {
    say(f"n{x}")
    return x
}

fn end(const tag: string, v: i32) {
    println(f"{tag}: {v} {out}")
    out.clear()
}

fn main() -> i32 {
    var x = Late { m: Pin(n(1)), a: n(2) }.one()
    end("receiver", x)
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK:      receiver: 2 n1 n2 ~1
