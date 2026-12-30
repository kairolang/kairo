/// --- The Kairo Project ------------------- Sema/Check/FieldOrderLint.k --- ///
///
/// Warn when a record's stored field order wastes padding that another
/// order removes and the compiler may not pick that order itself, and
/// name the order.
///
///   \detail
///     A struct, class or enum variant payload is laid out field by field,
///     each at its alignment. A field after a narrower one can leave a gap:
///
///         struct S { var a: u8; var b: u64; var c: u8 }   // 24 bytes as declared
///
///     The compiler stores the fields of most records in the order that
///     leaves the least padding (EnumLayoutQuery::field_plan, payload_order;
///     `S` above is stored b, a, c: 16 bytes), so such a record needs no
///     warning. Some records keep an order the compiler may not change:
///     one with `@align` on it or on a field, one with a field whose
///     default runs code or whose type has a constructor or a destructor
///     (no field crosses it), or a field the order is not decided over (an
///     ADT, a `T?` that is no pointer), and an enum payload with a field
///     that is not plain bytes. Where such a record,
///     as stored, is larger than its fields in the order
///     field_order_pick gives them when all may move, the warning says
///     both sizes and its note lists that order:
///
///         'S' is 24 bytes; ordered by alignment it would be 16
///         note: order the fields b, a, c
///
///     Both orders come from the one picker the layout uses
///     (Optimize/FieldOrder.k), and the stored order from the one plan
///     every emitter reads, so the warning measures the record as it is
///     laid out.
///
///     Both sizes are multiples of the record's alignment, so any saving
///     is at least one alignment step; padding the better order only moves
///     (`{u8, u64}` is 16 bytes either way) is no saving and is silent.
///
///     An ADT variant's payload whose tag sits in the payloads' common
///     prefix starts after the tag (EnumLayoutQuery::payload_start), so
///     every order is measured from there.
///
///     An enum is as large as its widest payload, so a payload is reported
///     only when reordering lowers that maximum: each payload wider than
///     the smallest maximum the better orders reach is reported, and a
///     narrower payload whose own size would drop is not.
///
///   \par -Wfield-order
///     Reports every record whose declared order wastes padding, the ones
///     the compiler stores in a better order too: for those the warning
///     says the declared size and the stored one, and its note the stored
///     order.
///
///         'S' is 24 bytes in declaration order; its fields are stored reordered, in 16
///         note: stored in the order b, a, c
///
///   \par What is NOT warned
///     - A union: its members overlap; order is no layout.
///     - `@packed`: the record has no padding.
///     - An FFI record (`ffi "c"` / `ffi "c++"`, or one imported from a
///       header): its order is the C or C++ declaration's.
///     - A generic record or enum, and a pack-expanded variant: field
///       sizes depend on the arguments.
///     - A class with a base or a virtual method: only clang lays those
///       out (EnumLayoutQuery's layout twins).
///     - A record with a field whose size the compiler does not compute
///       (a C++ type, a union, an instance of a generic record); for an
///       enum, any payload with such a field, since the enum's size is
///       then unknown.
///     - Records the compiler mints (ADT layouts, tuples, closures).
///     - A forward declaration: its definition is the one reported.
///     - Library code (SemaContext::in_library): no user can reorder it.
///
///   The warning is OPT003W, its note OPT003N.
///
///   \par A reordered struct at an `ffi "c"` signature
///     C reads a struct's fields in declared order, so a struct stored in
///     another order is an error (SC394E) as a parameter or the return of
///     an `ffi "c"` function, by value or through any number of pointers,
///     and so is a struct holding one by value at any depth (through fields,
///     fixed arrays and `?`; a pointer field is only an address). The note
///     is at the reordered record, and the fix-it puts `@layout(declared)`
///     on it. Unlike the warning, this holds in library code too, and the
///     ffi declarations are reached through `ffi` blocks and modules.
///
///   \par A record C cannot take by value
///     C passes a struct as its bytes. A record that is not relocatable
///     (LifecycleFacts::relocatable: a destructor, a transfer constructor
///     with a body or deleted, a virtual method, or a base or field with
///     one) is passed by address, so as a parameter or the result of an
///     `ffi "c"` function it is an error (SC516E). The same holds for the
///     signature of a function pointer such a function takes or returns, and
///     of a raw one in a field of an `ffi "c"` struct. A pointer, a
///     reference and `@relocatable` are fine. The notes follow the fields
///     and bases down to the declaration that decides.
///     The Microsoft C++ ABI passes some `@relocatable` records by address
///     too (no_c_value_form); they are refused on its targets.
///
///   \par `@layout(c)`
///     A struct marked `@layout(c)` keeps declared order (the layout reads
///     the attribute), and each of its fields must be trivial, copied and
///     destroyed as bytes: EnumLayoutQuery::trivial, the answer the layout
///     itself keys on. A field that is not is SC397E at the field, with a
///     note at the attribute. So is a field holding by value a record
///     stored in another order (the SC394E question), since C would read it
///     at the wrong offsets, and a field whose type only an instance knows
///     (a generic parameter's): the marker asserts plain data where it is
///     written. Checked here because the answer needs the lifecycle facts,
///     which AttributeCheck runs before.
///
///   \par A union's fields
///     Each field of a union must be trivial by the same answer: a union
///     never knows which field is live, so a field whose copy or
///     destruction runs code is an error at the field (SC481E), whether or
///     not a value is ever made. A field whose type only an instance knows
///     is not judged here.
///
///   Phase: after the lowerings and EnumLayoutQuery::sweep, so every ADT
///   is laid out and every `T?` has its record; it reads only the
///   declarations the user wrote.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    dc_of,
    decl_generic_params,
    decl_is_imported,
    decl_is_instance,
    decl_name,
    decl_name_tok,
    variant_stored_payload,
}
import AST::LangItems::LangAttrs
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    dyn_cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FFIBlockDecl,
    FieldDecl,
    FunctionDecl,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::DeclStmt
