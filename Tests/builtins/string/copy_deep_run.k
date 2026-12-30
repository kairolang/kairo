// copy() is the deep copy of a string. A copy of a view or of a heap
// string has bytes of its own, so writing to or dropping the source leaves
// it as it was. A copy of a literal is the same literal: its bytes are
// static and never written, and writing to the copy moves it to the heap
// first. The empty string copies to the empty literal.

import std::io

fn ck(ok: bool, const what: string) {
    if !ok {
        io::println(f"FAIL {what}")
    }
}

/// A copy of a view of a heap string that is written to and then dropped.
fn copy_of_dropped_view() -> string {
    var h = "dropped source".view().copy()
    var v = h[0..7]
    var c = v.copy()
    ck(c.is_owned() && !c.is_view() && !c.is_static(), "a view's copy is owned")
    ck(c.data() != v.data(), "a view's copy has its own bytes")
    h.clear()
    h.push_string(
        "XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX",
    )

    ck(c == "dropped", "a view's copy survives a write to the source")
    return c
}

fn main() -> i32 {
    // A view.
    var kept = copy_of_dropped_view()
    ck(
        kept == "dropped" && kept.is_owned(),
        "a view's copy survives its source",
    )

    var base = "héllo, wörld".view().copy()
    var bv   = base[0..6]
    var bc   = bv.copy()
    ck(
        bc.is_owned() && bc == "héllo" && bc.codepoints() == 5,
        "a non-ASCII view's copy",
    )

    // A literal.
    var lit = "literal"
    var lc  = lit.copy()
    ck(lc.is_static() && !lc.is_owned(), "a literal's copy is a literal")
    ck(lc.data() == lit.data(), "a literal's copy shares the static bytes")
    lc.push('!')
    ck(
        lc.is_owned() && lc == "literal!",
        "writing to a literal's copy moves it to the heap",
    )

    ck(lit == "literal" && lit.is_static(), "the literal is unchanged")

    // A heap string.
    var h  = "heap text".view().copy()
    var hc = h.copy()
    ck(
        hc.is_owned() && hc.data() != h.data() && hc == h,
        "a heap string's copy is a heap copy",
    )

    h.push_string(" grows")
    ck(
        hc == "heap text" && h == "heap text grows",
        "a heap string's copy is independent",
    )

    // The empty string.
    var e  = string().copy()
    var ev = base[3..3].copy()
    ck(e.is_empty() && !e.is_owned(), "the empty string's copy owns nothing")
    ck(ev.is_empty() && !ev.is_owned(), "an empty view's copy owns nothing")

    io::println(f"{kept} {bc} {lc} {lit} {hc} {e.size()} {ev.size()}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines --implicit-check-not=FAIL
// CHECK: dropped héllo literal! literal heap text 0 0
