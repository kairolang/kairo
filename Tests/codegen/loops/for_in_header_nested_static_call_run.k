// A for-in header whose iterable is a static call, one of whose arguments is
// another static call taking a method-call argument, type-checks and runs
// without help from locals bound before the loop.

import std::io

class Cfg {
    pub var on: bool = true
    pub fn triple(self) -> string { return "x86_64" }
}

class Words {
    pub static fn macros_for(m: bool, t: string) -> i32 {
        if m { return t.size() as i32 }
        return 0
    }
    pub static fn driver(i: i32, m: i32, e: bool) -> [string] {
        var r: [string] = []
        r.push("-g")
        if e { r.push("-e") }
        return r
    }
}

class Build {
    pub var cfg: Cfg = Cfg()
    pub fn run(self) -> i32 {
        var n = 0
        for var w in Words::driver(1, Words::macros_for(self.cfg.on, self.cfg.triple()), true) {
            n += w.size() as i32
        }
        return n
    }
}

fn main() -> i32 {
    var b = Build()
    io::println(f"{b.run()}")
    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: 4
