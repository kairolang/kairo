// A string hole read through a pointer a call returned (`*view(make())`)
// keeps the temporaries the call took by a `const` parameter alive to the
// end of the f-string: the bytes are read from the live object, and its
// destructor runs after every later hole has been read.
//
// `Tok`'s destructor counts itself and overwrites its text, so a read of a
// destroyed temporary shows as "<dead>" and a destruction before a later
// hole shows in that hole's `{drops}`. A moved-from one is empty and counts
// nothing.

import std::io::*

var drops: i32 = 0

class Tok {
    pub var text: string

    fn Tok(self, s: string) {
        self.text = s
    }

    fn get_text(const self) -> unsafe *const string {
        return unsafe &self.text
    }

    fn op finally(self) {
        if self.text.size() == 0 {
            return
        }

        drops += 1
        self.text = "<dead>"
    }
}

// The first f-string of the file, so the first two locals it makes are the
// first of two kinds: the temporary and the hole's own.
fn first_of_file() -> string {
    return f"{*make("bare").get_text()}"
}

fn make(s: string) -> Tok {
    return Tok(s)
}

fn view(const t: Tok) -> unsafe *const string {
    return t.get_text()
}

fn view_at(const t: Tok, i: i32) -> unsafe *const string {
    return t.get_text()
}

fn view_after(i: i32, const t: Tok) -> unsafe *const string {
    return t.get_text()
}

fn pick(const a: Tok, const b: Tok, second: bool) -> unsafe *const string {
    return if second => b.get_text() else => a.get_text()
}

var order: i32 = 0

fn step(want: i32) -> i32 {
    if order == want {
        order += 1
    }

    return order
}

fn <T> show(x: T) -> string {
    return f"<{*view(make("generic"))}:{x}>"
}

fn ck(const got: string, const want: string, code: i32) -> i32 {
    if got != want {
        println(f"case {code}: got {got:?}, want {want:?}")
        return 1
    }

    return 0
}

fn main() -> i32 {
    var r   = ck(first_of_file(), "bare", 1)
    var big = "a text long enough to live on the heap, past any inline buffer"

    drops = 0
    r += ck(f"'{*view(make(big.copy()))}' {drops}", f"'{big}' 0", 2)
    r += ck(f"{drops}", "1", 3)

    // Another argument beside it, before it or after it, with an effect.
    drops = 0
    r += ck(f"{*view_at(make("at"), 0)}{drops}", "at0", 4)
    r += ck(f"{*view_at(make("run"), step(0))}", "run", 5)
    r += ck(f"{*view_after(step(1), make("after"))}", "after", 6)
    r += ck(f"{order}", "2", 7)

    // Two temporaries of one call, and one temporary per hole.
    drops = 0
    r += ck(f"{*pick(make("a"), make("b"), true)}{drops}", "b0", 8)
    r += ck(f"{drops}", "2", 9)
    drops = 0
    r += ck(f"{*view(make("x"))}{*view(make("y"))}{drops}", "xy0", 10)

    // A method's temporary and an argument's, a format spec, a generic body.
    drops = 0
    r += ck(f"{*make("m").get_text()}{*view(make("v")):>3}{drops}", "m  v0", 11)
    r += ck(show(7), "<generic:7>", 12)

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
