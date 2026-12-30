/// --- The Kairo Project --------------------------------- ABI/Mangle.k --- ///
///
/// The text of a symbol tree: a name, or the stamp a declaration carries.
///
/// A path or a type that was written before is written as a backreference
/// when that is shorter. The tree can be exponentially larger than its text,
/// so nothing here walks a subtree twice: what a repeat needs to know is
/// recorded when a subtree is first complete, and every walk keeps its own
/// stack.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import ABI::Ident::{
    base62,
    identifier,
}
import ABI::Sha256::Sha256
import ABI::Tree::{
    HoleKind,
    Kind,
    NONE,
    Node,
    Refusal,
    Tree,
    Unencodable,
    stop,
}

/// A name over one of these takes its hashed form. They are part of the
/// canonical form: two compilers with other limits give one declaration two
/// names.
pub eval MAX_BYTES: u64 = 4096  // without the suffix of a backend
pub eval MAX_STEPS: u64 = 65536 // of a reader, every backreference followed
pub eval MAX_DEPTH: u64 = 256   // levels a reader has open at once

/// The places one expression may have, a shared operand counted each time it
/// stands. Above it there is no name: the text of a few nodes would double
/// with each level.
pub eval MAX_PLACES: u64 = 65536

/// A counter stops here, far above every limit.
priv eval COUNT_CAP: u64 = u32::MAX

/// A text and what it costs.
pub struct Written {
    pub var text:   string ///< the name in full, whatever its length
    pub var steps:  u64 ///< paths, types, constants, expressions, packs and identifiers a reader enters
    pub var depth:  u64 ///< how many of them are open at once, identifiers aside
    pub var visits: u64 ///< subtrees this encoder entered, sorting included
}

/// The symbol name of a path or a special. `version` 0 is not written.
pub fn encode(const tree: Tree, top: Node, version: u32 = 0) panic(Unencodable) -> string {
    need_symbol(tree, top)
    var prefix = prefix_of(version)
    var e      = Encoder(false)
    var n      = e.take(tree, top, false)
    var out    = Sink(tree.kind(top) != .Hashed)
    e.write(n, prefix, &out)
    if tree.kind(top) == .Hashed || !e.is_over(out) {
        return out.kept.copy()
    }

    var digits = out.digest()
    var first? = e.first_declaration(n)
    if first != null {
        var again = Encoder(false)
        var hint  = again.take(e.tree, first, true)
        if again.is_readable {
            var body = Sink(true)
            again.write(again.tree.hashed(digits, hint), prefix, &body)
            if !again.is_over(body) {
                return body.kept.copy()
            }
        }
    }

    return f"{prefix}Dz{digits}C0"
}

/// The text a declaration of the generated code carries: a path or a type with
/// no prefix, holes allowed. No limit applies.
pub fn stamp(const tree: Tree, top: Node) panic(Unencodable) -> string {
    if tree.is_foreign_parent(top) || (!tree.is_path(top) && !tree.is_type(top)) {
        stop(f"stamp: node {top.index} is neither a path nor a type")
    }

    var e   = Encoder(true)
    var out = Sink(false)
    e.write(e.take(tree, top, false), "", &out)
    return out.kept.copy()
}

/// The name `encode` starts from, before any limit, and what it costs.
pub fn measure(const tree: Tree, top: Node, version: u32 = 0) panic(Unencodable) -> Written {
    need_symbol(tree, top)
    var e   = Encoder(false)
    var out = Sink(false)
    e.write(e.take(tree, top, false), prefix_of(version), &out)
    return Written { text: out.kept.copy(), steps: e.steps, depth: e.depth, visits: e.visits }
}

priv fn prefix_of(version: u32) -> string {
    if version == 0 {
        return "_K"
    }

    return f"_K{version}"
}

priv fn need_symbol(const tree: Tree, top: Node) {
    match tree.kind(top) {
        case .Root, .Nested, .Extension, .ImplExtension, .Conformance, .Instance { }
        case .TypeSpecial,  .PathSpecial, .Construction, .Temporary, .Thunk, .Hashed,
             .NamedSpecial { }
        case .Refused { }
        default {
            stop(f"encode: node {top.index} is neither a path nor a special")
        }
    }

    if tree.is_foreign_parent(top) {
        stop(f"encode: node {top.index} is a C++ function, a parent only")
    }
}

