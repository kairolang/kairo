// An enum whose payload holds a vector, a map or a set of the enum itself
// builds and walks a tree of any depth, like a struct with a `[Self]` field.
// Every payload object counts itself alive, so each owning scope checks on
// return that the whole tree was destroyed once: none leaked, none freed
// twice (a second destroy would drive the count below zero).
// self_container_payload_run.k covers the layout build of each shape; this
// one runs the trees.

import std::io

var live: i64 = 0

class Tok {
    pub var id: i64

    pub fn Tok(self, id: i64) {
        self.id = id
        live += 1
    }

    @move pub fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = -1
    }

    pub fn op finally(self) {
        if self.id != -1 {
            live -= 1
        }
    }
}

/// A program tree read from text: `[` opens a loop, `]` closes it.
enum Op {
    Inc,
    Dec,
    Loop { body: [Op] },
    Grid { rows: [[Op]] },
    Blk { b: Block },
}

struct Block { var ops: [Op] }

fn parse(const s: string, pos: *usize) -> [Op] {
    var out: [Op] = []
    while *pos < s.size() {
        var c = s.data()[*pos]
        *pos += 1
        if c == '+' {
            out.push(Op::Inc)
        } else if c == '-' {
            out.push(Op::Dec)
        } else if c == '[' {
            out.push(Op::Loop { body: parse(s, pos) })
        } else if c == ']' {
            return out
        }
    }

    return out
}

fn run(const ops: [Op]) -> i64 {
    var n: i64 = 0
    for o in ops {
        match o {
            case .Inc {
                n += 1
            } case .Dec {
                n -= 1
            } case .Loop(const body) {
                n += 100 * run(body)
            } case .Grid(const rows) {
                for r in rows {
                    n += run(r)
                }
            } case .Blk(const b) {
                n += run(b.ops)
            }
        }
    }

    return n
}

/// One payload variant of one field beside a dataless one: its layout asks
/// for the layout of the vector's element, `Bf` itself.
enum Bf {
    Inc,
    Loop { body: [Bf] },
}

fn bf_parse(const s: string, pos: *usize) -> [Bf] {
    var out: [Bf] = []
    while *pos < s.size() {
        var c = s.data()[*pos]
        *pos += 1
        if c == '+' {
            out.push(Bf::Inc)
        } else if c == '[' {
            out.push(Bf::Loop { body: bf_parse(s, pos) })
        } else if c == ']' {
            return out
        }
    }

    return out
}

/// Each `+` counts 1 times 10 per enclosing loop.
fn bf_run(const ops: [Bf]) -> i64 {
    var n: i64 = 0
    for o in ops {
        match o {
            case .Inc {
                n += 1
            } case .Loop(const body) {
                n += 10 * bf_run(body)
            }
        }
    }

    return n
}

/// A generic tree whose leaves own a counted object.
enum <T> Tree {
    Leaf { v: T },
    Node { kids: [Tree<T>] },
}

fn total(const t: Tree<Tok>) -> i64 {
    var s: i64 = 0
    match t {
        case .Leaf(const v) {
            s = v.id
        } case .Node(const kids) {
            for k in kids {
                s += total(k)
            }
        }
    }

    return s
}

fn deep(n: i32) -> Tree<Tok> {
    if n == 0 {
        return Tree<Tok>::Leaf { v: Tok(1) }
    }

    var kids: [Tree<Tok>] = []
    kids.push(deep(n - 1))
    kids.push(Tree<Tok>::Leaf { v: Tok(2) })
    return Tree<Tok>::Node { kids: kids }
}

/// A tree through a map's values.
enum MNode {
    Leaf { t: Tok },
    Kids { m: {i32: MNode} },
}

fn msum(const n: MNode) -> i64 {
    var s: i64 = 0
    match n {
        case .Leaf(const t) {
            s = t.id
        } case .Kids(const m) {
            for (k, v) in m {
                s += msum(v)
            }
        }
    }

    return s
}

/// A tree through a set: a group of keys is itself a key.
enum Key {
    K { n: i32 },
    Group { s: {Key} },
}

extend Key impl Hash {
    pub fn hash(const self, @inout h: Hasher) {
        h.write_usize(self.w())
    }
}

extend Key {
    pub fn op ==(const self, const o: Key) -> bool {
        return self.w() == o.w()
    }

    pub fn w(const self) -> usize {
        var r: usize = 0
        match self {
            case .K(const n) {
                r = n as usize
            } case .Group(const s) {
                r = 1000
                for k in s {
                    r += k.w()
                }
            }
        }

        return r
    }
}

