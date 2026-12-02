// `@create T(arg)` binds its arguments to T's constructor as a direct `T(arg)`
// does: a `const` argument whose type has no copy (a class holding a vector of
// strings and a map) reaches a `const` constructor parameter by reference, is
// neither copied nor moved, and stays readable after.

import std::io::println

class Config {
    pub var names: [string]
    pub var sizes: {string: i64}
}

class Benchmark {
    pub var runs: i64
    fn Benchmark(self) { self.runs = 0 }
    virtual fn run(self) -> i64 { return 0 }
    virtual fn op finally(self) {}
}

class Sieve derives Benchmark {
    pub var limit: i64
    fn Sieve(self, const cfg: Config) {
        self.limit = cfg.sizes["sieve"] + cfg.names.size() as i64
    }
    override fn run(self) -> i64 { return self.limit }
}

fn make() -> Config {
    var c = Config()
    c.names.push("sieve")
    c.sizes["sieve"] = 41
    return c
}

fn main() -> i32 {
    const cfg = make()
    var *s = @create Sieve(cfg)
    println(f"{s->run()} {cfg.names.size()}")
    @destroy s
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: 42 1
