/// --- The Kairo Project ------------------------------ AST/AttrFacts.k --- ///
///
/// What a declaration's layout attributes say: `@packed`, `@pack(N)`,
/// `@align(N)` and `@fieldwidth(N)` (LangAttrs). One reading for the three places that
/// act on them: Sema's layout prediction
/// (EnumLayoutQuery::_plain_record_size), the C++ record and the
/// C++ field / variable (Speller), so the size Kairo folds and
/// the size clang lays out come from the same rule.
///
///   Read through the DECL'S OWN context: an annotation's name is a per-fid
///   imm index (OperatorFacts has the same rule), and a record laid out
///   from another TU is spelled in that TU's table.
///
///   An attribute AttributeCheck rejects (an `@align` whose argument is not
///   a power-of-two integer literal, a `@packed` or `@relocatable` written
///   with arguments) reads here as absent: the error is the checker's, and
///   nothing downstream lays out a guess.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_fields,
    decl_pattern,
    tu_of,
}
import AST::LangItems::{
    HandlerKind,
    LangAttrs,
    LowerTargets,
}
import AST::Mixin::Annotation::{
    AnnotationEntry,
    AnnotationKind,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    FunctionDecl,
    pack_align_by_type,
}
import AST::Node::PrimaryExpressions::{
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import Diagnostic::BufferedDiagSink::BufferedDiagSink
import Diagnostic::Registry::DiagID
import Lexer::Immediate::ImmediateTable
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

/// The largest `@align(N)`: clang's limit for an ELF object (2^28).
pub fn attr_max_align() -> u64 {
    return 268435456
}

pub class AttrFacts {
    /// `e`, the `@unwind` or `@no_unwind` spelled `nm`, says that nothing
    /// unwinds: `@no_unwind` or `@unwind(never)`.
    pub static fn says_never_unwinds(e: *AnnotationEntry, const nm: string) -> bool {
        if nm == LangAttrs::no_unwind() {
            return true
        }

        if nm != LangAttrs::unwind() || e->args.size() != 1 {
            return false
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(e->args[0])
        return id != &null && id->ctx->get_spelling(id->name) == LangAttrs::unwind_never()
    }

    /// The first of `d`'s unwind attributes that says nothing unwinds
    /// (`never`), or else that says it may (a plain `@unwind`).
    pub static fn find_unwind(d:     *Decl?,
                              never: bool,
                              local: *ImmediateTable? = null) -> *AnnotationEntry? {
        var *off? = AttrFacts::find(d, LangAttrs::no_unwind(), local)
        if never && off != &null {
            return off
        }

        var *on? = AttrFacts::find(d, LangAttrs::unwind(), local)
        if on == &null || d == &null {
            return &null
        }

        // `@unwind @unwind(never)` on one declaration carries both.
        for var i: usize = 0; i < d->annotations.size(); ++i {
            var *e = d->annotations.get(i)
            if e->kind == AnnotationKind::Attribute
                && e->name == on->name
                && AttrFacts::says_never_unwinds(e, LangAttrs::unwind()) == never {
                return e
            }
        }

        return &null
    }

    /// A written type carries the unwind attribute find_unwind looks for.
    pub static fn type_has_unwind(t: *Type, never: bool, tbl: *ImmediateTable) -> bool {
        var k = tbl->find_ident(LangAttrs::unwind())
        for var i: usize = 0; k != u32::MAX && i < t->annotations.size(); ++i {
            var *e = t->annotations.get(i)
            if e->kind == AnnotationKind::Attribute
                && e->name == k
                && AttrFacts::says_never_unwinds(e, LangAttrs::unwind()) == never {
                return true
            }
        }

        return false
    }

    /// S116E at `whole`, a `@set_file_target` that is not the first item of
    /// its file: the parser reports the ones it sees, AttributeCheck the rest.
    pub static fn report_file_target_misplaced(diag: *BufferedDiagSink, whole: SourceRange) {
        var b = diag->report(
            DiagID::S116E,
            whole.start,
            LangAttrs::quoted(LangAttrs::set_file_target()) + " is the first item of a file",
        )

        b.first(whole)
        b.note(whole.start, "only comments and blank lines may stand before it")
        b.emit()
    }

    /// The table the words of `d` are in, its own file's. `local` is
    /// the answer for a decl no scope reaches (a local variable has no
    /// semantic_dc): the caller knows the file it is in.
    pub static fn table_of(d: *Decl, local: *ImmediateTable?) -> *ImmediateTable? {
        var *tu? = tu_of(d->semantic_dc)
        if tu == &null {
            tu = tu_of(d->lexical_dc)
        }

        if tu != &null && !is_null_addr(tu->ctx) && tu->ctx->get_imm_table() != &null {
            return tu->ctx->get_imm_table()
        }

        return local
    }

    /// `d`'s attribute named `name`, or null. `local` as in table_of.
    pub static fn find(d:          *Decl?,
                       const name: string,
                       local:      *ImmediateTable? = null) -> *AnnotationEntry? {
        if d == &null || !d->has_attribute() {
            return &null
        }

        var *tbl? = AttrFacts::table_of(unwrap!(d), local)
        if tbl == &null {
            return &null
        }

        var k = tbl->find_ident(name)
        if k == u32::MAX {
            return &null
        }

        for var i: usize = 0; i < d->annotations.size(); ++i {
            var *e = d->annotations.get(i)
            if e->kind == AnnotationKind::Attribute && e->name == k {
                return e
            }
        }

        return &null
    }

    /// `d` carries an attribute besides `@overlap`, which only says what
    /// the layout does anyway (a zero-sized field takes no byte), so it
    /// never makes a layout one Sema cannot compute.
    pub static fn has_attr_but_overlap(d: *Decl?) -> bool {
        if d == &null || !d->has_attribute() {
            return false
        }

        var n: usize = 0
        for var i: usize = 0; i < d->annotations.size(); ++i {
            if d->annotations.get(i)->kind == AnnotationKind::Attribute {
                n += 1
            }
        }

        var ov: usize = if (AttrFacts::find(d, LangAttrs::overlap()) != &null) => (1) else => 0
        return n > ov
    }

    /// `@unavailable` on `d` or, for an instance, on its pattern: such a
    /// function is never emitted (every use is SC396E, so a program that
    /// builds calls none). An enum variant or a field still is: the
    /// record's layout does not depend on the tier.
    pub static fn is_unavailable(d: *Decl?) -> bool {
        var nm = LangAttrs::unavailable()
        return AttrFacts::find(d, nm) != &null || AttrFacts::find(decl_pattern(d), nm) != &null
    }

    /// The `@target` attribute that decides `f`'s target features: on `f`,
    /// else on the first declaration of its chain (every declaration
    /// agrees, RedeclMerge), else, for an instance, on its pattern.
    pub static fn target_entry(f: *FunctionDecl?) -> *AnnotationEntry? {
        if f == &null {
            return &null
        }

        var nm  = LangAttrs::target()
        var *e? = AttrFacts::find(f, nm)
        if e != &null {
            return e
        }

        var unsafe *c = f->canonical_decl()
        if c != &null {
            e = AttrFacts::find(unsafe (c as *FunctionDecl), nm)
            if e != &null {
                return e
            }
        }

        return AttrFacts::find(decl_pattern(f), nm)
    }

    /// The string of `f`'s `@target("...")` (target_entry), as written;
    /// "" without one or for an argument that is no plain string literal,
    /// which TargetCheck reports.
    pub static fn target_text(f: *FunctionDecl?) -> string {
        var *e? = AttrFacts::target_entry(f)
        if e == &null || unwrap!(e)->args.size() != 1 {
            return ""
        }

        var *sl? = dyn_cast_if_present<StringLiteralExpr>(unwrap!(e)->args[0])
        if sl == &null || unwrap!(sl)->is_format() || unwrap!(sl)->is_bytes() {
            return ""
        }

        return AttrFacts::string_text(sl)
    }

    /// The one integer literal `e` takes: u64::MAX when it has no such
    /// argument, u64::MAX - 1 for a literal past 64 bits. The reading
    /// `@align`, `@pack`, `@fieldwidth` and `@init_priority` share.
    pub static fn int_arg(e: *AnnotationEntry?) -> u64 {
        if e == &null || e->args.size() != 1 {
            return u64::MAX
        }

        var *a = e->args[0]
        if is_null_addr(a) || !isa<IntegerLiteralExpr>(a) {
            return u64::MAX
        }

        var *lit = cast<IntegerLiteralExpr>(a)
        if lit->imm == &null {
            return u64::MAX
        }

        if lit->imm->big != &null || lit->imm->value_hi != 0 {
            return u64::MAX - 1
        }

        return lit->imm->value_lo
    }

    /// The N of one `@align(N)` or `@pack(N)`: a single integer literal
    /// that is a power of two no larger than attr_max_align(); 0 for
    /// anything else.
    pub static fn align_value(e: *AnnotationEntry?) -> u64 {
        var v = AttrFacts::int_arg(e)
        if v == 0 || (v & v - 1) != 0 || v > attr_max_align() {
            return 0
        }

        return v
    }

    /// The N of an `@init_priority(N)` entry (int_arg): u64::MAX when it
    /// has no literal (AttributeCheck reports that form), u64::MAX - 1 for
    /// one past 64 bits, which no range admits.
    pub static fn init_priority_value(e: *AnnotationEntry?) -> u64 {
        return AttrFacts::int_arg(e)
    }

    /// The priority of a toolchain library's dynamic initializers: below
    /// every program initializer's, above the runtime heap's (101, Lib/rt).
    /// 400 is the MSVC CRT's library segment (.CRT$XCL); ELF, wasm and
    /// MinGW sort it by number.
    pub static fn library_init_priority() -> u32 {
        return 400
    }

    /// The N `@init_priority(N)` admits, inclusive: in a library TU below
    /// library_init_priority (and above the runtime's 101), in a program
    /// above it and below the default 65535, so every library global
    /// initializes before any program global.
    pub static fn init_priority_min(library: bool) -> u64 {
        if library {
            return 102
        }

        return (AttrFacts::library_init_priority() as u64) + 1
    }

    pub static fn init_priority_max(library: bool) -> u64 {
        if library {
            return (AttrFacts::library_init_priority() as u64) - 1
        }

        return 65534
    }

    /// The annotation `@init_priority(N)` reaches the backend as, with N
    /// after it: the IR walk (PassBridge.hh kairo_init_order) finds the
    /// global by it in llvm.global.annotations.
    pub static fn init_priority_tag() -> string {
        return "kairo.init_priority="
    }

    /// `d`'s `@init_priority(N)` as the attribute the C++ variable carries,
    /// with its trailing space, or "". On the `extern` declaration too:
    /// clang annotates only a definition.
    pub static fn init_priority_attr(d: *Decl) -> string {
        var n = AttrFacts::init_priority_value(
            AttrFacts::find(d, LangAttrs::init_priority()),
        )

        if n >= u64::MAX - 1 {
            return ""
        }

        return "__attribute__((annotate(\"" + AttrFacts::init_priority_tag() + f"{n}" + "\"))) "
    }

    /// The text of string literal `sl`: its decoded value, else its
    /// spelling less the quotes.
    pub static fn string_text(sl: *StringLiteralExpr?) -> string {
        if sl == &null {
            return ""
        }

        if sl->imm != &null && sl->imm->has_owned_text() {
            return string::from_bytes_unchecked(
                unsafe ((sl->imm->owned_ptr as unsafe *const u8) as *const u8),
                sl->imm->owned_len as usize,
            )
        }

        if is_null_addr(sl->ctx) {
            return ""
        }

        var sp = sl->ctx->get_spelling(sl->token)
        var n  = sp.size()
        if n >= 2 && sp.data()[0] == ('"' as u8) && sp.data()[n - 1] == ('"' as u8) {
            var t: string = sp[1..n - 1].copy()
            return t
        }

        return sp
    }

    /// `s` is a C identifier: `[A-Za-z_][A-Za-z0-9_]*`. The name an
    /// `@export` gives must be one, or no C caller could write it.
    pub static fn is_c_ident(const s: string) -> bool {
        if s.size() == 0 {
            return false
        }

        for var i: usize = 0; i < s.size(); ++i {
            var c = s.data()[i]
            var alpha = c >= ('a' as u8) && c <= ('z' as u8)
                || c >= ('A' as u8) && c <= ('Z' as u8)
                || c == ('_' as u8)
            var digit = c >= ('0' as u8) && c <= ('9' as u8)
            if !alpha && (i == 0 || !digit) {
                return false
            }
        }

        return true
    }

    /// The name of one `@export(name)`: a single plain string literal that
    /// is a C identifier; "" for anything else (AttributeCheck reports it).
    pub static fn export_value(e: *AnnotationEntry?) -> string {
        if e == &null || e->args.size() != 1 {
            return ""
        }

        var *a = e->args[0]
        if is_null_addr(a) || !isa<StringLiteralExpr>(a) {
            return ""
        }

        var *sl = cast<StringLiteralExpr>(a)
        if sl->is_format() || sl->is_bytes() {
            return ""
        }

        var t = AttrFacts::string_text(sl)
        if !AttrFacts::is_c_ident(t) {
            return ""
        }

        return t
    }

    /// `s` is a section name a C++ string literal holds as it stands:
    /// not empty, printable ASCII, no quote and no backslash.
    pub static fn is_section_name(const s: string) -> bool {
        if s.size() == 0 {
            return false
        }

        for var i: usize = 0; i < s.size(); ++i {
            var c = s.data()[i]
            if c < (' ' as u8) || c > ('~' as u8) || c == ('"' as u8) || c == ('\\' as u8) {
                return false
            }
        }

        return true
    }

    /// The section one `@link_section(name)` names: a single plain string
    /// literal that is_section_name; "" for anything else (AttributeCheck
    /// reports it).
    pub static fn link_section_value(e: *AnnotationEntry?) -> string {
        if e == &null || e->args.size() != 1 {
            return ""
        }

        var *a = e->args[0]
        if is_null_addr(a) || !isa<StringLiteralExpr>(a) {
            return ""
        }

        var *sl = cast<StringLiteralExpr>(a)
        if sl->is_format() || sl->is_bytes() {
            return ""
        }

        var t = AttrFacts::string_text(sl)
        if !AttrFacts::is_section_name(t) {
            return ""
        }

        return t
    }

    /// The section `d`'s `@link_section` names, or "".
    pub static fn link_section_of(d: *Decl?) -> string {
        return AttrFacts::link_section_value(
            AttrFacts::find(d, LangAttrs::link_section()),
        )
    }

    /// `d`'s `@link_section` as the attribute that trails a variable's
    /// declarator, with its leading space, or "".
    pub static fn link_section_attr(d: *Decl?) -> string {
        var n = AttrFacts::link_section_of(d)
        if n.is_empty() {
            return ""
        }

        return " " + LowerTargets::attr_section(n)
    }

    /// The C name `@export` gives function `f`, or "" when it has none (or
    /// an invalid one). Read from the definition's own annotations: the
    /// attribute stands on a definition (AttributeCheck). A handler
    /// (handler_of) is exported under its kind's symbol, which is how the
    /// builtin library reaches it.
    pub static fn export_name(f: *FunctionDecl?) -> string {
        if f == &null {
            return ""
        }

        var x = AttrFacts::export_value(
            AttrFacts::find(f, LangAttrs::export_fn()),
        )

        if !x.is_empty() {
            return x
        }

        var k = AttrFacts::handler_of(f)
        if k != HandlerKind::COUNT {
            return LowerTargets::handler_symbol(k)
        }

        return ""
    }

    /// The kind `e`, a `@handler(kind)`, names: one identifier that is
    /// oom, crash or signal. COUNT for any other argument list, which
    /// AttributeCheck reports.
    pub static fn handler_kind_of(e: *AnnotationEntry?) -> HandlerKind {
        if e == &null || e->args.size() != 1 {
            return HandlerKind::COUNT
        }

        var *a = e->args[0]
        if is_null_addr(a) || !isa<NamedIdentExpr>(a) {
            return HandlerKind::COUNT
        }

        var *id = cast<NamedIdentExpr>(a)
        if id->generic_args.size() != 0 || id->empty_arg_list {
            return HandlerKind::COUNT
        }

        return LangAttrs::handler_from_word(id->ctx->get_spelling(id->name))
    }

    /// The handler `f` is by its attribute (`@handler(oom)`, ...); COUNT
    /// when it is none. The first `@handler` decides when it carries
    /// several, which AttributeCheck rejects.
    pub static fn handler_of(f: *FunctionDecl?) -> HandlerKind {
        return AttrFacts::handler_kind_of(
            AttrFacts::find(f, LangAttrs::handler_attr()),
        )
    }

    /// `e` is a flag attribute written bare. `@packed(x)` and
    /// `@relocatable(x)` are SC144E and must not act, so a flag with
    /// arguments reads as absent.
    pub static fn bare(e: *AnnotationEntry?) -> bool {
        return e != &null && e->args.size() == 0
    }

    /// `@packed`, or `@pack(1)`, which means the same, on `d` (a record).
    pub static fn is_packed(d: *Decl?) -> bool {
        return AttrFacts::bare(AttrFacts::find(d, LangAttrs::packed()))
            || AttrFacts::pack_of(d) == 1
    }

    /// The N of `d`'s `@pack(N)`, or 0 when it has none (or an invalid one).
    pub static fn pack_of(d: *Decl?) -> u64 {
        return AttrFacts::align_value(AttrFacts::find(d, LangAttrs::pack()))
    }

    /// The alignment every member of the record `d` is capped at: 1 when
    /// packed, N for `@pack(N)`, 0 when nothing caps it.
    pub static fn member_cap(d: *Decl?) -> u64 {
        if AttrFacts::is_packed(d) {
            return 1
        }

        return AttrFacts::pack_of(d)
    }

    /// The widest `@fieldwidth(N)`: the widest integer a field can have.
    pub static fn bitfield_max() -> u64 {
        return 128
    }

    /// The N of field `d`'s `@fieldwidth(N)`, or 0 when it has none (or an
    /// invalid one). The N against the field type's width is
    /// AttributeCheck's: a wider one is an error, so nothing is laid out.
    pub static fn bitfield_of(d: *Decl?) -> u64 {
        var v = AttrFacts::int_arg(AttrFacts::find(d, LangAttrs::fieldwidth()))
        if v == 0 || v > AttrFacts::bitfield_max() {
            return 0
        }

        return v
    }

    /// The record `d` is laid out as its attributes pack it: `@packed`,
    /// `@pack(N)` or a `@fieldwidth` field. Its fields keep their declared
    /// order (bit-fields share storage with their neighbours), and no
    /// order the compiler could pick saves padding.
    pub static fn custom_packing(d: *Decl?) -> bool {
        return AttrFacts::member_cap(d) != 0 || AttrFacts::has_bitfield(d)
    }

    /// A field of the record `d` is a `@fieldwidth`.
    pub static fn has_bitfield(d: *Decl?) -> bool {
        var fields = decl_fields(d)
        for var i: usize = 0; i < fields.size(); ++i {
            if !is_null_addr(fields[i]) && AttrFacts::bitfield_of(fields[i]) != 0 {
                return true
            }
        }

        return false
    }

    /// `@relocatable` on `d` (a record).
    pub static fn is_relocatable(d: *Decl?) -> bool {
        return AttrFacts::bare(AttrFacts::find(d, LangAttrs::relocatable()))
    }

    /// The layout `e`, an `@layout` entry, names as it must be written: one
    /// argument, a bare word, `declared` or `c`. "" for anything else
    /// (AttributeCheck reports it), so a misspelt one never pins a record.
    pub static fn layout_word(e: *AnnotationEntry?) -> string {
        if e == &null || e->args.size() != 1 {
            return ""
        }

        var *a = e->args[0]
        if is_null_addr(a) || !isa<NamedIdentExpr>(a) {
            return ""
        }

        var *id = cast<NamedIdentExpr>(a)
        if id->generic_args.size() != 0 || id->empty_arg_list {
            return ""
        }

        var w = id->ctx->get_spelling(id->name)
        if w == LangAttrs::layout_declared() || w == LangAttrs::layout_c() {
            return w
        }

        return ""
    }

    /// `@layout(declared)` or `@layout(c)` on `d` (a class, a struct or an
    /// enum with payloads; `c` a struct only): its fields are stored in
    /// declared order.
    pub static fn keeps_declared_order(d: *Decl?) -> bool {
        return AttrFacts::layout_word(AttrFacts::find(d, LangAttrs::layout())).size() > 0
    }

    /// `@layout(c)` on `d`, a struct: declared order, and every field
    /// trivial (FieldOrderLint checks the fields).
    pub static fn layout_is_c(d: *Decl?) -> bool {
        return AttrFacts::layout_word(
            AttrFacts::find(d, LangAttrs::layout()),
        ) == LangAttrs::layout_c()
    }

    /// `t` is a record that is `@relocatable` itself (the attribute on it,
    /// or on the generic record it is an instance of). A by-value
    /// parameter of it stays by value in C++: clang passes it in registers
    /// and the callee destroys it, so the callee owns it already and a
    /// `T&&` would only put it back in memory.
    pub static fn type_is_relocatable(t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt == &null || rt->decl == &null {
            return false
        }

        if AttrFacts::is_relocatable(rt->decl) {
            return true
        }

        var *pd? = decl_pattern(rt->decl)
        return pd != &null && AttrFacts::is_relocatable(pd)
    }

    /// The N of `d`'s `@align(N)`, or 0 when it has none (or an invalid one).
    pub static fn align_of(d: *Decl?, local: *ImmediateTable? = null) -> u64 {
        return AttrFacts::align_value(
            AttrFacts::find(d, LangAttrs::align(), local),
        )
    }

    /// The C++ attribute a record definition carries between its class-key
    /// and its name, with its trailing space, or "". GNU `aligned`, not
    /// `alignas`, for `@align(N)`: both raise the alignment to N, but
    /// `alignas` below the natural alignment is ill-formed C++, where
    /// Kairo's `@align` is a minimum (max(N, natural)). With `@packed` the
    /// two combine as clang's `packed, aligned(N)`: members at alignment 1,
    /// the record at N. `@relocatable` is `trivial_abi` in the same list,
    /// the GNU spelling of `[[clang::trivial_abi]]`, unless `ms_abi`: the
    /// Microsoft C++ ABI passes a record with no copy constructor through
    /// memory whatever the attribute says, so clang drops it there from
    /// every record that holds a move-only `@relocatable` one, with a
    /// warning per record. The record is relocatable on those targets by
    /// its marker alone (LowerTargets::relocatable_marker). A class whose
    /// own vtable pointer `@pack(N)` caps (ClassDecl::pack_vptr) is `packed,
    /// aligned(N)`: `packed` takes the pointer to 1, and its fields, each
    /// stamped with its alignment, to theirs.
    pub static fn record_attr(d: *Decl, ms_abi: bool) -> string {
        var list: string = ""
        var n            = AttrFacts::align_of(d)
        var *cd?         = dyn_cast<ClassDecl>(d)
        var vptr         = cd != &null && unwrap!(cd)->pack_vptr
        if vptr && AttrFacts::pack_of(d) > n {
            n = AttrFacts::pack_of(d)
        }

        if vptr || AttrFacts::is_packed(d) {
            list = "packed"
        }

        if n != 0 {
            if !list.is_empty() {
                list += ", "
            }

            list += f"aligned({n})"
        }

        if AttrFacts::is_relocatable(d) && !ms_abi {
            if !list.is_empty() {
                list += ", "
            }

            list += "trivial_abi"
        }

        if list.is_empty() {
            return ""
        }

        return "__attribute__((" + list + ")) "
    }

    /// The C++ attribute leading a field or variable declaration, with its
    /// trailing space, or "". GNU `aligned` for the reason record_attr gives.
    pub static fn decl_align_attr(d: *Decl, local: *ImmediateTable? = null) -> string {
        var n = AttrFacts::align_of(d, local)
        if n == 0 {
            return ""
        }

        return f"__attribute__((aligned({n}))) "
    }

    /// The C++ attribute that gives field `f` of record `owner`, its type
    /// spelled `ty`, the alignment `owner`'s `@pack(N)` leaves it, with its
    /// trailing space, or "" where Sema stamped none (FieldDecl::pack_align):
    /// `packed` takes the field to 1 and `aligned` back up, the alignment
    /// `#pragma pack(N)` gives it on both C++ ABIs.
    pub static fn pack_cap_attr(f: *FieldDecl, owner: *Decl, const ty: string) -> string {
        if f->pack_align == 0 {
            return ""
        }

        var n = if (f->pack_align == pack_align_by_type()) => (AttrFacts::capped_align(
                    ty,
                    owner,
                ))
                else => f"{f->pack_align}"
        return f"__attribute__((packed, aligned({n}))) "
    }

    /// The C++ `alignof(ty)`, at most the cap `owner` puts on its members.
    pub static fn capped_align(const ty: string, owner: *Decl?) -> string {
        var a = "alignof(" + ty + ")"
        var n = AttrFacts::member_cap(owner)
        if n == 0 {
            return a
        }

        return f"({a} < {n} ? {a} : {n})"
    }

    /// ` : N` after field `f`'s declarator for its `@fieldwidth(N)`, or "".
    pub static fn bitfield_suffix(f: *Decl) -> string {
        var n = AttrFacts::bitfield_of(f)
        if n == 0 {
            return ""
        }

        return f" : {n}"
    }
}