fn program() -> i32 {
    var q: usize = 0
    var bf       = bf_parse("+[+[+[+]]]+[]", &q)
    // `+`, three nested loops, `+`, an empty loop
    if bf.size() != 4 || bf_run(bf) != 1 + 10 + 100 + 1000 + 1 {
        return 9
    }

    var p:  usize = 0
    var ops       = parse("++[+[--]+]-", &p)
    // 2 + 100 * (1 + 100 * -2 + 1) - 1
    if run(ops) != -19799 {
        return 10
    }

    var rows: [[Op]] = [[Op::Inc], [Op::Inc, Op::Inc]]
    ops.push(Op::Grid { rows: rows })
    ops.push(Op::Blk { b: Block { ops: [Op::Inc, Op::Inc, Op::Inc, Op::Inc] } })
    if run(ops) != -19792 {
        return 11
    }

    var last? = ops.pop()
    if !last? {
        return 12
    }

    var one: [Op] = [last]
    if run(one) != 4 || run(ops) != -19796 {
        return 13
    }

    return 0
}

fn trees() -> i32 {
    var t = deep(50)
    if total(t) != 101 || live != 51 {
        return 20
    }

    var o: Tree<Tok>? = null
    o = deep(3)
    if live != 55 {
        return 21
    }

    // Reassigning destroys the old tree, every level of it.
    t = Tree<Tok>::Leaf { v: Tok(9) }
    if live != 5 {
        return 22
    }

    o = null
    if live != 1 {
        return 23
    }

    var v: [Tree<Tok>] = []
    v.push(deep(2))
    var x? = v.pop()
    if !x? || total(x) != 5 || live != 4 {
        return 24
    }

    return 0
}

fn maps() -> i32 {
    var inner: {i32: MNode} = {}
    inner[1] = MNode::Leaf { t: Tok(5) }
    inner[2] = MNode::Leaf { t: Tok(7) }
    var outer: {i32: MNode} = {}
    outer[0] = MNode::Kids { m: inner }
    outer[3] = MNode::Leaf { t: Tok(11) }
    var root = MNode::Kids { m: outer }
    if msum(root) != 23 || live != 3 {
        return 30
    }

    return 0
}

/// The same shape owning counted objects: a cell holds a `Tok` and a nested
/// `Nest`, so the tree is destroyed through the vector at every level.
enum Nest {
    End,
    More { cells: [Cell] },
}

struct Cell {
    var t:   Tok
    var sub: Nest

    pub fn Cell(self, t: Tok, sub: Nest) {
        self.t   = t
        self.sub = sub
    }
}

fn nest(n: i64) -> Nest {
    if n == 0 {
        return Nest::End
    }

    var cells: [Cell] = []
    cells.push(Cell(Tok(n), nest(n - 1)))
    cells.push(Cell(Tok(100), Nest::End))
    return Nest::More { cells: cells }
}

fn nsum(const n: Nest) -> i64 {
    var s: i64 = 0
    match n {
        case .End { }
        case .More(const cells) {
            for c in cells {
                s += c.t.id + nsum(c.sub)
            }
        }
    }

    return s
}

fn nests() -> i32 {
    var n = nest(30)
    // 1 + 2 + ... + 30, plus 100 per level
    if nsum(n) != 465 + 3000 || live != 60 {
        return 50
    }

    n = Nest::End
    if live != 0 {
        return 51
    }

    return 0
}

fn sets() -> i32 {
    var inner: {Key} = {}
    inner.insert(Key::K { n: 1 })
    var outer: {Key} = {}
    outer.insert(Key::Group { s: inner })
    outer.insert(Key::K { n: 2 })
    var g = Key::Group { s: outer }
    // 1000 + (1000 + 1) + 2
    if g.w() != 2003 {
        return 40
    }

    return 0
}

fn main() -> i32 {
    var r = program()
    if r == 0 {
        r = trees()
    }

    if r == 0 && live != 0 {
        r = 25
    }

    if r == 0 {
        r = maps()
    }

    if r == 0 && live != 0 {
        r = 31
    }

    if r == 0 {
        r = sets()
    }

    if r == 0 {
        r = nests()
    }

    if r == 0 && live != 0 {
        r = 52
    }

    io::println(f"r {r} live {live}")
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: r 0 live 0