import AST::Node::Types::{
    FixedArrayType,
    FunctionPointerType,
    PointerType,
    strip_nullables,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import AST::ZeroSized::plain_enum_zero_sized
import Diagnostic::Code::DiagCode
import Diagnostic::DiagBuilder::DiagBuilder
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Optimize::EnumLayout::{
    EnumLayoutQuery,
    stored_positions,
}
import Optimize::FieldOrder::{
    field_free,
    field_order_declared,
    field_order_pick,
    field_order_size,
}
import Sema::Check::ClassLifecycle::{
    CValueAt,
    LifecycleTri,
    lifecycle_of,
    no_c_value_form,
    no_c_value_why,
}
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::Token::Token

/// The pass. Read-only: emits diagnostics, writes nothing to the AST.
/// Why a zero-sized type cannot cross a C signature by value: the tail of
/// SC369E's message after "has type 'T', which ", for `@export` and
/// `ffi "c"` alike.
pub fn zst_not_c_why() -> string {
    return "is zero-sized, and C has no zero-sized type both sides agree on: ISO C has none, GNU C gives an empty struct 0 bytes and C++ gives it 1; pass a pointer to it, or leave it out"
}

/// SC369E's fix when `t` is a zero-sized plain enum: `derives u8` gives it
/// a byte C takes. Nothing for any other type.
pub fn zst_enum_c_fix(b: *DiagBuilder, t: *Type?) {
    if t == &null || t->canonical == &null {
        return
    }

    var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(t->canonical))
    var *en? = if (rt != &null) => (dyn_cast_if_present<EnumDecl>(rt->decl)) else => &null
    if en == &null || !plain_enum_zero_sized(en) {
        return
    }

    var nm = decl_name(en)
    b->insert(
        en->name.range.end,
        " derives u8",
        f"store '{nm}' in a byte with 'derives u8'",
    )

    b->note(
        en->name.range.start,
        f"'{nm}' has one variant and no 'derives', so it stores no byte",
    )->child_first(en->name.range)
}

/// The declarations written in the statements of one function: a record, an
/// enum, a union or a function declared in its body, at any block depth and
/// inside its closures. Each one's own members are the walk's, so the scan
/// stops at it; a local variable is no declaration scope and is looked
/// through.
pub class LocalDecls derives RecursiveASTVisitor<LocalDecls> {
    pub var found: [*Decl]

    fn LocalDecls(self) { }

    fn visit_decl_stmt(self, n: *DeclStmt) -> bool {
        if is_null_addr(n) || is_null_addr(n->decl) || n->decl->is_poisoned() {
            return true
        }

        if dyn_cast<VariableDecl>(n->decl) != &null {
            return true
        }

        self.found.push(n->decl)
        return false
    }
}

pub class FieldOrderLint {
    pub var  sc: *SemaContext
    priv var _q: EnumLayoutQuery
    /// -Wfield-order: the records the compiler reorders itself are
    /// reported too.
    priv var _all: bool = false
    /// OPT003W is reported: not in library code, which no user reorders.
    priv var _lint: bool = false

