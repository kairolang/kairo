/// --- The Kairo Project ----------------------------------- ABI/Tree.k --- ///
///
/// The tree a Kairo symbol name is written from, one builder for each
/// production of the grammar. Equal subtrees are one node, so two trees are
/// equal exactly when their node ids are.
///
/// A builder stops the program on a tree no source can cause: that is a
/// defect of the code that called it. What source can cause and no name can
/// hold is a node of its own (`refused`), and the encoder raises it as
/// `Unencodable`.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The parts of the calling convention that are Kairo's own.
pub enum Level derives u8 {
    Platform = 0, ///< the platform's C++ convention
    Aggregates,   ///< plain aggregates in registers
    PanicTag,     ///< the panic tag and a context as well
}

/// What the hole of a stamp stands for.
pub enum HoleKind derives u8 {
    Arguments = 0, ///< every argument of an instance or of a named type
    Operands,      ///< every operand of a type tag
    Signature,     ///< the signature of a function value
}

/// Why a declaration has no name.
pub enum Refusal derives u8 {
    Expression = 0,    ///< an expression with no encoding
    PanicUnknown,      ///< a panic set nobody can know
    ForeignBytes,      ///< the encoding of a C++ type holds bytes no name can
    ForeignLossy,      ///< the encoding of a C++ type is also another type's
    ForeignConvention, ///< a C or C++ calling convention with no name
    PathBytes,         ///< a name holds a control character or is not UTF-8
}

/// Raised for a tree the rules refuse, a compile error at the declaration.
pub struct Unencodable {
    pub var why: Refusal
}

/// The production a node was built by.
pub enum Kind derives u8 {
    // paths
    Root = 0,
    Nested,
    Extension,
    ImplExtension,
    Conformance,
    Instance,
    // types
    Basic,
    Named,
    Generic, ///< also an expression
    Unary,
    Array,
    Map,
    Parametric,
    Tuple,
    Function,
    Foreign,
    // constants
    Scalar,
    Aggregate,
    Computed,
    // the argument of a pack parameter
    Pack,
    // expressions
    Call,
    Operator,
    Cast,
    Query,
    Field,
    Implements,
    Derives,
    // pieces of a signature
    Signature,
    Parameter,
    Qualifier,
    // specials
    TypeSpecial,
    PathSpecial,
    Construction,
    Temporary,
    Adjustment,
    Thunk,
    Hashed,
    NamedSpecial,
    // neither is ever text of a symbol
    Hole,
    Refused,
}

/// A node of one tree, by its id.
pub struct Node {
    pub var index: u32
}

/// What a node holds beside its operands. A field its kind has no use for
/// is zero.
pub struct Entry {
    pub var kind:   Kind
    pub var letter: char
    pub var number: u64
    pub var text:   u32  ///< an id of the tree's texts
    pub var first:  u32  ///< where its operands start
    pub var count:  u32  ///< how many it has
    pub var older:  u32  ///< the entry before it with the same hash, NONE at the end
}

pub eval NONE: u32 = u32::MAX

/// Where a node is about to stand.
priv enum Place derives u8 {
    Path = 0,
    Parent,
    Extended,
    Type,
    Interface,
    Const,
    Expression,
    Argument,
    Signature,
    Parameter,
    Qualifier,
    Adjustment,
    Target,
}

/// The nodes of any number of trees, each distinct subtree once.
pub class Tree {
    priv var entries:  [Entry]
    priv var operands: [Node]
    priv var texts:    {string: u32}
    priv var newest:   {u64: u32}

    pub fn Tree(self) { }

    /// How many nodes there are, their ids are the numbers below it.
    pub fn size(const self) -> u32 {
        return self.entries.size() as u32
    }

    pub fn entry(const self, n: Node) -> *const Entry {
        return &self.entries[n.index as usize]
    }

    pub fn kind(const self, n: Node) -> Kind {
        return self.entry(n)->kind
    }

    pub fn operand(const self, n: Node, i: u32) -> Node {
        return self.operands[(self.entry(n)->first + i) as usize]
    }

    /// The name, digits or hash of a node.
    pub fn text(const self, n: Node) -> *const string {
        return &self.texts.entries()[self.entry(n)->text as usize].key
    }

    // --- paths ---

    /// A root module.
    pub fn root(self, const name: string, dis: u64 = 0) -> Node {
        return self.intern(.Root, 0, dis, name, [])
    }

