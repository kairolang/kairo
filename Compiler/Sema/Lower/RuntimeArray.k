/// --- The Kairo Project -------------------- Sema/Lower/RuntimeArray.k --- ///
///
/// A runtime array (`[T; n]`, n known when the declaration runs) rewritten
/// into its storage, its owner and calls of named helpers, so the backend
/// prints and decides nothing.
///
///   \detail
///     Every `h<T>(...)` is a runtime-support helper (PreambleHelper, text in
///     Interop::_rta_helpers). A local is a block of elements under an owner,
///     which destroys the ones built and frees a heap block:
///
///       var a: [T; e]   ->  const len = len(e)
///                           const st  = fits<T>(len)
///                           frame sto: room<T>(st, len) bytes for a T
///                           var a = own<T>(st, sto, len)
///
///     `e` is evaluated once. The frame storage (VariableDecl::frame_for) is
///     declared ahead of the owner, so the elements end before it does, and
///     is 0 bytes when the array goes to the heap. What differs:
///
///       extent folded        fold_fits<T>(len) and fold_room<T>(len): fixed
///                            storage, no room check (VariableDecl::rt_folded)
///       in a generator       own<T>(len): the frame is suspended, so always
///                            the heap
///       `[[T; n]; m]`        rows<T>(st, sto, m, n, total(m, n)), both
///                            extents read once, outermost first
///       `= [x; e]`           own_raw, then
///                              while more(a) { ::new (next(a)) T(x); step(a) }
///                            `x` once per element, in index order; `step`
///                            counts it, so a failure part way destroys
///                            exactly the elements built
///       VariableDecl::init_elided   own_raw: the program writes each element
///                            before it reads any (InitElision)
///       `static`, `thread`, a global   = global<T>(len(e)): an owner with
///                            an inline buffer, built where C++ initializes
///                            the variable
///
///     A fixed array `var a: [T; N] = [x; N]` with N the instance's has no
///     number of elements to spell, so a loop fills it too. A number is
///     stored, in an array left unset, which works at compile time as well:
///
///       var a: [T; N]
///       { var i = 0; while i < N { a[i] = x; ++i } }
///
///     Any other T is built in frame storage of N elements, under the owner
///     above, and `a` is a reference to them as a `[T; N]`:
///
///       frame sto: N * sizeof T bytes for a T
///       var own = own_raw<T>(true, sto, N), filled as above
///       ref a: [T; N] = *(sto as *[T; N])
///
///     An array the header of a `for` declares is several statements: they go
///     ahead of the loop, in a block that ends with it.
///
///     The reads of one:
///
///       a[i], i not proven in range   checked(a)[i]
///       a.size()                      count(a)
///       sizeof a                      size(a)
///       sizeof [T; n]                 bytes(len(n), sizeof T)
///       alignof, of either            alignof T
///
///     A parameter `p: [T; n]` is a view of the argument. Its length is
///     checked first in the body, `arg(count(p), len(n), ...)`.
///
///   \par Postcondition
///     No local declares a runtime extent: its type is the canonical one, and
///     its initializer builds it. A global keeps the type as written, which
///     the files that import it read.
///
///   Phase: LOWER, last, after PurityInference and ParamPassInference, which
///   judge the declarations as the program wrote them.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"

import AST::ASTSupport::FrozenList
import AST::ExprFacts::{
    checked_array_index,
    runtime_array_extent,
    runtime_array_of,
    runtime_rows_extent,
    runtime_size_base,
}
import AST::LangItems::PreambleHelper
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    LocalDtor,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AlignOfExpr,
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    CastMode,
    ClosureExpr,
    CxxNewExpr,
    ListLiteralExpr,
    SizeOfExpr,
    SubscriptExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    ExpressionStmt,
    IndexedForStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    TypeOfType,
}
import AST::Visitor::ASTWriter::ASTWriter
import AST::ZeroSized::{
    ZstVerdict,
    zst_align_queried,
    zst_verdict,
}
import Codegen::CodegenICE::codegen_ice
import Location::SourceRange::SourceRange
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

pub class RuntimeArrayLowering derives ASTWriter<RuntimeArrayLowering> {
    pub var  sc:    *SemaContext
    priv var synth: LowerSynth
    /// The function whose body is walked, through any closure in it.
    priv var _fn: *FunctionDecl? = null
    /// The innermost closure in it, whose frame a local's storage is in.
    priv var _closure: *ClosureExpr? = null

