// A string hole read through the pointer a call returned, by more than a
// `*`: an element of what it points to, a field below a record field. The
// temporary the call took by a `const` parameter lives to the end of the
// f-string, with or without an effect in a later argument: the bytes are
// read from the live object, and its destructor runs after every later hole
// has been read.
//
// `Tok`'s destructor counts itself and overwrites its texts, so a read of a
// destroyed temporary shows as "<dead>" and a destruction before a later
// hole shows in that hole's `{drops}`.

import std::io::*

var drops: i32 = 0
var order: i32 = 0

struct Name {
    var text: string
}

struct Pair {
    var name: Name
    var n:    i32
}

class Tok {
    pub var parts: [string; 2] = ["", ""]
    pub var pair:  Pair

    fn Tok(self, s: string) {
        self.parts[1]       = s.copy()
        self.pair.name.text = s
        self.pair.n         = 7
    }

    fn op finally(self) {
        drops += 1
        self.parts[1]       = "<dead>"
        self.pair.name.text = "<dead>"
        self.pair.n         = -1
    }
}

fn make(s: string) -> Tok {
    return Tok(s)
}

fn parts(const t: Tok) -> unsafe *const string {
    return unsafe &t.parts[0]
}

fn parts_at(const t: Tok, k: i32) -> unsafe *const string {
    return unsafe &t.parts[0]
}

fn pair(const t: Tok) -> *const Pair {
    return &t.pair
}

fn pair_at(const t: Tok, k: i32) -> *const Pair {
    return &t.pair
}

fn step() -> i32 {
    order += 1
    return 1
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

    // An element of what the pointer points to.
    drops = 0
    r += ck(f"{parts(make(big.copy()))[1]}|{drops}", f"{big}|0", 1)
    r += ck(f"{drops}", "1", 2)
    drops = 0
    r += ck(f"{parts_at(make(big.copy()), step())[1]}|{drops}", f"{big}|0", 3)
    r += ck(f"{parts_at(make("i"), step())[step()]}|{drops}", "i|1", 4)
    r += ck(f"{drops}", "2", 5)

    // A field below a record field.
    drops = 0
    r += ck(f"{pair(make(big.copy()))->name.text}|{drops}", f"{big}|0", 6)
    r += ck(f"{(*pair(make("a"))).name.text}|{drops}", "a|1", 7)
    r += ck(f"{pair_at(make("b"), step())->name.text}|{drops}", "b|2", 8)
    r += ck(f"{(*pair_at(make("c"), step())).name.text}|{drops}", "c|3", 9)
    r += ck(f"{drops}", "4", 10)

    // A number read the same way, and two temporaries in one f-string.
    r += ck(f"{(*pair_at(make("d"), step())).n}", "7", 11)
    drops = 0
    r += ck(
        f"{parts(make("e"))[1]}{pair_at(make("f"), step())->name.text}{drops}",
        "ef0",
        12,
    )

    r += ck(f"{drops}{order}", "27", 13)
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