    /// A declaration in `parent`: a module, type, variable, closure, ... `ns`
    /// is a lower-case namespace letter.
    pub fn nested(self, ns: char, parent: Node, const name: string, dis: u64 = 0) -> Node {
        if !is_lower(ns) {
            stop(
                f"nested: '{name}' in namespace '{ns}', which needs a signature",
            )
        }

        self._need("nested", parent, .Parent)
        self._need_no_name("nested", ns, name)
        return self.intern(.Nested, ns, dis, name, [parent])
    }

    /// A function, operator or constructor in `parent`. `ns` is an upper-case
    /// namespace letter.
    pub fn function(self,
                    ns:         char,
                    parent:     Node,
                    const name: string,
                    signature:  Node,
                    dis:        u64 = 0) -> Node {
        if !is_upper(ns) {
            stop(
                f"function: '{name}' in namespace '{ns}', which has no signature",
            )
        }

        self._need("function", parent, .Parent)
        self._need("function", signature, .Signature)
        self._need_no_name("function", ns, name)
        return self.intern(.Nested, ns, dis, name, [parent, signature])
    }

    /// `extend type { }` written in `module_path`, with the block's bounds.
    pub fn extension(self, module_path: Node, type_: Node, const qualifiers: [Node]) -> Node {
        self._need("extension", module_path, .Extended)
        self._need("extension", type_, .Type)
        self._qualifiers("extension", qualifiers)
        return self.intern(
            .Extension,
            0,
            0,
            "",
            with([module_path, type_], qualifiers),
        )
    }

    /// `extend type impl interface_ { }` written in `module_path`.
    pub fn impl_extension(self,
                          module_path:      Node,
                          type_:            Node,
                          interface_:       Node,
                          const qualifiers: [Node]) -> Node {
        self._need("impl_extension", module_path, .Extended)
        self._need("impl_extension", type_, .Type)
        self._need("impl_extension", interface_, .Interface)
        self._qualifiers("impl_extension", qualifiers)
        return self.intern(
            .ImplExtension,
            0,
            0,
            "",
            with([module_path, type_, interface_], qualifiers),
        )
    }

    /// The conformance of a type to an interface.
    pub fn conformance(self, type_: Node, interface_: Node) -> Node {
        self._need("conformance", type_, .Type)
        self._need("conformance", interface_, .Interface)
        return self.intern(.Conformance, 0, 0, "", [type_, interface_])
    }

    /// An instance of a generic path. One hole may stand for every argument.
    pub fn instance(self, path: Node, const arguments: [Node]) -> Node {
        self._need("instance", path, .Path)
        self._list("instance", arguments, .Argument, .Arguments)
        return self.intern(.Instance, 0, 0, "", with([path], arguments))
    }

    // --- types ---

    /// A primitive with a letter of its own.
    pub fn basic(self, letter: char) -> Node {
        if !is_basic(letter) {
            stop(f"basic: '{letter}' is the letter of no primitive")
        }

        return self.intern(.Basic, letter, 0, "", [])
    }

    /// A primitive without a letter, by its Kairo name.
    pub fn named(self, const name: string) -> Node {
        if name.is_empty() || has_letter(name) {
            stop(f"named: '{name}' is no primitive without a letter")
        }

        return self.intern(.Named, 0, 0, name, [])
    }

    /// The generic parameter `index`, counted along the path. A type or, in an
    /// expression, a value.
    pub fn generic(self, index: u64) -> Node {
        return self.intern(.Generic, 0, index, "", [])
    }

    /// The types with one operand: 'P' *T, 'O' unsafe *T, 'R' const T, 'Q' T?,
    /// 'S' [T;], 'U' [T; n] with a run-time extent, 'V' [T].
    pub fn unary(self, letter: char, type_: Node) -> Node {
        match letter {
            case 'P', 'O', 'R', 'Q', 'S', 'U', 'V' { }
            default {
                stop(
                    f"unary: '{letter}' is the letter of no type with one operand",
                )
            }
        }

        if !self._is_hole(type_, .Operands) {
            self._need("unary", type_, .Type)
        }

        if letter == 'R' && self.kind(type_) == .Unary && self.entry(type_)->letter == 'R' {
            stop(f"unary: 'R' over {self._show(type_)}, which is const")
        }

        return self.intern(.Unary, letter, 0, "", [type_])
    }

    /// `[element; length]`. The length is a `usize` or computed.
    pub fn array(self, element: Node, length: Node) -> Node {
        self._need("array", element, .Type)
        self._need("array", length, .Const)
        var kind = self.kind(length)
        if kind == .Scalar || kind == .Aggregate {
            var type_ = self.operand(length, 0)
            if self.kind(type_) != .Basic || self.entry(type_)->letter != 'j' {
                stop(f"array: a length typed {self._show(type_)}, not 'j'")
            }
        }

        return self.intern(.Array, 0, 0, "", [element, length])
    }

