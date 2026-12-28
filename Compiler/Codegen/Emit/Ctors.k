/// --- The Kairo Project ------------------------- Codegen/Emit/Ctors.k --- ///
///
///   EmitIR, part: constructors. The four definitions of a constructor
///   CtorInitCheck split (the slot record, S_pre, the slot constructor and the
///   public one; EmitIR.k's header has the shape), the slots S_pre reads and
///   writes, and a constructor's mem-initializer list: base initializers first,
///   each naming the base edge it initializes.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::DeclFacts::{
    decl_fields,
    decl_pattern,
    decl_stored_fields,
}
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_has_atomic,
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
    DestructiveFact,
    FieldDecl,
    FunctionDecl,
    VariableDecl,
}
import AST::Node::Expressions::CallExpr
import AST::Node::PrimaryExpressions::ChainExpr
import AST::Node::Statements::{
    CompoundStmt,
    ExpressionStmt,
}
import Codegen::Emit::Calls
import Codegen::Emit::Convert
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Stmts
import Codegen::Plan::EmitPlan::plan_dm_type_fact
import Codegen::Spell::Spell::Speller
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

extend EmitIR {
    /// The slot record's definition, the pre-function, the slot constructor
    /// and the public constructor that delegates to it, for `m`, whose body
    /// CtorInitLowering cut into `{ {S_pre} {S_post} }`.
    ///
    /// The public constructor hands a fresh slot record to the slot
    /// constructor, which builds the bases first (C++ builds them before any
    /// member), then runs S_pre, a member function, in its first slot
    /// field's mem-initializer (or at the top of its body when there is
    /// none), and builds each field from its slot. S_pre so sees the bases
    /// built, and a base's field is read and written in place there.
    prot fn _split_ctor(self, m: *FunctionDecl, owner: *Decl?) {
        var *b? = m->body_block
        if !m->ci_cut || b == &null || b->body.size() != 2 {
            self._ice(
                m->range,
                "EmitIR: a constructor CtorInitCheck split reached codegen uncut; CtorInitLowering owns it",
            )
        }

        var blk: *CompoundStmt = unwrap!(b)

        var *pre?  = dyn_cast<CompoundStmt>(blk->body[0])
        var *post? = dyn_cast<CompoundStmt>(blk->body[1])
        if pre == &null || post == &null {
            self._ice(
                m->range,
                "EmitIR: a split constructor's body is not its two blocks; CtorInitLowering owns it",
            )
        }

        var pre_blk:  *CompoundStmt = unwrap!(pre)
        var post_blk: *CompoundStmt = unwrap!(post)

        var at   = Speller::at(m)
        var wrap = self._open_ns(owner, at)
        var oh   = self._spell.owner_template_head(owner)
        var q    = self._spell.owner_qual(owner)
        var inl = if (m->is_inline() || self._templated_inline(oh)) => ("inline ") else => ""
        // An eval constructor is `consteval` in the class (Compiler/Spec/Eval.md#eval-fn), and
        // so are its halves (InterfaceEmitter::_split_ctor_decls): every
        // definition repeats it, or clang reads a run-time redeclaration.
        // The slots then live inside one constant evaluation (the ctor
        // slot helpers' `if consteval` arm).
        if m->is_eval() {
            inl += "consteval "
        } else if m->is_constexpr() {
            inl += "constexpr "
        }

        // S_pre and S_post are bodies of their own
        inl = EmitIR::_frame_attr(m->dynamic_frame) + inl

        var ci   = LowerTargets::ctor_slots(m->ci_index)
        var sa   = LowerTargets::ctor_slot_arg()
        var leaf = self._spell.leaf(owner)
        var ps   = self._lref_params(m)
        var args = self._param_names(m)

        // Before anything below: _slot_name and _slot_type read the slots
        // through _ci_fn, and the slot record is the first thing they spell.
        var *saved_fn?  = self._cur_fn
        var *saved_ext? = self._cur_ext
        var *saved_ci?  = self._ci_fn
        var *saved_own? = self._ci_owner
        var saved_pre   = self._ci_pre
        self._cur_fn   = m
        self._cur_ext  = &null
        self._ci_fn    = m
        self._ci_owner = owner

        // The slot record. Its members' types are complete here, which they
        // need not be where only the class is (InterfaceEmitter declares it).
        var r = oh.copy() + "struct " + q + "::" + ci + " {"
        for var i: usize = 0; i < m->ci_slots.size(); ++i {
            r += " ::" + LowerTargets::ctor_slot() + "<" + self._slot_type(
                i,
                q,
            ) + "> " + self._slot_name(i) + ";"
        }

        r += " };"
        self._cg->out()->spell(at, r)
        self._cg->out()->brk()

        // S_pre, against the slots.
        self._cg->out()->spell(
            at,
            oh.copy() + inl + "auto " + q + "::" + LowerTargets::ctor_pre(
                m->ci_index,
            ) + "(" + ci + "&& " + sa + ps + ") -> " + ci + "&",
        )

        self._ci_pre = true
        self._cg->out()->open_block(pre_blk->range)
        // The base initializers lead S_pre and belong to the slot
        // constructor's mem-initializers, below.
        var lead = self._lead_base_inits(pre_blk->body)
        for var i: usize = lead; i < pre_blk->body.size(); ++i {
            self.emit(pre_blk->body[i])
        }

        // Cast, not `return __kairo_s;`: since C++23 a returned rvalue
        // reference parameter is an xvalue (P2266), which the `&` return
        // type cannot bind.
        self._cg->out()->spell(
            pre_blk->range,
            "return static_cast<" + ci + "&>(" + sa + ");",
        )

        self._cg->out()->synth_at_end(pre_blk->range, clang::tok::r_brace)
        self._ci_pre = false
        self._cg->out()->brk()

        // The object, built from the slots; then S_post in it. Its bases
        // first, as C++ builds them: from the leading `Base::Base(self,
        // ...)` calls, whose arguments are the parameters this constructor
        // takes by reference too. S_pre runs once they are built, in the
        // first slot field's initializer.
        var h = oh.copy() + inl + q + "::" + leaf + "(" + ci + "&& " + sa + ps + ")"
        self._cg->out()->spell(at, h)
        h = ""
        var run_pre = "this->" + LowerTargets::ctor_pre(
            m->ci_index,
        ) + "(static_cast<" + ci + "&&>(" + sa + ")" + args + ")"
        var pre_run = false
        var first   = !self._mem_inits(m, owner, &pre_blk->body, false)
        // In the order the fields are stored, which is the order C++ runs
        // mem-initializers in whatever order they are written: the first
        // one written must be the first one run, since it runs S_pre.
        var stored         = decl_stored_fields(owner)
        var dense: [usize]
        for var k: usize = 0; k < stored.size(); ++k {
            var sf: *Decl? = stored[k]
            for var i: usize = 0; i < m->ci_slots.size(); ++i {
                if m->ci_dense[i] && sf != &null && m->ci_slots[i] == sf {
                    dense.push(i)
                }
            }
        }

        // A slot of a field `owner` does not list keeps its place after
        // them, in slot order.
        for var i: usize = 0; i < m->ci_slots.size(); ++i {
            if m->ci_dense[i] && isa<FieldDecl>(m->ci_slots[i]) && !(i in dense) {
                dense.push(i)
            }
        }

        for var di: usize = 0; di < dense.size(); ++di {
            var i   = dense[di]
            var *f? = dyn_cast<FieldDecl>(m->ci_slots[i])
            if f == &null {
                continue
            }

            // A C++ array member is built element by element, so each of
            // its lengths is a number here; array_elems of one that is not
            // would be `{}`, dropping the slot's value.
            if Speller::param_array_field(f) {
                self._ice(
                    f->name.range,
                    "EmitIR: a split constructor fills an array field whose length is a value parameter; CtorInitCheck refuses it (SC116E)",
                )
            }

            h += if (first) => (" : ") else => ", "
            first = false
            var slot = "." + self._slot_name(i) + "." + LowerTargets::ctor_slot_take() + "()"
            // S_pre runs in the first value read from a slot.
            var src = if (pre_run) => (sa.copy()) else => run_pre.copy()
            if self._array_extent(f->type_) == u64::MAX {
                pre_run = true
                h += self._spell.leaf(f) + "(" + src + slot + ")"
            } else {
                // A member array cannot be initialized from an array, only
                // from its elements, each moved out of the slot's. One with
                // no elements reads nothing.
                var elems = Speller::array_elems(
                    f->type_,
                    src + slot,
                    sa.copy() + slot,
                )

                pre_run = pre_run || run_pre in elems
                h += self._spell.leaf(f) + elems
            }
        }

        if h.size() > 0 {
            self._cg->out()->spell(at, h)
        }

        self._cg->out()->open_block(post_blk->range)
        if !pre_run {
            self._cg->out()->spell(post_blk->range, run_pre + ";")
        }

        // A `var` field S_pre assigned on some paths only kept its default;
        // the slot's value replaces it where there is one.
        for var i: usize = 0; i < m->ci_slots.size(); ++i {
            var *f? = dyn_cast<FieldDecl>(m->ci_slots[i])
            if f == &null || m->ci_dense[i] {
                continue
            }

            var nm = self._slot_name(i)
            var to = "this->" + self._spell.leaf(f)
            var val = sa.copy() + "." + nm + "." + LowerTargets::ctor_slot_take() + "()"
            var put = to.copy() + " = " + val
            // an atomic field's class has no `=`
            if f->type_ != &null && canon_has_atomic(unwrap!(f->type_)->canonical) {
                put = "::" + LowerTargets::preamble_helper(
                    PreambleHelper::AtomicStore,
                ) + "(" + LowerTargets::address_of(to) + ", ::" + LowerTargets::preamble_helper(
                    PreambleHelper::AtomicLoad,
                ) + "(" + LowerTargets::address_of(
                    sa.copy() + "." + nm + "." + LowerTargets::ctor_slot_get() + "()",
                ) + "))"
            }

            self._cg->out()->spell(
                post_blk->range,
                "if (" + sa + "." + nm + "." + LowerTargets::ctor_slot_set() + ") { " + put + "; }",
            )
        }

        for var i: usize = 0; i < post_blk->body.size(); ++i {
            self.emit(post_blk->body[i])
        }

        self._cg->out()->synth_at_end(post_blk->range, clang::tok::r_brace)
        self._cg->out()->brk()

        self._cur_fn   = saved_fn
        self._cur_ext  = saved_ext
        self._ci_fn    = saved_ci
        self._ci_owner = saved_own
        self._ci_pre   = saved_pre

        // The constructor Kairo declared: fill a fresh slot record, then
        // delegate. The temporary lives to the end of this mem-initializer.
        // A tagged transfer constructor's (Speller::tagged_transfer) takes
        // the tag here; the class defines the forwarder callers name.
        var tag = if (self._spell.tagged_transfer(m, owner)) => (Speller::transfer_tag() + ", ")
                  else => ""
        var pub_h = oh + inl + q + "::" + leaf + "(" + tag + self._params_text(
            m,
            &null,
        ) + ")"
        if m->no_unwind {
            pub_h += " noexcept"
        }

        pub_h += " : " + leaf + "(" + ci + "()" + args + ") {"
        // A bounded generic record's bounds are asserted where a value is
        // made (Speller::ctor_bound_asserts): this is the constructor a
        // caller names, so the assertion sits in its body.
        // Spelled at the body, where a diagnostic on it points.
        self._cg->out()->spell(at, pub_h)
        var cba = self._spell.ctor_bound_asserts(m)
        for var i: usize = 0; i < cba.size(); ++i {
            self._cg->out()->spell(blk->range, cba[i])
        }

        self._cg->out()->spell(at, "}")
        self._close_ns(m->range, wrap)
    }

    /// Index of `d` in the live split constructor's slots, or usize(-1). A
    /// field counts only when `fields`: after S_pre the object exists.
    prot fn _slot_of(self, d: *Decl?, fields: bool) -> usize {
        if self._ci_fn == &null || d == &null {
            return usize::MAX
        }

        if isa<FieldDecl>(d) && !fields {
            return usize::MAX
        }

        var sl = self._ci_fn->ci_slots
        for var i: usize = 0; i < sl.size(); ++i {
            if sl[i] == d {
                return i
            }
        }

        return usize::MAX
    }

    /// Slot `i`'s object, as either half reads it.
    prot fn _slot_get(self, i: usize) -> string {
        return LowerTargets::ctor_slot_arg() + "." + self._slot_name(
            i,
        ) + "." + LowerTargets::ctor_slot_get() + "()"
    }

    /// A field's slot is named as the field; a carried local's by its
    /// position too (LowerTargets::ctor_local_slot).
    prot fn _slot_name(self, i: usize) -> string {
        var *d = unwrap!(self._ci_fn)->ci_slots[i]
        if isa<FieldDecl>(d) {
            return self._spell.leaf(d)
        }

        var *v = cast<VariableDecl>(d)
        return LowerTargets::ctor_local_slot(
            i,
            self._spell.tok_name(v->name, self._owning_fid()),
        )
    }

    /// Slot `i`'s type. A field of a base of the owner (spelled `q`) is
    /// `decltype(Q::f)`: its declared type is written in the base's terms
    /// (a generic base's `T`), and C++ reads it through the derived class.
    priv fn _slot_type(self, i: usize, const q: string) -> string {
        var *d = unwrap!(self._ci_fn)->ci_slots[i]
        if isa<FieldDecl>(d) {
            if self._inherited_field(cast<FieldDecl>(d)) {
                return "decltype(" + q + "::" + self._spell.leaf(d) + ")"
            }

            return self._spell._type(cast<FieldDecl>(d)->type_)
        }

        return self._spell._type(cast<VariableDecl>(d)->type_)
    }

    /// `f`, a field in a slot of the live split constructor, is not one of
    /// its record's own: it is a base's.
    prot fn _inherited_field(self, f: *FieldDecl?) -> bool {
        var own = decl_fields(self._ci_owner)
        for var i: usize = 0; i < own.size(); ++i {
            if own[i] == f {
                return false
            }
        }

        return true
    }

    /// The chain step names a field of a base of the record whose split
    /// constructor is being emitted.
    prot fn _base_field_step(self, st: *ChainExpr::Step?) -> bool {
        var *f? = if (st != &null) => (dyn_cast_if_present<FieldDecl>(
                      st->resolved_decl,
                  ))
                  else => &null
        return f != &null && self._ci_owner != &null && self._inherited_field(f)
    }

    /// `e`, converted to `t`, as the argument of a `__kairo_slot<t>`'s
    /// `init` / `put`, which take it by reference. A prvalue of a type whose
    /// moved-from object may need no destructor (Yes, or a generic one's
    /// Unknown) is built in a `::__kairo_dmt<t>`, whose destructor runs only
    /// where `::__kairo_dm<t>` is false: a C++ temporary would be destroyed
    /// after the slot moved from it. The slot and the temporary ask the one
    /// trait for the one `t`, so `t` must be the slot's own type. Any other
    /// argument is passed as it is.
    prot fn _slot_value(self, e: *Expr?, t: *Type?, at: SourceRange) {
        if e == &null
            || e->value_category != Expr::ValueCategory::RValue
            || self._array_extent(t) != u64::MAX
            || plan_dm_type_fact(t) == DestructiveFact::No {
            self._value(e, t)
            return
        }

        var ts = self._spell._type(t)
        self._cg->out()->spell(
            at,
            "static_cast<" + ts + "&&>(::" + LowerTargets::dm_temp() + "<" + ts + ">{{{",
        )

        self._value(e, t)
        self._cg->out()->spell(at, "}}}.s.b.v)")
    }

    /// `var n = e` in S_pre, for a local S_post reads: its slot, built.
    /// `var n: T` alone is `T{}`, the default every local gets, or
    /// default_init's `T()` where `{}` cannot build it (_var_init).
    prot fn _slot_local_init(self, v: *VariableDecl) {
        var si = self._slot_of(v, false)
        self._cg->out()->spell(
            v->name.range,
            LowerTargets::ctor_slot_arg() + "." + self._slot_name(
                si,
            ) + "." + LowerTargets::ctor_slot_init() + "(",
        )

        if v->init == &null {
            var vi = self._spell.default_init(v->type_)
            self._cg->out()->spell(
                v->name.range,
                if (vi.size() > 0) => (vi) else => (self._spell._type(v->type_) + "{}"),
            )
        } else {
            self._slot_value(v->init, v->type_, v->name.range)
        }

        self._cg->out()->spell(v->name.range, ")")
    }

    /// The field `e` names when it is exactly `self.f`, else null.
    prot fn _self_field(self, e: *Expr) -> *FieldDecl? {
        var *c? = dyn_cast<ChainExpr>(e)
        if c == &null || c->steps.size() != 1 || !self._base_is_self(unwrap!(c->base)) {
            return &null
        }

        var *d? = c->steps.get(0)->resolved_decl
        if d == &null || !isa<FieldDecl>(d) {
            return &null
        }

        return cast<FieldDecl>(d)
    }

    /// `, __kairo_lref<P> p` per parameter but `self`: the same text
    /// InterfaceEmitter::_lref_params declares, spelled for a definition.
    priv fn _lref_params(self, m: *FunctionDecl) -> string {
        var s = ""
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            s += ", ::" + LowerTargets::lref() + "<" + self._spell.param_type(
                p,
                &null,
                &null,
                m,
            ) + "> "
            s += self._spell.param_name(p, Speller::fid_of(m))
        }

        return s
    }

    /// `, p` per parameter but `self`: the public constructor's own, passed
    /// on as lvalues.
    priv fn _param_names(self, m: *FunctionDecl) -> string {
        var s = ""
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            s += ", " + self._spell.param_name(p, Speller::fid_of(m))
        }

        return s
    }

    /// The constructor a statement calls by qualified name to initialize a
    /// base (`Animal::Animal(self, 4);`) or null. BaseInitCheck admits
    /// such a call only as one of a constructor's leading statements, so
    /// the shape alone identifies it here. A forwarder's call of its twin
    /// (LowerSynth::delegate_call) has the same shape and place.
    priv fn _base_init_ctor(self, s: *Stmt) -> *FunctionDecl? {
        var *es? = dyn_cast<ExpressionStmt>(s)
        if es == &null || is_null_addr(es->expr) {
            return &null
        }

        var *n? = dyn_cast<CallExpr>(es->expr)
        if n == &null || n->ctor_decl != &null {
            return &null
        }

        var *ch? = dyn_cast<ChainExpr>(n->callee)
        if ch == &null || ch->steps.size() == 0 {
            return &null
        }

        var *last = ch->steps.get(ch->steps.size() - 1)
        if last->access_kind != ChainExpr::AccessKind::ColonColon {
            return &null
        }

        var *f? = dyn_cast_if_present<FunctionDecl>(last->resolved_decl)
        if !self._is_ctor(f) {
            return &null
        }

        return f
    }

    /// How many of `stmts`, from the first, are base initializers.
    prot fn _lead_base_inits(self, const stmts: FrozenList<*Stmt>) -> usize {
        var k: usize = 0
        while k < stmts.size() && self._base_init_ctor((stmts)[k]) != &null {
            k += 1
        }

        return k
    }

    /// ` : Animal(4), ...` after constructor `m`'s head, from the base
    /// initializers leading `stmts`; true when there was one. C++ builds a
    /// base before the body runs and has no way to construct one from a
    /// statement, so the call becomes its mem-initializer, which is also
    /// what makes a virtual base's initializer in an intermediate class
    /// ignored (classes-inheritance.md, Diamond and virtual inheritance).
    prot fn _mem_inits(self,
                       m:     *FunctionDecl,
                       owner: *Decl?,
                       stmts: *FrozenList<*Stmt>,
                       colon: bool) -> bool {
        var k = self._lead_base_inits(*stmts)
        if k == 0 {
            return false
        }

        var *saved_fn?  = self._cur_fn
        var *saved_ext? = self._cur_ext
        self._cur_fn  = m
        self._cur_ext = &null
        for var i: usize = 0; i < k; ++i {
            var *f? = self._base_init_ctor((*stmts)[i])
            var *n  = cast<CallExpr>(cast<ExpressionStmt>((*stmts)[i])->expr)

            var lead = if (i > 0) => (", ") else => (if (colon) => (" : ") else => ": ")
            self._cg->out()->spell(
                n->range,
                lead + self._base_init_type(owner, unwrap!(f), n->range) + "(",
            )

            self._args(n, f, false, n->instance, true)
            self._cg->out()->spell(n->range, ")")
        }

        self._cur_fn  = saved_fn
        self._cur_ext = saved_ext
        return true
    }

    /// The instance of generic method `f`'s class that object `obj` is,
    /// or has as a base: what `Box<i32>::get(obj)` names, which the bare
    /// callee spells as the template. Null when neither (clang then
    /// reports the template, as before).
    prot fn _qualifying_instance(self, obj: *Expr?, f: *FunctionDecl) -> *Type? {
        if obj == &null || obj->type_ == &null {
            return &null
        }

        var *want? = Speller::rep(
            decl_pattern(Speller::rep((unwrap!(f->semantic_dc))->dc_owner)),
        )

        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(obj->type_))
        if r == &null || r->decl == &null {
            return &null
        }

        if Speller::rep(decl_pattern(Speller::rep(r->decl))) == want {
            return r
        }

        var seen: [*Decl]
        return self._base_edge_to(
            Speller::rep(decl_pattern(Speller::rep(r->decl))),
            want,
            &seen,
            0,
        )
    }

    /// The base `f` constructs, spelled as `owner`'s base list names it
    /// (`GB<int>`, not the template); a virtual base further up is found
    /// through the bases in between. `owner` itself when `f` is its own
    /// constructor, delegated to.
    priv fn _base_init_type(self, owner: *Decl?, f: *FunctionDecl, at: SourceRange) -> string {
        var *dc? = f->semantic_dc
        var *want? = Speller::rep(
            decl_pattern(Speller::rep(unwrap!(dc)->dc_owner)),
        )

        if Speller::rep(owner) == want {
            return self._spell.leaf(owner)
        }

        var seen: [*Decl]
        var *t? = self._base_edge_to(Speller::rep(owner), want, &seen, 0)

        if t == &null {
            self._ice(
                at,
                "EmitIR: a base initializer whose class is no base of the constructor's; BaseInitCheck admits only bases",
            )
        }

        return self._spell._type(t)
    }

    priv fn _base_edge_to(self, d: *Decl?, want: *Decl?, seen: *[*Decl], depth: u32) -> *Type? {
        if d == &null || depth > 64 || !isa<ClassDecl>(d) {
            return &null
        }

        for var i: usize = 0; i < seen->size(); ++i {
            if (*seen)[i] == d {
                return &null
            }
        }

        seen->push(d)
        var *cd = cast<ClassDecl>(d)
        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *r? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            if r == &null || r->decl == &null {
                continue
            }

            if Speller::rep(decl_pattern(Speller::rep(r->decl))) == want {
                return e->base
            }
        }

        for var i: usize = 0; i < cd->derives_list.size(); ++i {
            var *e = cd->derives_list.get(i)
            if is_null_addr(e) || is_null_addr(e->base) || e->base->canonical == &null {
                continue
            }

            var *r? = dyn_cast_if_present<RecordType>(
                canon_unqual(e->base->canonical),
            )

            if r == &null || r->decl == &null {
                continue
            }

            var *t? = self._base_edge_to(
                Speller::rep(decl_pattern(Speller::rep(r->decl))),
                want,
                seen,
                depth + 1,
            )

            if t != &null {
                return t
            }
        }

        return &null
    }
}
