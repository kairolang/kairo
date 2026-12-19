// A C++ container is walked by a generator in the caller, then handed to
// `from_pairs` / `from_range`.

import std::io
ffi "c++" import "unordered_map"
ffi "c++" import "unordered_set"

var bad = 0
fn ck(c: bool, w: string) { if !c { bad += 1; io::println(f"FAIL {w}") } }

fn walk(const um: cxx::std::unordered_map<i32, i32>) -> yield (i32, i32) {
    for p in um { yield (p.first, p.second) }
}

fn walk_set(const us: cxx::std::unordered_set<i32>) -> yield i32 {
    for x in us { yield x }
}

fn main() -> i32 {
    var um = cxx::std::unordered_map<i32, i32>()
    um.emplace(1, 10)
    um.emplace(2, 20)
    var m = HashMap<i32, i32>::from_pairs(walk(um))
    ck(m.size() == 2 && *unwrap!(m.get(2)) == 20, "cxx map")

    var us = cxx::std::unordered_set<i32>()
    us.insert(5)
    us.insert(6)
    var s = HashSet<i32>::from_range(walk_set(us))
    ck(s.size() == 2 && 6 in s, "cxx set")
    return bad
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