    /// `{key: value}`.
    pub fn map(self, key: Node, value: Node) -> Node {
        self._need("map", key, .Type)
        self._need("map", value, .Type)
        return self.intern(.Map, 0, 0, "", [key, value])
    }

    /// An array or a map with one hole for both operands.
    pub fn array_of(self, hole: Node) -> Node {
        self._need_hole("array_of", hole, .Operands)
        return self.intern(.Array, 0, 0, "", [hole])
    }

    pub fn map_of(self, hole: Node) -> Node {
        self._need_hole("map_of", hole, .Operands)
        return self.intern(.Map, 0, 0, "", [hole])
    }

    /// A type by name, with its arguments: `{T}` is "set" of T.
    pub fn parametric(self, const name: string, const arguments: [Node]) -> Node {
        match name {
            case "", "array", "fn", "list", "map", "nullable", "slice", "tuple" {
                stop(f"parametric: '{name}' has a tag of its own or no name")
            }
            default { }
        }

        self._list("parametric", arguments, .Argument, .Arguments)
        if !(arguments.size() == 1 && self._is_hole(arguments[0], .Arguments))
            && !self._has_shape(name, arguments) {
            stop(
                f"parametric: '{name}' with {arguments.size()} arguments, or one of a wrong kind",
            )
        }

        return self.intern(.Parametric, 0, 0, name, arguments)
    }

    /// A tuple. One hole may stand for every element.
    pub fn tuple(self, const elements: [Node]) -> Node {
        self._list("tuple", elements, .Type, .Operands)
        return self.intern(.Tuple, 0, 0, "", elements)
    }

    /// `fn(A) -> R`, a function value. The signature may be a hole.
    pub fn function_value(self, signature: Node) -> Node {
        if !self._is_hole(signature, .Signature) {
            self._function_type("function_value", signature)
        }

        return self.intern(.Function, 'F', 0, "", [signature])
    }

    /// `unsafe fn(A) -> R`, a raw function pointer.
    pub fn function_pointer(self, signature: Node) -> Node {
        self._function_type("function_pointer", signature)
        return self.intern(.Function, 'L', 0, "", [signature])
    }

    /// A C or C++ type, by its Itanium encoding.
    pub fn foreign(self, const encoding: string) -> Node {
        if encoding.is_empty() {
            stop("foreign: a C++ type with an empty encoding")
        }

        return self.intern(.Foreign, 0, 0, encoding, [])
    }

    // --- constants ---

    /// A value with one piece of data: lower-case hex digits of the magnitude,
    /// of a float's bits, or of the bytes of a string.
    pub fn scalar(self, type_: Node, const digits: string, negative: bool = false) -> Node {
        self._need("scalar", type_, .Type)
        var letter: char = if (self.kind(type_) == .Basic) => (self.entry(type_)->letter)
                           else => '?'
        if !is_canonical(letter, digits, negative) || (negative && self._has_no_sign(type_)) {
            stop(
                f"scalar: '{digits}', negative {negative}, is no spelling for a {self._show(type_)}",
            )
        }

        return self.intern(.Scalar, 0, negative as u64, digits, [type_])
    }

    /// A value made of values: fields in declaration order, elements, lanes.
    pub fn aggregate(self, type_: Node, const parts: [Node]) -> Node {
        self._need("aggregate", type_, .Type)
        for part in parts {
            self._need("aggregate", part, .Const)
        }

        return self.intern(.Aggregate, 0, 0, "", with([type_], parts))
    }

    /// A constant computed from generic parameters. One that is only a literal
    /// stands nowhere but in the 'r' qualifier.
    pub fn computed(self, expression: Node) -> Node {
        self._need("computed", expression, .Expression)
        return self.intern(.Computed, 0, 0, "", [expression])
    }

    /// The argument of a pack parameter.
    pub fn pack(self, const arguments: [Node]) -> Node {
        for argument in arguments {
            self._need("pack", argument, .Argument)
        }

        return self.intern(.Pack, 0, 0, "", arguments)
    }

    // --- expressions: a literal is its scalar or aggregate, a declaration its path ---

    /// A call of an `eval` function.
    pub fn call(self, path: Node, const arguments: [Node]) -> Node {
        self._need("call", path, .Path)
        for argument in arguments {
            self._need("call", argument, .Expression)
        }

        return self.intern(.Call, 0, 0, "", with([path], arguments))
    }