/// Whether operand `i` of a node of this kind is an expression.
priv fn is_expression_place(kind: Kind, i: u32) -> bool {
    match kind {
        case .Computed, .Operator, .Field {
            return true
        }
        case .Call { return i > 0 }
        case .Cast { return i == 1 }
        default    { return false }
    }
}

/// The text written so far. A bounded one keeps no more than a name may have
/// and hashes the rest.
priv class Sink {
    pub var  kept:    string
    pub var  total:   u64
    priv var hash:    Sha256
    priv var bounded: bool

    pub fn Sink(self, bounded: bool) {
        self.total   = 0
        self.bounded = bounded
    }

    pub fn put(self, const text: string) {
        self.kept.push_string(text)
        self.total += text.size() as u64
        if self.bounded && self.total > MAX_BYTES {
            self.hash.update(self.kept)
            self.kept.clear()
        }
    }

    /// The first 128 bits of the hash of everything written, in hex.
    pub fn digest(self) -> string {
        self.hash.update(self.kept)
        var d           = self.hash.finish()
        var out: string
        for var i: usize = 0; i < 16; ++i {
            out.push_string(f"{d.bytes[i]:02x}")
        }

        return out
    }
}

/// A piece of text to write, or a subtree to enter.
priv enum Piece derives u8 {
    Letter = 0, ///< one byte
    Number,     ///< a base-62 number
    Digits,     ///< the text of a node, as it stands
    Identifier, ///< the identifier of a node
    Path,
    Type,
    Const,
    Expression,
    Argument,
    Pack,
    Leave, ///< the subtree entered last is complete
}

priv struct Item {
    var piece: Piece
    var value: u64   ///< the byte, the number or the id of the node
}

/// A subtree being written.
priv struct Open {
    var node:   u32
    var record: bool
    var start:  u64
    var later:  u64  ///< what its text costs at any later place
    var steps:  u64
    var depth:  u64
}

/// What a repeat needs of a path or type written before.
priv struct Record {
    var offset: u64
    var later:  u64
    var steps:  u64
    var depth:  u64
}

/// One side of a comparison: the text it stands in and what follows.
priv class Side {
    pub var items: [Item]
    pub var text:  string
    pub var at:    usize

    pub fn Side(self, argument: Node) {
        self.at = 0
        self.items.push(Item { piece: .Argument, value: argument.index })
    }

    pub fn is_dry(const self) -> bool {
        return self.at == self.text.size()
    }
}

