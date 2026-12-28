// A string hole read through a pointer into a record temporary
// (`*make().get_text()`, a view of the temporary's field) keeps that
// temporary alive to the end of the f-string, the full expression it is
// created in: the bytes are formatted from the live object, and its
// destructor runs after every later hole has been read.
//
// `Tok`'s destructor counts itself and overwrites its text, so a read of a
// destroyed temporary shows as "<dead>" and a destruction before a later
// hole shows in that hole's `{drops}`.

import std::io::*

var drops: i32 = 0

class Tok {
    pub var text: string

    fn Tok(self, s: string) {
        self.text = s
    }

    static fn resolve(s: string) -> Tok {
        return Tok(s)
    }

    fn get_text(const self) -> unsafe *const string {
        return unsafe &self.text
    }

    fn self_ptr(self) -> unsafe *Self {
        return unsafe &self
    }

    fn op finally(self) {
        drops += 1
        self.text = "<dead>"
    }
}

fn make(s: string) -> Tok {
    return Tok(s)
}

fn ck(const got: string, const want: string, code: i32) -> i32 {
    if got != want {
        println(f"case {code}: got {got:?}, want {want:?}")
        return 1
    }

    return 0
}

fn main() -> i32 {
    var r   = 0
    var big = "a text long enough to live on the heap, past any inline buffer"

    // The method shape: the pointer is read off the temporary's method.
    drops = 0
    r += ck(f"'{*make(big.copy()).get_text()}' {drops}", f"'{big}' 0", 1)
    r += ck(f"{drops}", "1", 2)

    // A static call's temporary (`TokenText::resolve(..).get_text()`).
    drops = 0
    r += ck(
        f"'{(*Tok::resolve(big.copy()).get_text())}' {drops}",
        f"'{big}' 0",
        3,
    )

    // Through a pointer the temporary hands back, then a field of it.
    drops = 0
    r += ck(f"{make(big.copy()).self_ptr()->text}|{drops}", f"{big}|0", 4)

    // Two steps of pointers below the temporary.
    drops = 0
    r += ck(
        f"{*make("xy").self_ptr()->self_ptr()->get_text()}{drops}",
        "xy0",
        5,
    )

    // A nested hole: the inner f-string keeps its own temporary.
    drops = 0
    r += ck(f"<{f"[{*make(big.copy()).get_text()}]"}>", f"<[{big}]>", 6)
    r += ck(f"{drops}", "1", 7)

    // A hole with a format spec.
    drops = 0
    r += ck(f"[{*make("abc").get_text():>6}]{drops}", "[   abc]0", 8)
    r += ck(f"{*make("q").get_text():?}", "\"q\"", 9)

    // Two temporaries in one f-string: each lives to its end.
    drops = 0
    r += ck(f"{*make("a").get_text()}{*make("b").get_text()}{drops}", "ab0", 10)
    r += ck(f"{drops}", "2", 11)

    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// The temporary gets storage of its own ahead of the statement, and the
// reference to the string is read through that storage.
// IR: ::__kairo_urf< ::fstring_hole_temp_lifetime::Tok> __k_s___kairo_arg{{[0-9]+}};
// IR: auto && __kairo_arg{{[0-9]+}} ={{.*}}__k_s___kairo_arg{{[0-9]+}}.s.v.get_text()