    /// An operator, by its mnemonic.
    pub fn operation(self, const mnemonic: string, const operands: [Node]) -> Node {
        if mnemonic.is_empty() {
            stop(
                f"operation: an operator of {operands.size()} operands with no mnemonic",
            )
        }

        for operand in operands {
            self._need("operation", operand, .Expression)
        }

        return self.intern(.Operator, 0, 0, mnemonic, operands)
    }

    /// `expression as type`.
    pub fn cast(self, type_: Node, expression: Node) -> Node {
        self._need("cast", type_, .Type)
        self._need("cast", expression, .Expression)
        return self.intern(.Cast, 0, 0, "", [type_, expression])
    }

    /// A query of a type by name: sizeof, alignof, lane_count.
    pub fn query(self, const name: string, type_: Node) -> Node {
        if name.is_empty() {
            stop(f"query: a query of {self._show(type_)} with no name")
        }

        self._need("query", type_, .Type)
        return self.intern(.Query, 0, 0, name, [type_])
    }

    /// A field of a value.
    pub fn field(self, object: Node, const name: string) -> Node {
        if name.is_empty() {
            stop(f"field: a field of {self._show(object)} with no name")
        }

        self._need("field", object, .Expression)
        return self.intern(.Field, 0, 0, name, [object])
    }

    /// `type impl interface`.
    pub fn implements(self, type_: Node, interface_: Node) -> Node {
        self._need("implements", type_, .Type)
        self._need("implements", interface_, .Interface)
        return self.intern(.Implements, 0, 0, "", [type_, interface_])
    }

    /// `type derives base`.
    pub fn derives_from(self, type_: Node, base: Node) -> Node {
        self._need("derives_from", type_, .Type)
        self._need("derives_from", base, .Type)
        return self.intern(.Derives, 0, 0, "", [type_, base])
    }

    // --- signatures ---

    /// A signature. `receiver` is 'g' for self, 'q' for const self, 0 for none.
    pub fn signature(self,
                     receiver:         char,
                     const parameters: [Node],
                     const qualifiers: [Node],
                     result:           Node) -> Node {
        if receiver != 0 && receiver != 'g' && receiver != 'q' {
            stop(f"signature: '{receiver}' is no receiver")
        }

        for parameter in parameters {
            self._need("signature", parameter, .Parameter)
        }

        self._qualifiers("signature", qualifiers)
        self._need("signature", result, .Type)
        if self.kind(result) == .Parametric && *self.text(result) == "panic" {
            stop(
                f"signature: the panic result {self._show(result)} is returned by nothing",
            )
        }

        return self.intern(
            .Signature,
            receiver,
            parameters.size() as u64,
            "",
            with(with([result], parameters), qualifiers),
        )
    }

    /// A parameter. `mode` is 'r' for @inout, 'k' for @move, 0 for neither.
    pub fn parameter(self, type_: Node, mode: char = 0, variadic: bool = false) -> Node {
        if mode != 0 && mode != 'r' && mode != 'k' {
            stop(f"parameter: '{mode}' is no mode")
        }

        self._need("parameter", type_, .Type)
        return self.intern(.Parameter, mode, variadic as u64, "", [type_])
    }

    /// A qualifier: 'a' async, 'c' contract names, 'p' the panic set,
    /// 'r' the conjuncts of the clause, 'u' may unwind, 'y' yields. The members
    /// are a set and may come in any order.
    pub fn qualifier(self, letter: char, const members: [Node]) -> Node {
        match letter {
            case 'c', 'p', 'r' {
                if members.is_empty() {
                    stop(f"qualifier: '{letter}' with no member")
                }
            } case 'a', 'u', 'y' {
                if !members.is_empty() {
                    stop(
                        f"qualifier: '{letter}' with {members.size()} members, it takes none",
                    )
                }
            } default {
                if !is_lower(letter) {
                    stop(f"qualifier: '{letter}' is no qualifier letter")
                }
            }
        }

        for member in members {
            if letter != 'r' {
                self._need("qualifier", member, .Argument)
            }

            if letter == 'c'
                && self.kind(member) != .Refused
                && (self.kind(member) != .Named || !is_contract(*self.text(member))) {
                stop(f"qualifier: {self._show(member)} is no contract name")
            }

            if letter == 'r' && self.kind(member) != .Refused && self.kind(member) != .Computed {
                stop(f"qualifier: {self._show(member)} is no conjunct")
            }
        }

        return self.intern(.Qualifier, letter, 0, "", members)
    }