/// Writes one tree. It works on its own copy, in which every set has its one
/// order, so equal texts are one node there too.
priv class Encoder {
    pub var  tree:        Tree
    pub var  steps:       u64
    pub var  depth:       u64
    pub var  visits:      u64
    pub var  is_readable: bool     ///< no expression of the copy lost its form to `bare`
    priv var identifiers: [string] // of every node of the copy, empty for one with none
    priv var places:      [u64]    // of every node of the copy, see `_places`
    priv var holes:       bool

    pub fn Encoder(self, holes: bool) {
        self.steps       = 0
        self.depth       = 0
        self.visits      = 0
        self.is_readable = true
        self.holes       = holes
    }

    pub fn is_over(const self, const out: Sink) -> bool {
        return out.total > MAX_BYTES || self.steps > MAX_STEPS || self.depth > MAX_DEPTH
    }

    /// Copies what `top` reaches, operands first, with the sets in order. With
    /// `bare` an instance becomes the path it instantiates, which in an
    /// expression can be an extension: the grammar reads no such text.
    pub fn take(self, const from: Tree, top: Node, bare: bool) panic(Unencodable) -> Node {
        var done: {u32: Node}
        var work: [Item]      = [Item { piece: .Path, value: top.index }]
        while true {
            var item? = work.pop()
            if item == null {
                break
            }

            var n = Node { index: item.value as u32 }
            if n.index in done {
                continue
            }

            var *e = from.entry(n)
            if item.piece != .Leave {
                self.visits += 1
                work.push(Item { piece: .Leave, value: item.value })
                var count = if (bare && e->kind == .Instance) => (1 as u32) else => e->count
                for var i: u32 = 0; i < count; ++i {
                    work.push(
                        Item { piece: .Path, value: from.operand(n, i).index },
                    )
                }

                continue
            }

            if bare && e->kind == .Instance {
                done[n.index] = done[from.operand(n, 0).index]
                continue
            }

            var operands: [Node]
            for var i: u32 = 0; i < e->count; ++i {
                var operand = done[from.operand(n, i).index]
                operands.push(operand)
                if is_expression_place(e->kind, i)
                    && self.tree.is_path(operand)
                    && self.tree.kind(operand) != .Nested
                    && self.tree.kind(operand) != .Instance {
                    self.is_readable = false
                }
            }

            var sets_from: usize = operands.size()
            match e->kind {
                case .Refused {
                    panic Unencodable { why: refusal_of(e->letter) }
                } case .Hole {
                    if !self.holes {
                        stop(f"encode: a hole of level {e->number} in a symbol")
                    }
                } case .Qualifier {
                    operands = self._ordered(e->letter, operands)
                }
                case .Signature     { sets_from = 1 + e->number as usize }
                case .Extension     { sets_from = 2 }
                case .ImplExtension { sets_from = 3 }
                default             { }
            }

            self._order_letters(&operands, sets_from)
            done[n.index] = self._add(
                e->kind,
                e->letter,
                e->number,
                *from.text(n),
                operands,
            )
        }

        return done[top.index]
    }

    /// Writes the tree of `top` after `prefix`, which no offset counts.
    pub fn write(self, top: Node, const prefix: string, @inout out: Sink) {
        var records: [Record] = [Record]::filled(
            self.tree.size() as usize,
            Record { offset: u64::MAX, later: 0, steps: 0, depth: 0 },
        )

        var work: [Item]
        var open: [Open] = [
            Open { node: NONE, record: false, start: 0, later: 0, steps: 0, depth: 0 },
        ]

        out.put(prefix)
        self._expand_top(top, &work)
        while true {
            var next? = work.pop()
            if next == null {
                break
            }

            var item: Item = next
            var last       = open.size() - 1
            match item.piece {
                case .Letter, .Number, .Digits, .Identifier {
                    var text = self._text(item)
                    out.put(text)
                    open[last].later += text.size() as u64
                    if item.piece == .Identifier {
                        open[last].steps = capped(open[last].steps + 1)
                    }
                }
                case .Argument { self._expand(item, &work) }
                case .Leave {
                    var done = open[last]
                    open.truncate(last)
                    last -= 1
                    var cost = done.later
                    if done.record {
                        var *r = &records[done.node as usize]
                        if r->offset == u64::MAX {
                            r->offset = done.start
                            r->later  = done.later
                            r->steps  = done.steps
                            r->depth  = done.depth + 1
                        }

                        cost = lesser(cost, 1 + base62(r->offset).size() as u64)
                    }

                    open[last].later += cost
                    open[last].steps = capped(open[last].steps + done.steps)
                    open[last].depth = greater(open[last].depth, done.depth + 1)
                } case .Path, .Type, .Const, .Expression, .Pack {
                    self.visits += 1
                    var n = Node { index: item.value as u32 }
                    var record = item.piece == .Path
                        || (item.piece == .Type
                            && !self.tree.is_path(n)
                            && self.tree.kind(n) != .Basic)
                    var r = records[n.index as usize]
                    if record && r.offset != u64::MAX {
                        var reference = "B" + base62(r.offset)
                        if reference.size() as u64 < r.later {
                            out.put(reference)
                            open[last].later += reference.size() as u64
                            open[last].steps = capped(
                                open[last].steps + 1 + r.steps,
                            )

                            open[last].depth = greater(
                                open[last].depth,
                                1 + r.depth,
                            )

                            continue
                        }
                    }

                    open.push(
                        Open {
                            node:   n.index,
                            record: record,
                            start:  out.total - prefix.size() as u64,
                            later:  0,
                            steps:  1,
                            depth:  0,
                        },
                    )

                    work.push(Item { piece: .Leave, value: item.value })
                    self._expand(item, &work)
                }
            }
        }

        self.steps = open[0].steps
        self.depth = open[0].depth
    }

    /// The first path in text order that is not an instance.
    pub fn first_declaration(self, top: Node) -> Node? {
        var seen: {u64}
        var work: [Item]
        self._expand_top(top, &work)
        while true {
            var next? = work.pop()
            if next == null {
                return null
            }

            var item: Item = next
            match item.piece {
                case .Letter, .Number, .Digits, .Identifier, .Leave {
                    continue
                }
                case .Argument { }
                case .Path, .Type, .Const, .Expression, .Pack {
                    var key = (item.piece as u8 as u64) << 32 | item.value
                    if key in seen {
                        continue
                    }

                    seen.insert(key)
                    self.visits += 1
                }
            }

            var n = Node { index: item.value as u32 }
            if item.piece == .Path && self.tree.kind(n) != .Instance {
                return n
            }

            self._expand(item, &work)
        }
    }

    priv fn _add(self,
                 kind:           Kind,
                 letter:         char,
                 number:         u64,
                 const text:     string,
                 const operands: [Node]) panic(Unencodable) -> Node {
        var n = self.tree.intern(kind, letter, number, text, operands)
        if (n.index as usize) < self.identifiers.size() {
            return n
        }

        match kind {
            case .Root,         .Nested, .Named, .Parametric, .Foreign, .Operator, .Query, .Field,
                 .NamedSpecial {
                var dis:   u64 = if (kind == .Root || kind == .Nested) => number else => 0
                var coded?     = identifier(text, dis)
                if coded == null {
                    if kind == .Foreign || (kind == .Nested && letter == 'x') {
                        panic Unencodable { why: .ForeignBytes }
                    }

                    panic Unencodable { why: .PathBytes }
                }

                self.identifiers.push(coded.copy())
            }
            default { self.identifiers.push("") }
        }

        self.places.push(self._places(kind, operands))
        return n
    }

    /// The places of an expression, and of a list with a computed element: the
    /// node and what stands in it. 0 for anything else, an evaluated value
    /// included, which is as large as its data. A count stops just past the
    /// limit, and a node over it stands only inside another such node or an
    /// `&&` of a clause that is split into its conjuncts.
    priv fn _places(const self, kind: Kind, const operands: [Node]) panic(Unencodable) -> u64 {
        var count: u64 = 0
        for var i: u32 = 0; i < operands.size() as u32; ++i {
            var n = operands[i as usize]
            if is_expression_place(kind, i) {
                count += greater(self.places[n.index as usize], 1)
            } else if kind == .Aggregate {
                count += self.places[n.index as usize]
            } else {
                self._bounded(n)
            }
        }

        if count != 0 && kind != .Computed {
            count += 1
        }

        return lesser(count, MAX_PLACES + 1)
    }

    priv fn _bounded(const self, n: Node) panic(Unencodable) {
        if self.places[n.index as usize] > MAX_PLACES {
            panic Unencodable { why: .Expression }
        }
    }

    /// The qualifiers of `operands` from `start` on, by letter.
    priv fn _order_letters(const self, @inout operands: [Node], start: usize) {
        for var i = start; i < operands.size(); ++i {
            for var j = i; j > start; --j {
                var a = operands[j - 1]
                var b = operands[j]
                if self.tree.entry(a)->letter <= self.tree.entry(b)->letter {
                    break
                }

                operands[j - 1] = b
                operands[j]     = a
            }
        }
    }

    /// The members of a qualifier in their one order, each once. The panic set
    /// and the conjuncts go by their text without backreferences, the contract
    /// names by their bytes. Other letters keep what they have.
    priv fn _ordered(self, letter: char, const members: [Node]) panic(Unencodable) -> [Node] {
        if letter != 'c' && letter != 'p' && letter != 'r' {
            return members.copy()
        }

        var out:  [Node]
        var seen: {u32}
        var work: [Node] = members.copy()
        while true {
            var next? = work.pop()
            if next == null {
                if out.is_empty() {
                    stop(
                        f"encode: a '{letter}' qualifier whose members are empty",
                    )
                }

                return out
            }

            var n: Node = next
            if n.index in seen {
                continue
            }

            seen.insert(n.index)
            if letter == 'r' && self.tree.kind(n) == .Computed {
                var both = self.tree.operand(n, 0)
                if self.tree.kind(both) == .Operator && *self.tree.text(both) == "land" {
                    for var i: u32 = 0; i < self.tree.entry(both)->count; ++i {
                        work.push(
                            self._add(
                                .Computed,
                                0,
                                0,
                                "",
                                [self.tree.operand(both, i)],
                            ),
                        )
                    }

                    continue
                }
            }

            self._bounded(n) // the sort walks the text of a member
            var low:  usize = 0
            var high: usize = out.size()
            while low < high {
                var middle = (low + high) / 2
                var before = if (letter == 'c') => (*self.tree.text(n) < *self.tree.text(
                                 out[middle],
                             ))
                             else => self._precedes(n, out[middle])
                if before {
                    high = middle
                } else {
                    low = middle + 1
                }
            }

            out.insert(low, n)
        }
    }

    /// Whether the text of argument `a` without backreferences is less than that
    /// of `b`, as bytes. Neither is written: both trees are walked together and
    /// a node on both sides is passed whole, so only the way down to the first
    /// byte that differs costs anything.
    priv fn _precedes(self, a: Node, b: Node) -> bool {
        var x = Side(a)
        var y = Side(b)
        while true {
            if x.is_dry() && y.is_dry() {
                var p? = x.items.pop()
                var q? = y.items.pop()
                if p == null || q == null {
                    return p == null && q != null
                }

                if p.piece == q.piece && p.value == q.value {
                    continue
                }

                self._advance(&x, p)
                self._advance(&y, q)
                continue
            }

            if x.is_dry() {
                var p? = x.items.pop()
                if p == null {
                    return true
                }

                self._advance(&x, p)
                continue
            }

            if y.is_dry() {
                var q? = y.items.pop()
                if q == null {
                    return false
                }

                self._advance(&y, q)
                continue
            }

            var c = x.text.data()[x.at]
            var d = y.text.data()[y.at]
            if c != d {
                return c < d
            }

            x.at += 1
            y.at += 1
        }
    }

    priv fn _advance(self, @inout side: Side, item: Item) {
        match item.piece {
            case .Letter, .Number, .Digits, .Identifier, .Leave {
                side.text = self._text(item)
                side.at   = 0
            } case .Path, .Type, .Const, .Expression, .Argument, .Pack {
                self.visits += 1
                self._expand(item, &side.items)
            }
        }
    }

    priv fn _text(const self, item: Item) -> string {
        match item.piece {
            case .Letter {
                var out: string
                out.push(item.value as u8)
                return out
            }
            case .Number { return base62(item.value) }
            case .Digits {
                return self.tree.text(Node { index: item.value as u32 })->copy()
            } case .Identifier {
                return self.identifiers[item.value as usize].copy()
            } case .Path, .Type, .Const, .Expression, .Argument, .Pack, .Leave {
                return ""
            }
        }
    }

    // --- the productions: each pushes what it is made of, the first on top ---

    priv fn _expand_top(const self, top: Node, @inout work: [Item]) {
        var *t    = &self.tree
        var *e    = t->entry(top)
        var start = work.size()
        match e->kind {
            case .TypeSpecial {
                letters(&work, 'D', e->letter)
                self._child(&work, .Type, t->operand(top, 0))
            } case .PathSpecial {
                letters(&work, 'D', e->letter)
                self._child(&work, .Path, t->operand(top, 0))
            } case .Construction {
                letters(&work, 'D', 'c')
                self._child(&work, .Type, t->operand(top, 0))
                self._child(&work, .Type, t->operand(top, 1))
                work.push(Item { piece: .Number, value: e->number })
            } case .Temporary {
                letters(&work, 'D', 'r')
                work.push(Item { piece: .Number, value: e->number })
                self._child(&work, .Path, t->operand(top, 0))
            } case .Thunk {
                letters(&work, 'D', e->letter)
                for var i: u32 = 0; i + 1 < e->count; ++i {
                    self._child(&work, .Digits, t->operand(top, i))
                }

                var target = t->operand(top, e->count - 1)
                if t->kind(target) == .PathSpecial {
                    letters(&work, 'D', t->entry(target)->letter)
                    target = t->operand(target, 0)
                }

                self._child(&work, .Path, target)
            } case .Hashed {
                letters(&work, 'D', 'z')
                self._child(&work, .Digits, top)
                self._child(&work, .Path, t->operand(top, 0))
            } case .NamedSpecial {
                letters(&work, 'D', 'x')
                self._child(&work, .Identifier, top)
                self._list(.Argument, top, 0, &work)
            } default {
                self._child(
                    &work,
                    if (t->is_path(top)) => Piece::Path else => Piece::Type,
                    top,
                )
            }
        }

        reverse(&work, start)
    }

    priv fn _expand(const self, item: Item, @inout work: [Item]) {
        var *t    = &self.tree
        var n     = Node { index: item.value as u32 }
        var *e    = t->entry(n)
        var start = work.size()
        match e->kind {
            // a path where a type or an expression stands is one step around it
            case .Root, .Nested, .Extension, .ImplExtension, .Conformance, .Instance {
                if item.piece == .Path {
                    self._path(n, &work)
                } else if item.piece == .Argument {
                    self._child(&work, .Type, n)
                } else {
                    self._child(&work, .Path, n)
                }
            } case .Scalar, .Aggregate {
                if item.piece == .Const {
                    self._value(n, &work)
                } else if item.piece == .Argument {
                    letter(&work, 'K')
                    self._child(&work, .Const, n)
                } else {
                    letter(&work, 'K')
                    self._value(n, &work)
                }
            } case .Computed {
                if item.piece == .Argument {
                    letter(&work, 'K')
                    self._child(&work, .Const, n)
                } else {
                    letter(&work, 'X')
                    self._child(&work, .Expression, t->operand(n, 0))
                }
            } case .Pack {
                if item.piece == .Argument {
                    self._child(&work, .Pack, n)
                } else {
                    letter(&work, 'J')
                    self._list(.Argument, n, 0, &work)
                }
            } case .Generic {
                if item.piece == .Argument {
                    self._child(&work, .Type, n)
                } else {
                    letter(&work, 'p')
                    work.push(Item { piece: .Number, value: e->number })
                }
            } case .Call, .Operator, .Cast, .Query, .Field, .Implements, .Derives {
                self._expression(n, &work)
            } default {
                if item.piece == .Argument {
                    self._child(&work, .Type, n)
                } else {
                    self._type(n, &work)
                }
            }
        }

        reverse(&work, start)
    }

    priv fn _path(const self, n: Node, @inout work: [Item]) {
        var *t = &self.tree
        var *e = t->entry(n)
        match e->kind {
            case .Root {
                letter(&work, 'C')
                self._child(&work, .Identifier, n)
            } case .Nested {
                letters(&work, 'N', e->letter)
                self._child(&work, .Path, t->operand(n, 0))
                self._child(&work, .Identifier, n)
                if e->count == 2 {
                    self._signature(t->operand(n, 1), &work)
                }
            } case .Extension {
                letter(&work, 'M')
                self._child(&work, .Path, t->operand(n, 0))
                self._qualifiers(n, 2, &work)
                self._child(&work, .Type, t->operand(n, 1))
            } case .ImplExtension {
                letter(&work, 'X')
                self._child(&work, .Path, t->operand(n, 0))
                self._qualifiers(n, 3, &work)
                self._child(&work, .Type, t->operand(n, 1))
                self._child(&work, .Path, t->operand(n, 2))
            } case .Conformance {
                letter(&work, 'Y')
                self._child(&work, .Type, t->operand(n, 0))
                self._child(&work, .Path, t->operand(n, 1))
            } default {
                letter(&work, 'I')
                self._child(&work, .Path, t->operand(n, 0))
                self._list(.Argument, n, 1, &work)
            }
        }
    }

    priv fn _type(const self, n: Node, @inout work: [Item]) {
        var *t = &self.tree
        var *e = t->entry(n)
        match e->kind {
            case .Basic { letter(&work, e->letter) }
            case .Unary {
                letter(&work, e->letter)
                self._child(&work, .Type, t->operand(n, 0))
            } case .Named {
                letter(&work, 'w')
                self._child(&work, .Identifier, n)
            } case .Foreign {
                letter(&work, 'G')
                self._child(&work, .Identifier, n)
            } case .Array {
                letter(&work, 'A')
                self._child(&work, .Type, t->operand(n, 0))
                if e->count == 2 {
                    self._child(&work, .Const, t->operand(n, 1))
                }
            } case .Map {
                letter(&work, 'W')
                self._child(&work, .Type, t->operand(n, 0))
                if e->count == 2 {
                    self._child(&work, .Type, t->operand(n, 1))
                }
            } case .Parametric {
                letter(&work, 'H')
                self._child(&work, .Identifier, n)
                self._list(.Argument, n, 0, &work)
            } case .Tuple {
                letter(&work, 'T')
                self._list(.Type, n, 0, &work)
            } default {
                letter(&work, e->letter)
                self._signature(t->operand(n, 0), &work)
            }
        }
    }

    priv fn _expression(const self, n: Node, @inout work: [Item]) {
        var *t = &self.tree
        match t->kind(n) {
            case .Call {
                letter(&work, 'c')
                self._child(&work, .Path, t->operand(n, 0))
                self._list(.Expression, n, 1, &work)
            } case .Operator {
                letter(&work, 'o')
                self._child(&work, .Identifier, n)
                self._list(.Expression, n, 0, &work)
            } case .Cast {
                letter(&work, 'a')
                self._child(&work, .Type, t->operand(n, 0))
                self._child(&work, .Expression, t->operand(n, 1))
            } case .Query {
                letter(&work, 'q')
                self._child(&work, .Identifier, n)
                self._child(&work, .Type, t->operand(n, 0))
            } case .Field {
                letter(&work, 'm')
                self._child(&work, .Expression, t->operand(n, 0))
                self._child(&work, .Identifier, n)
            } case .Implements {
                letter(&work, 'i')
                self._child(&work, .Type, t->operand(n, 0))
                self._child(&work, .Path, t->operand(n, 1))
            } default {
                letter(&work, 'd')
                self._child(&work, .Type, t->operand(n, 0))
                self._child(&work, .Type, t->operand(n, 1))
            }
        }
    }

    priv fn _value(const self, n: Node, @inout work: [Item]) {
        self._child(&work, .Type, self.tree.operand(n, 0))
        if self.tree.kind(n) == .Aggregate {
            letter(&work, 'T')
            self._list(.Const, n, 1, &work)
            return
        }

        if self.tree.entry(n)->number != 0 {
            letter(&work, 'n')
        }

        self._child(&work, .Digits, n)
        letter(&work, '_')
    }

    priv fn _signature(const self, n: Node, @inout work: [Item]) {
        if self.tree.kind(n) == .Hole {
            self._child(&work, .Type, n)
            return
        }

        var *e = self.tree.entry(n)
        if e->letter != 0 {
            letter(&work, e->letter)
        }

        var parameters = e->number as u32
        for var i: u32 = 1; i <= parameters; ++i {
            var parameter = self.tree.operand(n, i)
            if self.tree.entry(parameter)->number != 0 {
                letter(&work, 'J')
            }

            if self.tree.entry(parameter)->letter != 0 {
                letter(&work, self.tree.entry(parameter)->letter)
            }

            self._child(&work, .Type, self.tree.operand(parameter, 0))
        }

        letter(&work, 'E')
        self._qualifiers(n, 1 + parameters, &work)
        self._child(&work, .Type, self.tree.operand(n, 0))
    }

    /// The operands of `n` from `start` on, all qualifiers.
    priv fn _qualifiers(const self, n: Node, start: u32, @inout work: [Item]) {
        var count = self.tree.entry(n)->count
        if start == count {
            return
        }

        letter(&work, 'D')
        for var i = start; i < count; ++i {
            var qualifier = self.tree.operand(n, i)
            letter(&work, self.tree.entry(qualifier)->letter)
            self._list(.Argument, qualifier, 0, &work)
        }

        letter(&work, 'E')
    }

    /// The operands of `n` from `start` on, and "E".
    priv fn _list(const self, piece: Piece, n: Node, start: u32, @inout work: [Item]) {
        for var i = start; i < self.tree.entry(n)->count; ++i {
            self._child(&work, piece, self.tree.operand(n, i))
        }

        letter(&work, 'E')
    }

    priv fn _child(const self, @inout work: [Item], piece: Piece, n: Node) {
        if self.tree.kind(n) == .Hole { // text where it stands, never a subtree
            letter(&work, 'Z')
            work.push(
                Item { piece: .Number, value: self.tree.entry(n)->number },
            )

            return
        }

        work.push(Item { piece: piece, value: n.index })
    }
}

priv fn letter(@inout work: [Item], c: char) {
    work.push(Item { piece: .Letter, value: c })
}

priv fn letters(@inout work: [Item], a: char, b: char) {
    letter(&work, a)
    letter(&work, b)
}

/// The items from `start` on, last first: a production pushes its pieces in
/// the order written and the walk pops them.
priv fn reverse(@inout work: [Item], start: usize) {
    var low  = start
    var high = work.size()
    while low + 1 < high {
        high -= 1
        var item = work[low]
        work[low]  = work[high]
        work[high] = item
        low += 1
    }
}

priv fn refusal_of(letter: char) -> Refusal {
    return (letter as u8) as Refusal
}

priv fn capped(n: u64) -> u64 {
    return lesser(n, COUNT_CAP)
}

priv fn lesser(a: u64, b: u64) -> u64 {
    return if (a < b) => a else => b
}

priv fn greater(a: u64, b: u64) -> u64 {
    return if (a > b) => a else => b
}