    fn RuntimeArrayLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::RuntimeArray)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<RuntimeArrayLowering>::run(self, run_tu)
    }

    fn transform_function_decl(self, n: *FunctionDecl) -> [*Decl] {
        var *saved?  = self._fn
        var *closed? = self._closure
        self._fn      = n
        self._closure = &null
        var out = ASTWriter<RuntimeArrayLowering>::transform_function_decl(
            self,
            n,
        )

        self._fn      = saved
        self._closure = closed
        // a split constructor's first block builds fields from the
        // parameters, so its check leads that one
        var *b? = n->body_block
        if n->ci_cut && b != &null {
            b = dyn_cast<CompoundStmt>(unwrap!(b)->body[0])
        }

        self._param_checks(&n->params, b)
        return out
    }

    fn transform_closure_expr(self, n: *ClosureExpr) -> *Expr {
        var *closed? = self._closure
        self._closure = n
        var *out = ASTWriter<RuntimeArrayLowering>::transform_closure_expr(
            self,
            n,
        )

        self._closure = closed
        self._param_checks(&n->params, n->body_block)
        return out
    }

    /// `arg(count(p), len(n), ...)` ahead of body `b` for each parameter
    /// `p: [T; n]`: the argument's length against the extent the parameters
    /// before it give, once, at entry, so a call through a `fn` value is
    /// checked too.
    priv fn _param_checks(self, params: *FrozenList<*ParamDecl>, b: *CompoundStmt?) {
        var checks: [*Stmt]
        for var i: usize = 0; i < params->size(); ++i {
            var *p = (*params)[i]
            if is_null_addr(p) {
                continue
            }

            var *ty? = dyn_cast_if_present<FixedArrayType>(p->type_)
            if ty == &null || !ty->runtime_extent || ty->size_expr == &null {
                continue
            }

            var at   = p->name.range
            var *use = NamedIdentExpr::create(self.sc->ctx, at, p->name)
            use->resolved_decl  = p
            use->type_          = p->type_
            use->value_category = Expr::ValueCategory::LValue
            var name = self.sc->ctx->get_spelling(p->name)
            var *text = self.synth.text_ptr(
                at,
                f", but parameter '{name}' needs length ",
            )

            var *check = self._rta(
                at,
                PreambleHelper::RtaArg,
                [
                    self._count(at, use),
                    self._length(unwrap!(ty->size_expr)),
                    text,
                ],
                &null,
                self.sc->builtin(BuiltinKind::Void),
            )

            checks.push(ExpressionStmt::create(self.sc->ctx, at, check))
        }

        if checks.size() > 0 && b != &null {
            ScopedAllocatorExpand::insert_lead(self.sc, unwrap!(b), checks)
        }
    }

    /// # declarations

    fn transform_decl_stmt(self, n: *DeclStmt) -> [*Stmt] {
        var *v? = self._declares(n)
        if v == &null {
            return ASTWriter<RuntimeArrayLowering>::transform_decl_stmt(self, n)
        }

        return self._local(n, unwrap!(v))
    }

    fn transform_indexed_for_stmt(self, n: *IndexedForStmt) -> [*Stmt] {
        var *ds? = dyn_cast_if_present<DeclStmt>(n->init)
        var *v?  = self._declares(ds)
        if v == &null {
            return ASTWriter<RuntimeArrayLowering>::transform_indexed_for_stmt(
                self,
                n,
            )
        }

        n->init = &null
        var lead = self._local(unwrap!(ds), unwrap!(v))
        var rest = ASTWriter<RuntimeArrayLowering>::transform_indexed_for_stmt(
            self,
            n,
        )

        for var i: usize = 0; i < rest.size(); ++i {
            lead.push(rest[i])
        }

        return self._one_stmt(self.synth.block(n->range, lead))
    }

    /// A global: its declaration stays, its initializer builds the owner.
    fn transform_variable_decl(self, n: *VariableDecl) -> [*Decl] {
        var out = ASTWriter<RuntimeArrayLowering>::transform_variable_decl(
            self,
            n,
        )

        var *ext? = runtime_array_extent(n)
        if ext != &null && n->init == &null {
            var *ra = unwrap!(runtime_array_of(n->type_))
            n->init = self._global(n->name.range, ra, unwrap!(ext))
        }

        return out
    }

    /// The `[x; N]` that builds `v`, a fixed array of a length only the
    /// instance knows, or null.
    priv fn _filled(self, v: *VariableDecl) -> *ListLiteralExpr? {
        var *l? = dyn_cast_if_present<ListLiteralExpr>(v->init)
        return if (l != &null && l->repeat_extent) => (l) else => &null
    }

    /// `s`, the declaration of `v` from `l` (_filled), as the array and the
    /// loop that fills it.
    priv fn _fill_fixed(self, s: *DeclStmt, v: *VariableDecl, l: *ListLiteralExpr) -> [*Stmt] {
        var at    = v->name.range
        var *usz? = self.sc->builtin(BuiltinKind::USize)
        var *arr  = cast<FixedArrayType>(unwrap!(canon_unqual(unwrap!(v->type_)->canonical)))
        var *el   = arr->element
        var *x    = l->elements[0]
        var *num = self.synth.cast_to(
            at,
            unwrap!(l->repeat_count),
            usz,
            CastMode::Default,
        )

        var out: [*Stmt]
        // written after its declaration, and Sema has refused every write
        // the program makes to a `const`
        v->storage = StorageClass::Var
        if TypeUtil(self.sc).built_by_store(el) {
            v->init        = &null
            v->init_elided = true
            var *i = self.synth.counter(at)
            var *slot = SubscriptExpr::create(
                self.sc->ctx,
                at,
                self._use(v, at),
                self._use(i, at),
            )

            slot->type_          = el
            slot->value_category = Expr::ValueCategory::LValue
            slot->in_bounds      = true
            var *put = AssignOperatorExpr::create(
                self.sc->ctx,
                at,
                slot,
                x,
                self.synth.punct(at, TokenKind::OpEqual),
            )

            put->type_          = el
            put->value_category = Expr::ValueCategory::LValue
            out.push(s)
            out.push(
                self.synth.count_loop(
                    at,
                    i,
                    num,
                    ExpressionStmt::create(self.sc->ctx, at, put),
                ),
            )

            return out
        }

        var *len = self._const(at, "rtlen", usz, num, &out)
        // storage the backend strides by its own sizeof, which a zero-sized
        // element has too (1): not _element_size
        var *each = SizeOfExpr::create(self.sc->ctx, at, el)
        each->type_          = usz
        each->value_category = Expr::ValueCategory::RValue
        var *room = BinaryOperatorExpr::create(
            self.sc->ctx,
            at,
            self._use(len, at),
            each,
            self.synth.punct(at, TokenKind::OpStar),
        )

        room->type_          = usz
        room->value_category = Expr::ValueCategory::RValue
        var *sto = self._frame(at, el, room, &out)
        var *ra? = self.sc->types->runtime_array(el)
        var *own = self.synth.local(
            at,
            "rtown",
            ra,
            self._rta(
                at,
                PreambleHelper::RtaOwnRaw,
                [self.synth.bool_literal(at, true), self._use(sto, at), self._use(len, at)],
                el,
                ra,
            ),
        )

        own->auto_copy = true
        out.push(DeclStmt::create(self.sc->ctx, at, own))
        out.push(self._fill(own, at, x, el))
        v->dtor_mode = LocalDtor::Scope
        v->place_ref = true
        v->init = self.synth.deref(
            at,
            self.synth.cast_to(
                at,
                self._use(sto, at),
                self.sc->types->pointer(arr, true),
                CastMode::Unsafe,
            ),
            arr,
        )

        out.push(s)
        return out
    }

    /// `frame __kairo_rtstoK: room bytes for el`, pushed on `out`.
    priv fn _frame(self,
                   at:         SourceRange,
                   el:         *Type,
                   room:       *Expr,
                   @inout out: [*Stmt]) -> *VariableDecl {
        var *sto = self.synth.local(
            at,
            "rtsto",
            self.sc->types->pointer(self.sc->builtin(BuiltinKind::U8), true),
            room,
        )

        sto->frame_for = el
        out.push(DeclStmt::create(self.sc->ctx, at, sto))
        return sto
    }

    /// # reads and type queries

    /// `a[i]`, `i` not proven in range: `checked(a)[i]`.
    fn transform_subscript_expr(self, n: *SubscriptExpr) -> *Expr {
        var *out = ASTWriter<RuntimeArrayLowering>::transform_subscript_expr(
            self,
            n,
        )

        if checked_array_index(n) == &null || runtime_array_of(n->base->type_) == &null {
            return out
        }

        n->base = self.synth.preamble_call(
            n->base->range,
            PreambleHelper::RtaChecked,
            [n->base],
            &null,
            n->base->type_,
            n->base->value_category,
        )

        n->in_bounds = true
        return out
    }

    /// `a.size()`: the object's own length, no slice view in between.
    fn transform_call_expr(self, n: *CallExpr) -> *Expr {
        var *out = ASTWriter<RuntimeArrayLowering>::transform_call_expr(self, n)
        var *a?  = runtime_size_base(n)
        return if (a == &null) => (out) else => self._count(n->range, unwrap!(a))
    }

    /// `sizeof a` is read off the object, `sizeof [T; n]` is `n` elements:
    /// the length checked as a declaration checks it, the product for
    /// overflow.
    fn transform_size_of_expr(self, n: *SizeOfExpr) -> *Expr {
        var *out = ASTWriter<RuntimeArrayLowering>::transform_size_of_expr(
            self,
            n,
        )

        var *ra? = runtime_array_of(n->type_arg)
        if ra == &null {
            return out
        }

        var *usize_t? = self.sc->builtin(BuiltinKind::USize)
        var *of?      = dyn_cast<TypeOfType>(n->type_arg)
        if of != &null {
            // an element with no size makes none: the operand is not evaluated
            if zst_verdict(unwrap!(ra)->element) == ZstVerdict::Yes {
                return self.synth.int_literal(n->range, 0, BuiltinKind::USize)
            }

            return self._rta(
                n->range,
                PreambleHelper::RtaSize,
                [unwrap!(of)->expr],
                &null,
                usize_t,
            )
        }

        var *ty? = dyn_cast<FixedArrayType>(n->type_arg)
        if runtime_array_of(unwrap!(ra)->element) != &null
            || ty == &null
            || ty->size_expr == &null {
            codegen_ice(
                self.sc->ctx,
                n->range,
                "RuntimeArrayLowering: 'sizeof' of rows or of a runtime array type with no length; FeatureGate keeps them out",
            )
        }

        var *each = self._element_size(n->range, unwrap!(ra)->element)
        return self._rta(
            n->range,
            PreambleHelper::RtaBytes,
            [self._length(unwrap!(unwrap!(ty)->size_expr)), each],
            &null,
            usize_t,
        )
    }

    /// An array aligns as its element does.
    fn transform_align_of_expr(self, n: *AlignOfExpr) -> *Expr {
        var *out = ASTWriter<RuntimeArrayLowering>::transform_align_of_expr(
            self,
            n,
        )

        var *ra? = runtime_array_of(n->type_arg)
        while ra != &null {
            n->type_arg = unwrap!(ra)->element
            ra = runtime_array_of(n->type_arg)
        }

        // ZstLowering stamped the array's own node, an element's is stamped now
        n->instance_sized = zst_align_queried(n->type_arg)

        return out
    }

    /// `sizeof t` of an element as the program asks it, as ZstLowering
    /// answers it: this pass runs after it, so the query it builds is answered
    /// here.
    priv fn _element_size(self, at: SourceRange, t: *Type) -> *Expr {
        var *usize_t? = self.sc->builtin(BuiltinKind::USize)
        var *each     = SizeOfExpr::create(self.sc->ctx, at, t)
        each->type_          = usize_t
        each->value_category = Expr::ValueCategory::RValue
        return self.synth.zst_sized(each)
    }

    /// `count(a)`.
    priv fn _count(self, at: SourceRange, a: *Expr) -> *Expr {
        return self._rta(
            at,
            PreambleHelper::RtaCount,
            [a],
            &null,
            self.sc->builtin(BuiltinKind::USize),
        )
    }

    /// # what a declaration is built from

    /// The local `s` declares that this pass builds, a runtime array with its
    /// extent or a _filled one, or null. A file's own `var` is a statement
    /// too, and a global: in no body.
    priv fn _declares(self, s: *DeclStmt?) -> *VariableDecl? {
        if s == &null || is_null_addr(s->decl) || (self._fn == &null && self._closure == &null) {
            return &null
        }

        var *v? = dyn_cast<VariableDecl>(s->decl)
        return if (v != &null
                   && (runtime_array_extent(unwrap!(v)) != &null || self._filled(unwrap!(v)) != &null)) => (v)
               else => &null
    }

    /// `s`, the declaration of array `v` (_declares) in a body, as the statements
    /// it stands for; `s` stays the owner's.
    priv fn _local(self, s: *DeclStmt, v: *VariableDecl) -> [*Stmt] {
        v->type_ = self.transform_type(v->type_)
        v->init  = self.transform_expr(v->init)
        var *known? = self._filled(v)
        if known != &null {
            return self._fill_fixed(s, v, unwrap!(known))
        }

        var at     = v->name.range
        var *ra    = unwrap!(runtime_array_of(v->type_))
        var *ext   = unwrap!(runtime_array_extent(v))
        var *cols? = runtime_rows_extent(v)
        var *fill? = dyn_cast_if_present<ListLiteralExpr>(v->init)
        var fixed  = v->storage == StorageClass::Static || v->is_thread
        if v->init != &null && (fixed || fill == &null)
            || cols != &null && (fixed || fill != &null) {
            codegen_ice(
                self.sc->ctx,
                v->range,
                "RuntimeArrayLowering: an array built by an initializer other than a list, or filled rows or rows outside a frame; FeatureGate keeps them out",
            )
        }

        var out: [*Stmt]
        if fixed {
            self._own(v, ra, self._global(at, ra, ext))
            out.push(s)
            return out
        }

        // the extents, each once; the element count is `len`
        var *usize_t? = self.sc->builtin(BuiltinKind::USize)
        var folded    = v->rt_folded && cols == &null
        var *first = self._const(
            at,
            "rtlen",
            usize_t,
            if (folded) => (self.synth.int_literal(
                at,
                v->rt_fold,
                BuiltinKind::USize,
            ))
            else => self._length(ext),
            &out,
        )

        var *len                = first
        var *el                 = ra->element
        var n:   *VariableDecl? = null
        if cols != &null {
            el = unwrap!(runtime_array_of(ra->element))->element
            n = self._const(
                at,
                "rtcols",
                usize_t,
                self._length(unwrap!(cols)),
                &out,
            )

            len = self._const(
                at,
                "rttotal",
                usize_t,
                self._rta(
                    at,
                    PreambleHelper::RtaTotal,
                    [self._use(first, at), self._use(unwrap!(n), at)],
                    &null,
                    usize_t,
                ),
                &out,
            )
        }

        var args: [*Expr]
        if folded || self._fn == &null || !unwrap!(self._fn)->is_generator {
            var *bool_t? = self.sc->builtin(BuiltinKind::Bool)
            var *st = self._const(
                at,
                "rtst",
                bool_t,
                self._rta(
                    at,
                    if (folded) => (PreambleHelper::RtaFoldFits) else => PreambleHelper::RtaFits,
                    [self._use(len, at)],
                    el,
                    bool_t,
                ),
                &out,
            )

            var room: [*Expr]
            if !folded {
                room.push(self._use(st, at))
                if self._closure != &null {
                    unwrap!(self._closure)->dynamic_frame = true
                } else if self._fn != &null {
                    unwrap!(self._fn)->dynamic_frame = true
                }
            }

            room.push(self._use(len, at))
            var *sto = self._frame(
                at,
                el,
                self._rta(
                    at,
                    if (folded) => (PreambleHelper::RtaFoldRoom) else => PreambleHelper::RtaRoom,
                    room,
                    el,
                    usize_t,
                ),
                &out,
            )

            args.push(self._use(st, at))
            args.push(self._use(sto, at))
        }

        if n != &null {
            args.push(self._use(first, at))
            args.push(self._use(unwrap!(n), at))
        }

        args.push(self._use(len, at))

        // raw: the fill loop builds each element, or InitElision proved the
        // default initialisation dead
        var raw = fill != &null || v->init_elided
        var h   = if (raw) => (PreambleHelper::RtaOwnRaw) else => PreambleHelper::RtaOwn
        if n != &null {
            h = if (raw) => (PreambleHelper::RtaRowsRaw) else => PreambleHelper::RtaRows
        }

        self._own(v, ra, self._rta(at, h, args, el, ra))
        out.push(s)
        if fill != &null {
            if fill->repeat_count != &null {
                out.push(self._fill(v, at, unwrap!(fill)->elements[0], el))
            } else {
                for var i: usize = 0; i < fill->elements.size(); ++i {
                    self._build_next(v, at, fill->elements[i], el, &out)
                }
            }
        }

        return out
    }

    /// `::new (next(a)) T(x); step(a)`, pushed on `out`.
    priv fn _build_next(self,
                        v:          *VariableDecl,
                        at:         SourceRange,
                        x:          *Expr,
                        el:         *Type,
                        @inout out: [*Stmt]) {
        var *void_t? = self.sc->builtin(BuiltinKind::Void)
        var *put = CxxNewExpr::create_in_storage(
            self.sc->ctx,
            at,
            self._rta(
                at,
                PreambleHelper::RtaNext,
                [self._use(v, at)],
                &null,
                self.sc->types->pointer(void_t, true),
            ),
            x,
        )

        put->type_          = self.sc->types->pointer(el, true)
        put->value_category = Expr::ValueCategory::RValue
        var *step = self._rta(
            at,
            PreambleHelper::RtaStep,
            [self._use(v, at)],
            &null,
            void_t,
        )

        out.push(ExpressionStmt::create(self.sc->ctx, at, put))
        out.push(ExpressionStmt::create(self.sc->ctx, at, step))
    }

    /// `while more(a) { _build_next }`.
    priv fn _fill(self, v: *VariableDecl, at: SourceRange, x: *Expr, el: *Type) -> *Stmt {
        var body: [*Stmt]
        self._build_next(v, at, x, el, &body)
        var *w = WhileLoopStmt::create(
            self.sc->ctx,
            at,
            self._rta(
                at,
                PreambleHelper::RtaMore,
                [self._use(v, at)],
                &null,
                self.sc->builtin(BuiltinKind::Bool),
            ),
            self.synth.block(at, body),
        )

        w->bounded = true
        return w
    }

    /// `v` is the owner `init` builds, declared by the type C++ deduces.
    priv fn _own(self, v: *VariableDecl, ra: *FixedArrayType, init: *Expr) {
        v->type_     = ra
        v->init      = init
        v->auto_copy = true
    }

    /// `global<T>(len(ext))`.
    priv fn _global(self, at: SourceRange, ra: *FixedArrayType, ext: *Expr) -> *Expr {
        return self._rta(
            at,
            PreambleHelper::RtaGlobal,
            [self._length(ext)],
            ra->element,
            ra,
        )
    }

    /// `len(ext)`: a negative extent, or one past usize, stops the program.
    priv fn _length(self, ext: *Expr) -> *Expr {
        return self._rta(
            ext->range,
            PreambleHelper::RtaLen,
            [ext],
            &null,
            self.sc->builtin(BuiltinKind::USize),
        )
    }

    /// `const __kairo_<hint>K: ty = init`, pushed on `out`.
    priv fn _const(self,
                   at:         SourceRange,
                   const hint: string,
                   ty:         *Type?,
                   init:       *Expr,
                   @inout out: [*Stmt]) -> *VariableDecl {
        var *vd = self.synth.local(at, hint, ty, init)
        vd->storage = StorageClass::Const
        out.push(DeclStmt::create(self.sc->ctx, at, vd))
        return vd
    }

    priv fn _use(self, v: *VariableDecl, at: SourceRange) -> *Expr {
        return self.synth.use_of(v, at, Expr::ValueCategory::LValue)
    }

    /// `h<targ>(args)`, an rvalue of `ty`.
    priv fn _rta(self,
                 at:         SourceRange,
                 h:          PreambleHelper,
                 const args: [*Expr],
                 targ:       *Type?,
                 ty:         *Type?) -> *Expr {
        return self.synth.preamble_call(
            at,
            h,
            args,
            targ,
            ty,
            Expr::ValueCategory::RValue,
        )
    }
}