    /// The convention of a C or C++ function type, by clang's spelling with '_'
    /// for '-'. One with no name is a refusal.
    pub fn convention(self, const name: string) -> Node {
        if !is_contract(name) {
            return self.refused(.ForeignConvention)
        }

        return self.named(name)
    }

    // --- specials ---

    /// 'v' the virtual table of a type, 't' its type info, 'n' its name string,
    /// 'V' its VTT.
    pub fn of_type(self, letter: char, type_: Node) -> Node {
        match letter {
            case 'v', 't', 'n', 'V' { }
            default {
                stop(f"of_type: '{letter}' is no special of a type")
            }
        }

        self._need("of_type", type_, .Type)
        return self.intern(.TypeSpecial, letter, 0, "", [type_])
    }

    /// 'g' the guard of a path, 'i' and 'w' the init function and wrapper of a
    /// thread variable, 'b' the base-object and 'd' the deleting variant of a
    /// structor, 'k' the group its variants share.
    pub fn of_path(self, letter: char, path: Node) -> Node {
        match letter {
            case 'g', 'i', 'w', 'b', 'd', 'k' { }
            default { stop(f"of_path: '{letter}' is no special of a path") }
        }

        self._need("of_path", path, .Path)
        return self.intern(.PathSpecial, letter, 0, "", [path])
    }

    /// The construction vtable of `base` at `offset` in `class_`.
    pub fn construction_table(self, class_: Node, base: Node, offset: u64) -> Node {
        self._need("construction_table", class_, .Type)
        self._need("construction_table", base, .Type)
        return self.intern(.Construction, 0, offset, "", [class_, base])
    }

    /// The n-th lifetime-extended temporary of the initializer of `path`.
    pub fn temporary(self, n: u64, path: Node) -> Node {
        self._need("temporary", path, .Path)
        return self.intern(.Temporary, 0, n, "", [path])
    }

    /// An adjustment of a thunk, with the offset of the virtual one if it has one.
    pub fn adjustment(self, offset: i64, virtual_offset: i64? = null) -> Node {
        var text = signed_hex(offset)
        if virtual_offset != null {
            text.push('v')
            text.push_string(signed_hex(virtual_offset))
        }

        return self.intern(.Adjustment, 0, 0, text, [])
    }

    /// A thunk to a method, or to the 'b' or 'd' variant of a destructor.
    pub fn thunk(self, receiver: Node, target: Node) -> Node {
        self._need("thunk", receiver, .Adjustment)
        self._need("thunk", target, .Target)
        return self.intern(.Thunk, 'h', 0, "", [receiver, target])
    }

    /// A thunk that adjusts its result as well.
    pub fn covariant_thunk(self, receiver: Node, result: Node, target: Node) -> Node {
        self._need("covariant_thunk", receiver, .Adjustment)
        self._need("covariant_thunk", result, .Adjustment)
        self._need("covariant_thunk", target, .Target)
        return self.intern(.Thunk, 'H', 0, "", [receiver, result, target])
    }

    /// The short form of a long name: 32 hex digits and a path as a hint.
    pub fn hashed(self, const digits: string, hint: Node) -> Node {
        if digits.size() != 32 || !is_hex(digits) {
            stop(f"hashed: '{digits}' is not 32 hex digits")
        }

        self._need("hashed", hint, .Path)
        return self.intern(.Hashed, 0, 0, digits, [hint])
    }

    /// Any other special of the backend, by name.
    pub fn special(self, const name: string, const arguments: [Node]) -> Node {
        if name.is_empty() {
            stop(
                f"special: a special of {arguments.size()} arguments with no name",
            )
        }

        for argument in arguments {
            self._need("special", argument, .Argument)
        }

        return self.intern(.NamedSpecial, 0, 0, name, arguments)
    }

    // --- neither is text of a symbol ---

    /// The arguments of template level `level`, which only a stamp may hold.
    pub fn hole(self, level: u64, kind: HoleKind) -> Node {
        return self.intern(.Hole, kind as u8, level, "", [])
    }

    /// Stands anywhere. Encoding a tree that holds it raises `Unencodable`.
    pub fn refused(self, why: Refusal) -> Node {
        return self.intern(.Refused, why as u8, 0, "", [])
    }