    fn FieldOrderLint(self, sc: *SemaContext) {
        self.sc = sc
        self._q = EnumLayoutQuery(sc)
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        var *ci = self.sc->ctx->ci
        self._lint = !self.sc->in_library()
        self._all  = !is_null_addr(ci) && ci->diag.wfield_order
        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            if item.kind == TopLevelKind::Decl {
                self._walk(item.as_decl())
            }
        }
    }

    priv fn _walk(self, d: *Decl?) {
        if d == &null || d->is_poisoned() {
            return
        }

        var *fd? = dyn_cast<FunctionDecl>(d)
        if fd != &null {
            self._check_ffi_c(fd)
            self._walk_locals(unwrap!(fd))
            return
        }

        var *fb? = dyn_cast<FFIBlockDecl>(d)
        if fb != &null {
            for var i: usize = 0; i < fb->body.size(); ++i {
                self._walk(fb->body[i])
            }

            return
        }

        var *sd? = dyn_cast<StructDecl>(d)
        var *cd? = dyn_cast<ClassDecl>(d)
        var *en? = dyn_cast<EnumDecl>(d)
        if sd != &null && sd->is_ffi_c() && !decl_is_imported(d) {
            self._check_ffi_c_fields(unwrap!(sd))
        }

        if sd != &null && AttrFacts::layout_is_c(sd) {
            self._check_layout_c(unwrap!(sd))
        }

        var *ud? = dyn_cast<UnionDecl>(d)
        if ud != &null && !decl_is_imported(d) {
            self._check_union(unwrap!(ud))
        }

        if self._lint {
            if sd != &null && !sd->has_ffi_linkage() && !sd->is_adt_payload {
                self._check_record(d, sd->name)
            } else if cd != &null && !cd->has_ffi_linkage() {
                self._check_record(d, cd->name)
            } else if en != &null {
                self._check_enum(en)
            }

            self._check_packed(unwrap!(d))
        }

        var *dc? = dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._walk(*dc->dc_decls.get(i))
        }
    }

    /// What `f`'s body declares: a record there is judged as one at file
    /// scope.
    priv fn _walk_locals(self, f: *FunctionDecl) {
        var scan = LocalDecls()
        scan.dispatch_decl(f)
        for var i: usize = 0; i < scan.found.size(); ++i {
            self._walk(scan.found[i])
        }
    }

    /// SC397E for each field of the `@layout(c)` struct `sd` that is not
    /// plain data: not trivial, of a type only an instance knows, or
    /// holding a reordered record by value. A static field is no part of
    /// the layout.
    priv fn _check_layout_c(self, sd: *StructDecl) {
        var *attr? = AttrFacts::find(sd, LangAttrs::layout())
        var sn     = self.sc->ctx->get_spelling(sd->name)
        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if is_null_addr(f) || f->is_static() || f->type_ == &null {
                continue
            }

            var nm          = self.sc->ctx->get_spelling(f->name)
            var tri         = self._q.trivial(f->type_)
            var bad: *Decl? = null
            if tri == LifecycleTri::Yes {
                bad = self._reordered_in(f->type_, 0)
            }

            var why = ""
            if tri == LifecycleTri::No {
                why = "is not trivial: copying or destroying its type runs code, and '@layout(c)' keeps only plain data"
            } else if tri == LifecycleTri::Unknown && self._dependent(f->type_) {
                why = "has a type only an instance knows, and '@layout(c)' asserts plain data where it is written"
            } else if bad != &null {
                var bn = decl_name(bad)
                why = f"holds '{bn}', which stores its fields in another order than it declares them, and '@layout(c)' keeps the C layout at every depth"
            } else {
                continue
            }

            var at = unwrap!(f->type_)->range
            if !at.is_valid() {
                at = f->name.range
            }

            var b = self.sc->diag->report(
                DiagID::SC397E,
                at.start,
                f"field '{nm}' of '{sn}' {why}",
            )

            b.first(at)
            if bad != &null {
                var bn = decl_name(bad)
                b.insert(
                    unwrap!(bad)->range.start,
                    "@layout(declared) ",
                    f"store '{bn}' in declared order with '@layout(declared)'",
                )
            }

            if attr != &null {
                b.note(
                    DiagCode(DiagID::SC397N),
                    unwrap!(attr)->range.start,
                    f"'{sn}' is marked '@layout(c)' here; '@layout(declared)' keeps declared order with any fields",
                )->child_first(unwrap!(attr)->range)
            }

            b.emit()
        }
    }

    /// SC481E for each field of the union `ud` that is not trivial: a union
    /// never knows which field is live, so nothing could copy or destroy
    /// one that runs code. A field whose type only an instance knows is
    /// left to the instance.
    priv fn _check_union(self, ud: *UnionDecl) {
        var un = if (ud->is_anonymous) => ("the anonymous union")
                 else => f"union '{self.sc->ctx->get_spelling(ud->name)}'"
        for var i: usize = 0; i < ud->fields.size(); ++i {
            var *f = ud->fields[i]
            if is_null_addr(f) || f->is_static() || f->is_eval() || f->type_ == &null {
                continue
            }

            if self._q.trivial(f->type_) != LifecycleTri::No {
                continue
            }

            var at = unwrap!(f->type_)->range
            if !at.is_valid() {
                at = f->name.range
            }

            var nm = self.sc->ctx->get_spelling(f->name)
            var tn = TypeUtil(self.sc).str(unwrap!(f->type_)->canonical)
            var b = self.sc->diag->report(
                DiagID::SC481E,
                at.start,
                f"field '{nm}' of {un} has type '{tn}', which is not trivially copyable: copying or destroying it runs code, and a union does not track which field is live; an enum with payloads does",
            )

            b.first(at)
            var *rt? = dyn_cast_if_present<RecordType>(canon_unqual(unwrap!(f->type_)->canonical))
            if rt != &null && rt->decl != &null && unwrap!(rt->decl)->range.is_valid() {
                b.note(unwrap!(rt->decl)->range.start, f"'{tn}' is declared here")->child_first(
                    unwrap!(rt->decl)->range,
                )
            }

            b.emit()
        }
    }

    /// `t` names a generic parameter, or an instance of one, so only an
    /// instance knows its fields.
    priv fn _dependent(self, t: *Type?) -> bool {
        var *c? = canon_unqual(unwrap!(t)->canonical)
        return c != &null && (c->is_dependent() || c->is_instantiation_dependent())
    }

    /// The record C would read at other offsets than declared in a value
    /// of type `t`: the struct or class `t` is, or one it holds by value at
    /// any depth (through fixed arrays, `?` and fields), stored in another
    /// order than it declares (EnumLayoutQuery::field_plan). Null when every
    /// record in it keeps declared order. A pointer is only an address, so
    /// it is not followed. SC394E and `@layout(c)` both ask this.
    priv fn _reordered_in(self, t: *Type?, depth: u32) -> *Decl? {
        if t == &null || unwrap!(t)->canonical == &null || depth > 64 {
            return &null
        }

        var *c?  = canon_unqual(strip_nullables(unwrap!(t)->canonical))
        var *fa? = dyn_cast_if_present<FixedArrayType>(c)
        while fa != &null {
            c  = canon_unqual(strip_nullables(fa->element))
            fa = dyn_cast_if_present<FixedArrayType>(c)
        }

        var *rt? = dyn_cast_if_present<RecordType>(c)
        if rt == &null {
            return &null
        }

        return self._reordered_record(rt->decl, depth)
    }

    /// _reordered_in for the record `d` itself.
    priv fn _reordered_record(self, d: *Decl?, depth: u32) -> *Decl? {
        var plan = self._q.field_plan(d)
        if plan.reordered {
            var *rep? = NameLookup::representative(d)
            if rep != &null {
                return rep
            }

            return d
        }

        for var i: usize = 0; i < plan.fields.size(); ++i {
            var *r? = self._reordered_in(plan.fields[i]->type_, depth + 1)
            if r != &null {
                return r
            }
        }

        return &null
    }

    /// SC394E for each parameter and the return of `ffi "c"` function `f`
    /// that hands C a struct stored in another order than declared; SC369E
    /// when `f` is generic, since C has no template to declare.
    priv fn _check_ffi_c(self, f: *FunctionDecl) {
        if !f->is_ffi_c() || decl_is_imported(f) {
            return
        }

        var who = f"'ffi \"c\"' function '{decl_name(f)}'"
        var gps = decl_generic_params(f)
        if gps.size() > 0 {
            var b = self.sc->diag->report(
                DiagID::SC369E,
                gps[0]->range.start,
                f"{who} cannot be generic: a C function is one symbol, and a generic function is one per instance",
            )

            b.first(gps[0]->range)
            b.emit()
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !is_null_addr(p) {
                self._check_ffi_c_type(p->type_)
                if p->mode == ParamMode::Value && !p->is_self {
                    self._zst_not_c(
                        p->type_,
                        p->range,
                        f"parameter '{TypeUtil(self.sc).decl_name(p)}' of {who} has type",
                    )

                    self._no_value_form(
                        p->type_,
                        p->range,
                        f"parameter '{TypeUtil(self.sc).decl_name(p)}' of {who} has type",
                        CValueAt::Param,
                    )
                }

                self._check_ffi_c_fn_ptr(p->type_, p->range, who)
            }
        }

        self._check_ffi_c_type(f->return_type)
        if f->return_type != &null && !TypeUtil(self.sc).is_void(unwrap!(f->return_type)->canonical) {
            self._zst_not_c(f->return_type, f->range, f"{who} returns")
            self._no_value_form(
                f->return_type,
                f->range,
                f"{who} returns",
                CValueAt::Result,
            )

            self._check_ffi_c_fn_ptr(f->return_type, f->range, who)
        }
    }

    /// The fields of the `ffi "c"` struct `sd` that C would lay out
    /// differently: a zero-sized one (SC369E).
    priv fn _check_ffi_c_fields(self, sd: *StructDecl) {
        for var i: usize = 0; i < sd->fields.size(); ++i {
            var *f = sd->fields[i]
            if !is_null_addr(f) && !f->is_static() {
                self._zst_not_c(
                    f->type_,
                    f->range,
                    f"field '{decl_name(f)}' of 'ffi \"c\"' struct '{decl_name(sd)}' has type",
                )

                self._check_ffi_c_fn_ptr(
                    f->type_,
                    f->range,
                    f"'ffi \"c\"' struct '{decl_name(sd)}'",
                )
            }
        }
    }

    /// SC369E when `t`, written at `at`, is zero-sized: `lead` says what
    /// has it ("parameter 'a' of ... has type").
    priv fn _zst_not_c(self, t: *Type?, at_in: SourceRange, const lead: string) {
        if t == &null || !self._q.is_zero_sized(t) {
            return
        }

        var at = if (unwrap!(t)->range.is_valid()) => (unwrap!(t)->range) else => at_in
        var ts = TypeUtil(self.sc).str(unwrap!(t)->canonical)
        var b = self.sc->diag->report(
            DiagID::SC369E,
            at.start,
            lead.copy() + f" '{ts}', which " + zst_not_c_why(),
        )

        b.first(at)
        zst_enum_c_fix(&b, t)
        b.emit()
    }

    /// SC516E when `t`, written at `at`, is passed by address where C takes
    /// a value: `lead` as for _zst_not_c. `t` may be a canonical type.
    priv fn _no_value_form(self,
                           t:          *Type?,
                           at_in:      SourceRange,
                           const lead: string,
                           place:      CValueAt) {
        if t == &null || !no_c_value_form(self.sc, unwrap!(t)->canonical, place) {
            return
        }

        var at = if (unwrap!(t)->range.is_valid()) => (unwrap!(t)->range) else => at_in
        self._report_no_value_form(unwrap!(t)->canonical, at, lead, place)
    }

    priv fn _report_no_value_form(self,
                                  t:          *Type?,
                                  at:         SourceRange,
                                  const lead: string,
                                  place:      CValueAt) {
        var tu = TypeUtil(self.sc)
        var ts = tu.str(t)
        var b = self.sc->diag->report(
            DiagID::SC516E,
            at.start,
            lead.copy() + f" '{ts}', which has no by-value form in the C ABI; use a pointer to it, or declare the function 'ffi \"c++\"'",
        )

        b.first(at)

        // One note per level, down to the declaration that decides: 'Holds'
        // for its field, then the field's type for its destructor. The bound
        // is _reordered_in's.
        var c:   *Type? = canon_unqual(t)
        var cls: *Decl? = null            // a base, which has no type node.
        var pos         = at
        for var depth: u32 = 0; depth <= 64; ++depth {
            var f = if (cls != &null) => (lifecycle_of(self.sc)->facts_of(cls)->copy())
                    else => lifecycle_of(self.sc)->facts_of_type(c)
            // The first is why it is here; below it only what a part passes on.
            if f.relocatable != LifecycleTri::No && depth > 0 {
                break
            }

            var name = if (cls != &null) => (decl_name(cls)) else => tu.str(c)
            var *by? = f.not_relocatable_at
            var rt: *RecordType? = if (cls != &null) => (&null)
                                   else => (dyn_cast_if_present<RecordType>(c))
            if by == &null && rt != &null && !tu.is_tuple(c) {
                by = rt->decl
            }

            if by != &null {
                var nt = decl_name_tok(by).range
                pos = if (nt.is_valid()) => (nt) else => unwrap!(by)->range
            }

            b.note(
                DiagCode(DiagID::SC516N),
                pos.start,
                f"'{name}' is not passed as its bytes: {no_c_value_why(self.sc, &f, place)}",
            )->child_first(pos)

            var *fd? = dyn_cast_if_present<FieldDecl>(f.not_relocatable_at)
            if fd != &null && fd->type_ != &null {
                cls = &null
                c   = canon_unqual(unwrap!(fd->type_)->canonical)
                continue
            }

            cls = dyn_cast_if_present<ClassDecl>(f.not_relocatable_at)
            if cls == &null {
                break
            }
        }

        b.emit()
    }

    /// SC516E for each value parameter and the result of the raw function
    /// pointer `t` is or points to: C calls through it, or is called. `who`
    /// names the declaration `t` is written in, at `at`.
    priv fn _check_ffi_c_fn_ptr(self, t: *Type?, at_in: SourceRange, const who: string) {
        var *fp? = dyn_cast_if_present<FunctionPointerType>(self._passed(t))
        if fp == &null || !fp->is_raw {
            return
        }

        var at   = if (unwrap!(t)->range.is_valid()) => (unwrap!(t)->range) else => at_in
        var what = f"the function pointer '{TypeUtil(self.sc).str(fp)}' of {who}"
        for var i: usize = 0; i < fp->params.size(); ++i {
            if fp->modes[i] == ParamMode::Value
                && no_c_value_form(self.sc, fp->params[i], CValueAt::Param) {
                self._report_no_value_form(
                    fp->params[i],
                    at,
                    f"{what} takes",
                    CValueAt::Param,
                )
            }
        }

        if no_c_value_form(self.sc, fp->return_type, CValueAt::Result) {
            self._report_no_value_form(
                fp->return_type,
                at,
                f"{what} returns",
                CValueAt::Result,
            )
        }
    }

    /// What `t` is, or points to through pointers and `?`: what an
    /// `ffi "c"` signature hands C by value or by address.
    priv fn _passed(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *cur? = canon_unqual(strip_nullables(unwrap!(t)->canonical))
        var *pt?  = dyn_cast_if_present<PointerType>(cur)
        while pt != &null {
            cur = canon_unqual(strip_nullables(pt->pointee))
            pt  = dyn_cast_if_present<PointerType>(cur)
        }

        return cur
    }

    /// The struct _passed gives. Null for any other type.
    priv fn _passed_struct(self, t: *Type?) -> *StructDecl? {
        var *rt? = dyn_cast_if_present<RecordType>(self._passed(t))
        if rt == &null {
            return &null
        }

        return dyn_cast_if_present<StructDecl>(rt->decl)
    }

    priv fn _check_ffi_c_type(self, t: *Type?) {
        var *sd? = self._passed_struct(t)
        if sd == &null {
            return
        }

        // the definition: a forward declaration has neither the fields nor
        // the place the attribute goes
        var *bad? = self._reordered_record(sd, 0)
        if bad == &null {
            return
        }

        var def: *Decl? = NameLookup::representative(sd)
        if def == &null {
            def = sd
        }

        var nm = decl_name(bad)
        var at = unwrap!(t)->range
        var msg = f"'{nm}' stores its fields in another order than it declares them, so it cannot cross an "
        if def != bad {
            var on = decl_name(def)
            msg = f"'{on}' holds '{nm}', which stores its fields in another order than it declares them, so '{on}' cannot cross an "
        }

        msg.push_string("'ffi \"c\"' signature: C reads them in declared order")
        var b = self.sc->diag->report(DiagID::SC394E, at.start, msg)

        b.first(at)
        b.insert(
            unwrap!(bad)->range.start,
            "@layout(declared) ",
            f"store '{nm}' in declared order with '@layout(declared)'",
        )

        var nt = decl_name_tok(bad).range
        b.note(
            DiagCode(DiagID::SC394N),
            nt.start,
            f"'{nm}' is declared here, and its fields are reordered to leave less padding",
        )->child_first(nt)

        b.emit()
    }

    /// Each field's alignment raised to its own `@align`, as the layout
    /// raises it (EnumLayoutQuery::_record_extent).
    priv fn _field_aligns(self, const fields: [*FieldDecl], @inout aligns: [u64]) {
        for var i: usize = 0; i < fields.size(); ++i {
            var fal = AttrFacts::align_of(unsafe (fields[i] as *Decl))
            if fal > aligns[i] {
                aligns[i] = fal
            }
        }
    }

    /// SC518W for the `@packed` record `d`; a generic one is judged at each
    /// instance (EnumLayoutQuery::sweep)
    priv fn _check_packed(self, d: *Decl) {
        if !AttrFacts::is_packed(d)
            || d->is_implicit
            || decl_is_imported(d)
            || decl_is_instance(d)
            || decl_generic_params(d).size() > 0
            || NameLookup::representative(d) != d {
            return
        }

        var *t? = self.sc->types->record(d, &null)
        if t != &null {
            // a field may be an instance
            var q = EnumLayoutQuery(self.sc)
            q.instances = true
            q.report_unpacked(unwrap!(t), SourceRange())
        }
    }

    priv fn _check_record(self, d: *Decl, name: Token) {
        if d->is_implicit || decl_is_imported(d) || !name.range.is_valid() {
            return
        }

        // The definition is reported, once; a forward declaration of it
        // would measure the same fields under the wrong name and attributes.
        if NameLookup::representative(d) != d {
            return
        }

        // A packed record has no padding to save; one with `@pack(N)` or a
        // bit-field is laid out as its attributes ask, in declared order.
        if AttrFacts::custom_packing(d) {
            return
        }

        var fields: [*FieldDecl]
        var sizes:  [u64]
        var aligns: [u64]
        if !self._q.record_fields(d, &fields, &sizes, &aligns) {
            return
        }

        self._field_aligns(fields, &aligns)
        var want = AttrFacts::align_of(d)
        var plan = self._q.field_plan(d)
        var nm   = self.sc->ctx->get_spelling(name)
        self._judge(
            f"'{nm}'",
            name.range,
            fields,
            sizes,
            aligns,
            0,
            if (want > 1) => (want) else => 1,
            plan.order,
        )
    }

    priv fn _check_enum(self, en: *EnumDecl) {
        if !en->is_adt || en->is_implicit || en->has_ffi_linkage() || decl_is_imported(en) {
            return
        }

        if decl_generic_params(en).size() > 0 {
            return
        }

        if NameLookup::representative(en) != en {
            return
        }

        if AttrFacts::is_packed(en) || AttrFacts::align_of(en) != 0 {
            return
        }

        var start: u64 = 0
        var sal:   u64 = 1
        if !self._q.payload_start(en, &start, &sal) {
            return
        }

        // The enum is as large as its widest payload, so a payload's better
        // order pays only when it lowers that maximum. Every payload is
        // measured first, as stored and in its best order; one whose size
        // the compiler does not compute leaves the enum's size unknown.
        // Under -Wfield-order the declared order is what is measured.
        var was_of:     [u64]
        var widest:     u64   = 0
        var widest_now: u64   = 0
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v                   = en->variants[i]
            var fields: [*FieldDecl]
            var sizes:  [u64]
            var aligns: [u64]
            if !self._payload(v, &fields, &sizes, &aligns) {
                return
            }

            var as_is = if (self._all) => (field_order_declared(fields.size()))
                        else => self._stored(v, fields)
            var was = field_order_size(as_is, sizes, aligns, start, sal)
            var now = was
            if self._may_gain(fields.size(), start) && !self._pinned(fields) {
                var size = field_order_size(
                    self._best(sizes, aligns, start),
                    sizes,
                    aligns,
                    start,
                    sal,
                )

                if size < now {
                    now = size
                }
            }

            was_of.push(was)
            if was > widest {
                widest = was
            }

            if now > widest_now {
                widest_now = now
            }
        }

        if widest_now >= widest {
            return
        }

        // Each payload wider than the smallest reachable maximum has to be
        // reordered for the enum to shrink; a narrower one is left alone.
        var enm = self.sc->ctx->get_spelling(en->name)
        for var i: usize = 0; i < en->variants.size(); ++i {
            if was_of[i] <= widest_now {
                continue
            }

            var *v                   = en->variants[i]
            var fields: [*FieldDecl]
            var sizes:  [u64]
            var aligns: [u64]
            if !self._payload(v, &fields, &sizes, &aligns) {
                return
            }

            var vnm = self.sc->ctx->get_spelling(v->name)
            self._judge(
                f"the payload of '{enm}::{vnm}'",
                v->name.range,
                fields,
                sizes,
                aligns,
                start,
                sal,
                self._stored(v, fields),
            )
        }
    }

    /// A payload field asks for a layout of its own.
    priv fn _pinned(self, const fields: [*FieldDecl]) -> bool {
        for var i: usize = 0; i < fields.size(); ++i {
            if AttrFacts::align_of(unsafe (fields[i] as *Decl)) != 0 {
                return true
            }
        }

        return false
    }

    /// The order `v`'s payload struct stores `fields` (its payload, as
    /// declared) in, as positions in `fields`.
    priv fn _stored(self, v: *EnumVariantDecl, const fields: [*FieldDecl]) -> [usize] {
        var out = stored_positions(fields, variant_stored_payload(v))
        if out.size() != fields.size() {
            return field_order_declared(fields.size())
        }

        return out
    }

    /// A variant's payload fields with their sizes and alignments; false
    /// for a variant the layout cannot be computed for (poisoned, a pack
    /// expansion, a field of a type the compiler does not size).
    priv fn _payload(self,
                     v:      *EnumVariantDecl?,
                     fields: *[*FieldDecl],
                     sizes:  *[u64],
                     aligns: *[u64]) -> bool {
        if v == &null || v->is_poisoned() || v->is_pack_expansion {
            return false
        }

        for var j: usize = 0; j < v->payload.size(); ++j {
            var *f      = v->payload[j]
            var fs: u64 = 0
            var fa: u64 = 0
            if is_null_addr(f) || !self._q.size_of(f->type_, &fs, &fa) {
                return false
            }

            fields->push(f)
            sizes->push(fs)
            aligns->push(fa)
        }

        return true
    }

    /// Whether any order can beat the declared one. From offset 0, two
    /// fields have one gap at most, and either order keeps it: the
    /// narrower one's padding moves to the end. Behind a tag, two can
    /// gain: `{y: u64, x: u8}` after a u8 tag is 24 bytes, x first 16.
    priv fn _may_gain(self, n: usize, start: u64) -> bool {
        return n >= 3 || (n == 2 && start > 0)
    }

    /// The order the warning suggests: the one the layout picks for these
    /// fields when every one of them may move (field_order_pick).
    priv fn _best(self, const sizes: [u64], const aligns: [u64], start: u64) -> [usize] {
        var kinds: [u8]
        for var i: usize = 0; i < sizes.size(); ++i {
            kinds.push(field_free())
        }

        return field_order_pick(kinds, sizes, aligns, start)
    }

    priv fn _names(self, const fields: [*FieldDecl], const order: [usize]) -> string {
        var list = ""
        for var i: usize = 0; i < order.size(); ++i {
            if i > 0 {
                list.push_string(", ")
            }

            list.push_string(self.sc->ctx->get_spelling(fields[order[i]]->name))
        }

        return list
    }

    /// `stored`: the order the fields are stored in, as positions in
    /// `fields`.
    priv fn _judge(self,
                   const what:   string,
                   name:         SourceRange,
                   const fields: [*FieldDecl],
                   const sizes:  [u64],
                   const aligns: [u64],
                   start:        u64,
                   sal:          u64,
                   const stored: [usize]) {
        if !self._may_gain(fields.size(), start) {
            return
        }

        var better = self._best(sizes, aligns, start)
        var was = field_order_size(
            field_order_declared(fields.size()),
            sizes,
            aligns,
            start,
            sal,
        )

        var held = field_order_size(stored, sizes, aligns, start, sal)
        var now  = field_order_size(better, sizes, aligns, start, sal)
        var *f0  = fields[0]
        if held > now {
            // The stored order still wastes padding the compiler may not
            // remove itself.
            var b = self.sc->diag->report(
                DiagID::OPT003W,
                name.start,
                f"{what} is {held} bytes; ordered by alignment it would be {now}",
            )

            var list = self._names(fields, better)
            b.first(
                name,
                f"{held - now} bytes smaller with the fields reordered",
            )

            b.note(
                DiagCode(DiagID::OPT003N),
                f0->name.range.start,
                f"order the fields {list}",
            )->child_first(f0->name.range)

            b.emit()
            return
        }

        if !self._all || held >= was {
            return
        }

        var b = self.sc->diag->report(
            DiagID::OPT003W,
            name.start,
            f"{what} is {was} bytes in declaration order; its fields are stored reordered, in {held}",
        )

        var list = self._names(fields, stored)
        b.first(name, f"{was - held} bytes saved by the stored order")
        b.note(
            DiagCode(DiagID::OPT003N),
            f0->name.range.start,
            f"stored in the order {list}",
        )->child_first(f0->name.range)

        b.emit()
    }
}
