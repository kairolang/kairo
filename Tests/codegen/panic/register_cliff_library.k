// The optimiser's remarks and warnings about a library's code are reported
// only when the library file is itself compiled. A program's own function that
// returns a library's wide type is reported at that function, though the
// library forms the same panic set first.
import sys::error::*
import sys::fs
import sys::os_str::OsStr

fn info(path: OsStr) panic(FsError!) -> fs::Metadata {
    return fs::metadata(path, true)
}

fn main() -> i32 {
    var name = "."
    try {
        var m = info(OsStr::of(name))
    } catch {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.sys %t.d && mkdir -p %t.d/std
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t.sys
// RUN: { %kairo --sys-dir %t.sys %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OWN --implicit-check-not="remark [" --implicit-check-not="warning ["
// OWN: register_cliff_library.k:9:4: remark [OPT002R]: 'Panic<Metadata, {{.*}}; its widest payload, 'Metadata', is
//
// A scratch std: imported it is quiet, compiled it reports.
// RUN: printf 'pub struct Big {\n    pub var a: i64\n    pub var b: i64\n    pub var c: i64\n}\npub struct Oops { pub var code: i32 }\npub fn big(n: i32) panic(Oops) -> Big {\n    if n < 0 { panic Oops { code: n } }\n    return Big { a: 1, b: 2, c: 3 }\n}\npub fn fail(n: i32) panic(Big) -> i32 {\n    if n < 0 { panic Big { a: 1, b: 2, c: 3 } }\n    return n\n}\n' > %t.d/std/probe.k
// RUN: touch %t.d/std/module.k
// RUN: printf 'import std::probe\nfn main() -> i32 { return 0 }\n' > %t.d/user.k
// RUN: %kairo --std-dir=%t.d/std %t.d/user.k --type-check-only 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: {{.}}
// RUN: { %kairo --std-dir=%t.d/std %t.d/std/probe.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LIB
// LIB-DAG: probe.k:7:8: remark [OPT002R]: 'Panic<Big, Oops>' is
// LIB-DAG: probe.k:11:8: warning [SC482W]: panic payload 'Big' is 24 bytes
//
// A .k file a C++ file includes: what it imports is still a library.
// RUN: printf 'import sys::fs\nimport sys::os_str::OsStr\npub fn probe() -> i32 {\n    var name = "x"\n    try {\n        var f = fs::open(OsStr::of(name), fs::OpenOptions { read: true })\n    } catch {\n        return 1\n    }\n    return 0\n}\n' > %t.d/inc.k
// RUN: printf '#include "inc.k"\nint main() { return inc::probe() == 2; }\n' > %t.d/inc.cc
// RUN: cd %t.d && %kcc %t.d/inc.cc -o %t.d/inc.exe 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