    /// The node with these parts. Checks nothing: it is what the builders and a
    /// rewrite of a built tree share.
    pub fn intern(self,
                  kind:           Kind,
                  letter:         char,
                  number:         u64,
                  const text:     string,
                  const operands: [Node]) -> Node {
        var text_id = self.texts.size() as u32
        var known?  = self.texts.get(text)
        if known != null {
            text_id = *known
        } else {
            self.texts[text] = text_id
        }

        var hash = mix(mix(mix(kind as u8, letter), number), text_id)
        for const operand in operands {
            hash = mix(hash, operand.index)
        }

        var older: u32 = NONE
        var same?      = self.newest.get(hash)
        if same != null {
            older = *same
        }

        for var at = older; at != NONE; at = self.entries[at as usize].older {
            var e = self.entries[at as usize]
            if e.kind == kind
                && e.letter == letter
                && e.number == number
                && e.text == text_id
                && self._same_operands(Node { index: at }, operands) {
                return Node { index: at }
            }
        }

        var n = Node { index: self.size() }
        self.entries.push(
            Entry {
                kind:   kind,
                letter: letter,
                number: number,
                text:   text_id,
                first:  self.operands.size() as u32,
                count:  operands.size() as u32,
                older:  older,
            },
        )

        for const operand in operands {
            self.operands.push(operand)
        }

        self.newest[hash] = n.index
        return n
    }

    priv fn _same_operands(const self, n: Node, const operands: [Node]) -> bool {
        if self.entry(n)->count as usize != operands.size() {
            return false
        }

        for var i: usize = 0; i < operands.size(); ++i {
            if self.operand(n, i as u32).index != operands[i].index {
                return false
            }
        }

        return true
    }

    /// Whether `n` can stand as a type: a type, or a path that names one.
    pub fn is_type(const self, n: Node) -> bool {
        match self.kind(n) {
            case .Basic,    .Named,   .Generic, .Unary, .Array, .Map, .Parametric, .Tuple,
                 .Function, .Foreign, .Refused {
                return true
            }
            case .Nested, .Instance { return self._names_type(n) }
            default                 { return false }
        }
    }

    pub fn is_path(const self, n: Node) -> bool {
        match self.kind(n) {
            case .Root, .Nested, .Extension, .ImplExtension, .Conformance, .Instance {
                return true
            }
            default { return false }
        }
    }

    /// The namespace of a path under its instances, 0 for one that has none.
    priv fn _namespace(const self, n: Node) -> char {
        var at = n
        while self.kind(at) == .Instance {
            at = self.operand(at, 0)
        }

        return self.entry(at)->letter
    }

    /// A type, a closure, the payload of a variant, a type the compiler makes, or
    /// a lower-case namespace with no meaning yet.
    priv fn _names_type(const self, n: Node) -> bool {
        match self._namespace(n) {
            case 't', 'k', 'e', 's' { return true }
            case 'm', 'v', 'd', 'x' { return false }
            default                 { return is_lower(self._namespace(n)) }
        }
    }

    priv fn _fits(const self, n: Node, place: Place) -> bool {
        var kind = self.kind(n)
        if kind == .Refused {
            return true
        }

        match place {
            case .Path {
                return self.is_path(n) && !self.is_foreign_parent(n)
            }
            case .Parent     { return self.is_path(n) && !self._panics(n) }
            case .Extended   { return self._fits(n, .Path) && !self._panics(n) }
            case .Type       { return self.is_type(n) }
            case .Interface {
                return self.is_path(n) && self._namespace(n) == 't'
            } case .Const {
                return kind == .Scalar
                    || kind == .Aggregate
                    || (kind == .Computed && !self._is_literal(self.operand(n, 0)))
            }
            case .Expression {
                if self.is_foreign_parent(n) {
                    return false
                }

                match kind {
                    case .Nested, .Instance, .Generic, .Scalar,     .Aggregate, .Call, .Operator,
                         .Cast,   .Query,    .Field,   .Implements, .Derives {
                        return true
                    }
                    default { return false }
                }
            }

            case .Argument {
                return kind == .Pack || self._fits(n, .Const) || self.is_type(n)
            }
            case .Signature  { return kind == .Signature }
            case .Parameter  { return kind == .Parameter }
            case .Qualifier  { return kind == .Qualifier }
            case .Adjustment { return kind == .Adjustment }
            case .Target {
                var letter = self.entry(n)->letter
                return self._fits(n, .Path)
                    || (kind == .PathSpecial && (letter == 'b' || letter == 'd'))
            }
        }
    }

    /// Whether `n` is a C++ function a Kairo file defines, which has no Kairo
    /// name and stands only as the parent of one.
    pub fn is_foreign_parent(const self, n: Node) -> bool {
        return self.kind(n) == .Nested && self.entry(n)->letter == 'x'
    }

    /// Whether no value of the type is negative: an unsigned integer, `byte`,
    /// `bool`, `char` or a float. A path, a foreign type, a parameter, a name
    /// the list lacks, `c_char` and `c_wchar`, which are signed on some
    /// targets, are not judged.
    priv fn _has_no_sign(const self, type_: Node) -> bool {
        match self.kind(type_) {
            case .Basic {
                match self.entry(type_)->letter {
                    case 'a', 's', 'l', 'x', 'n', 'i' {
                        return false
                    }
                    default { return true }
                }
            }
            case .Named {
                match *self.text(type_) {
                    case "byte", "u256", "u512", "c_char8", "c_char16", "f16", "bf16", "f80",
                         "f128", "f256", "f512", "f8e4m3",  "f8e5m2" {
                        return true
                    }
                    default { return false }
                }
            }
            default { return false }
        }
    }

    priv fn _is_literal(const self, n: Node) -> bool {
        return self.kind(n) == .Scalar || self.kind(n) == .Aggregate
    }

    /// Whether `n` is a function with a panic set or an instance of one. The set
    /// may hold a type the function declares, so the names of what stands in the
    /// function leave it out.
    priv fn _panics(const self, n: Node) -> bool {
        var at = n
        while self.kind(at) == .Instance {
            at = self.operand(at, 0)
        }

        if self.kind(at) != .Nested || self.entry(at)->count < 2 {
            return false
        }

        var signature = self.operand(at, 1)
        for var i: u32 = 0; i < self.entry(signature)->count; ++i {
            var *e = self.entry(self.operand(signature, i))
            if e->kind == .Qualifier && e->letter == 'p' {
                return true
            }
        }

        return false
    }

    /// Whether `arguments` are what a type of this name takes. One with no
    /// fixed meaning takes any.
    priv fn _has_shape(const self, const name: string, const arguments: [Node]) -> bool {
        var least: usize = 1
        var most:  usize = 1
        match name {
            case "set", "volatile", "yield", "cxx_fn", "cxx_ref", "cxx_rref" { }
            case "cxx_member", "cxx_array" {
                least = 2
                most  = 2
            } case "panic", "panic_yield" {
                least = 2
                most  = usize::MAX
            }
            default { return true }
        }

        if arguments.size() < least || arguments.size() > most {
            return false
        }

        for var i: usize = 0; i < arguments.size(); ++i {
            var n = arguments[i]
            if !(self.is_type(n) || (name == "cxx_array" && i == 1 && self._is_literal(n))) {
                return false
            }
        }

        var *first = self.entry(arguments[0])
        if first->kind == .Refused {
            return true
        }

        match name {
            case "cxx_fn" { return first->kind == .Function && first->letter == 'L' }
            case "cxx_array" {
                return !self.is_type(arguments[1]) || self.kind(arguments[1]) == .Refused
            } case "volatile" {
                return !(first->kind == .Unary && first->letter == 'R')
                    && !(first->kind == .Parametric && *self.text(arguments[0]) == "volatile")
            }
            default       { return true }
        }
    }

    priv fn _is_hole(const self, n: Node, kind: HoleKind) -> bool {
        return self.kind(n) == .Hole && self.entry(n)->letter == (kind as u8)
    }

    priv fn _need(const self, const what: string, n: Node, place: Place) {
        if !self._fits(n, place) {
            stop(f"{what}: {self._show(n)} where {place_name(place)} belongs")
        }
    }

    /// A constructor, a destructor and a closure have no name of their own.
    priv fn _need_no_name(const self, const what: string, ns: char, const name: string) {
        if (ns == 'C' || ns == 'd' || ns == 'k') && !name.is_empty() {
            stop(
                f"{what}: '{name}' in namespace '{ns}', whose children have no name",
            )
        }
    }

    priv fn _need_hole(const self, const what: string, n: Node, kind: HoleKind) {
        if !self._is_hole(n, kind) {
            stop(
                f"{what}: {self._show(n)} where a hole of kind {kind as u8} belongs",
            )
        }
    }

    /// Every one of `nodes` fits `place`, or the one there is is a hole.
    priv fn _list(const self,
                  const what:  string,
                  const nodes: [Node],
                  place:       Place,
                  kind:        HoleKind) {
        if nodes.size() == 1 && self._is_hole(nodes[0], kind) {
            return
        }

        for n in nodes {
            self._need(what, n, place)
        }
    }

    priv fn _qualifiers(const self, const what: string, const qualifiers: [Node]) {
        for var i: usize = 0; i < qualifiers.size(); ++i {
            self._need(what, qualifiers[i], .Qualifier)
            if self.kind(qualifiers[i]) == .Refused {
                continue
            }

            for var j: usize = 0; j < i; ++j {
                if self.entry(qualifiers[i])->letter == self.entry(
                    qualifiers[j],
                )->letter {
                    stop(
                        f"{what}: {self._show(qualifiers[i])} and {self._show(qualifiers[j])}",
                    )
                }
            }
        }
    }

    /// The signature of a function type, which is neither async nor a generator.
    priv fn _function_type(const self, const what: string, signature: Node) {
        self._need(what, signature, .Signature)
        for var i: u32 = 0; i < self.entry(signature)->count; ++i {
            var n      = self.operand(signature, i)
            var letter = self.entry(n)->letter
            if self.kind(n) == .Qualifier && (letter == 'a' || letter == 'y') {
                stop(f"{what}: {self._show(n)} on a function type")
            }
        }
    }

    priv fn _show(const self, n: Node) -> string {
        return f"node {n.index} (kind {self.kind(n) as u8}, letter {self.entry(n)->letter as u32}, '{*self.text(n)}')"
    }
}

/// Ends the program: the tree was built wrong, no source causes this.
@cold_path
pub fn stop(what: string) -> ! {
    crash!("internal error: symbol tree: " + what)
}

priv fn place_name(place: Place) -> string {
    match place {
        case .Path       { return "a path" }
        case .Parent     { return "a parent without a panic set" }
        case .Extended   { return "a module path" }
        case .Type       { return "a type" }
        case .Interface  { return "an interface" }
        case .Const      { return "a constant" }
        case .Expression { return "an expression" }
        case .Argument   { return "a generic argument" }
        case .Signature  { return "a signature" }
        case .Parameter  { return "a parameter" }
        case .Qualifier  { return "a qualifier" }
        case .Adjustment { return "an adjustment" }
        case .Target     { return "the target of a thunk" }
    }
}

/// `head` and then `tail`.
priv fn with(head: [Node], const tail: [Node]) -> [Node] {
    var out = head
    for n in tail {
        out.push(n)
    }

    return out
}

priv inline fn mix(a: u64, b: u64) -> u64 {
    var x = (a ^ b) * 0x9E3779B97F4A7C15
    return x ^ (x >> 32)
}

priv fn is_lower(c: char) -> bool {
    return c >= 'a' && c <= 'z'
}

priv fn is_upper(c: char) -> bool {
    return c >= 'A' && c <= 'Z'
}

priv fn is_basic(c: char) -> bool {
    return is_lower(c) && c != 'g' && c != 'k' && c != 'p' && c != 'q' && c != 'r' && c != 'w'
}

/// Whether a primitive of this name has a letter, which is its one spelling.
priv fn has_letter(const name: string) -> bool {
    match name {
        case "i8",     "u8",   "i16",   "u16",   "i32", "u32", "i64",  "u64",
             "i128",   "u128", "isize", "usize", "f32", "f64", "bool", "char",
             "string", "void", "!",     "..." {
            return true
        }
        default { return false }
    }
}

/// The closed list of contract names: what a Kairo declaration can state, then
/// clang's conventions.
priv fn is_contract(const name: string) -> bool {
    match name {
        case "copy", "move", "preserve_all", "preserve_most", "preserve_none" {
            return true
        } case "aapcs",     "aapcs_vfp", "fastcall", "ms_abi",     "noreturn", "pascal",
               "regcall",   "regparm1",  "regparm2", "regparm3",   "stdcall",  "swiftasynccall",
               "swiftcall", "sysv_abi",  "thiscall", "vectorcall" {
            return true
        }
        default { return false }
    }
}

priv fn is_hex(const digits: string) -> bool {
    for var i: usize = 0; i < digits.size(); ++i {
        var c: char = digits.data()[i]
        if !(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f') {
            return false
        }
    }

    return true
}

/// The one spelling of a value's data. A string is two digits a byte, anything
/// else has no leading zero, and zero takes no sign. `letter` is '?' for a type
/// that has none.
priv fn is_canonical(letter: char, const digits: string, negative: bool) -> bool {
    if !is_hex(digits) {
        return false
    }

    if letter == 'e' {
        return digits.size() % 2 == 0
    }

    if digits == "0" {
        return !negative
    }

    return !digits.is_empty() && digits.data()[0] != '0' as u8
}

/// "n" before a negative number, the magnitude in hex, "_".
priv fn signed_hex(n: i64) -> string {
    var out:       string
    var magnitude: u64    = n as u64
    if n < 0 {
        out.push('n')
        magnitude = 0 - magnitude // the lowest i64 has no positive twin
    }

    out.push_string(f"{magnitude:x}_")
    return out
}
