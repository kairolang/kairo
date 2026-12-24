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
///     An `ffi "c"` function's takes the pointer alone (ffi_runtime_array),
///     so no length arrives to check. Its body reads a view of its own, of
///     the length the extent says, and each direct call checks the argument
///     before it passes the pointer:
///
///       beside f          fn length_f_a(n: usize) -> usize { return len(n) }
///       in the body       var a' = ffi_view(a, length_f_a(n))
///       f(n', a', k)      ({ var v = ffi_arg<T>(a', length_f_a(n'), ...)
///                            f(n', ffi_data(v), k) })
///
///     n' and a' are locals: SequenceLowering has bound the arguments a
///     check reads, and left the rest in the call, whose temporaries it
///     keeps. The length function (ParamDecl::length_fn) is written in f's
///     file, whose names and literals the extent's tokens index, so a call
///     in any file reads the extent without a node of it.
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
    callee_decl,
    checked_array_index,
    ffi_runtime_array,
    params_of_args,
    runtime_array_extent,
    runtime_array_of,
    runtime_param_extent,
    runtime_rows_extent,
    runtime_size_base,
    strip_parens,
}
import AST::LangItems::{
    LowerTargets,
    PreambleHelper,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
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
    TypeCastExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
    ExpressionStmt,
    IndexedForStmt,
    ReturnStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    FixedArrayType,
    TypeOfType,
}
import AST::RuntimeShape::ExtentRefs
import AST::VisibilityFacts::pin_stem
import AST::Visitor::ASTWriter::{
    ASTWriter,
    ListBuilder,
}
import AST::ZeroSized::{
    ZstVerdict,
    zst_align_queried,
    zst_verdict,
}
import Codegen::CodegenICE::codegen_ice
import Location::SourceRange::SourceRange
import Sema::Expand::ScopedAllocator::ScopedAllocatorExpand
import Sema::Lower::FnForward::DeclRemap
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::NameLookup::NameLookup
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

        self._param_checks(n, &n->params, b)
        self._ffi_views(n, n->body_block)
        self._length_fns(n, &out)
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
        self._param_checks(&null, &n->params, n->body_block)
        return out
    }

    /// `arg(count(p), len(n), ...)` ahead of body `b` for each parameter
    /// `p: [T; n]`: the argument's length against the extent the parameters
    /// before it give, once, at entry, so a call through a `fn` value is
    /// checked too. `of` is the function, null for a closure.
    priv fn _param_checks(self,
                          of:     *FunctionDecl?,
                          params: *FrozenList<*ParamDecl>,
                          b:      *CompoundStmt?) {
        var checks: [*Stmt]
        for var i: usize = 0; i < params->size(); ++i {
            var *p    = (*params)[i]
            var *ext? = runtime_param_extent(p)
            if ext == &null || ffi_runtime_array(of, p) != &null {
                continue
            }

            var at    = p->name.range
            var *use  = self._param(p)
            var *text = self._needs_length(p)

            var *check = self._rta(
                at,
                PreambleHelper::RtaArg,
                [
                    self._count(at, use),
                    self._length(unwrap!(ext)),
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

    /// # `ffi "c"` functions

    /// ffi_runtime_array, for a pass that must not miss rows: they would cross
    /// as a view, which C has no declaration for.
    priv fn _ffi_array(self, f: *FunctionDecl, p: *ParamDecl) -> *FixedArrayType? {
        var *ra? = ffi_runtime_array(f, p)
        if ra == &null
            && f->is_ffi_c()
            && !f->is_imported()
            && runtime_array_of(p->type_) != &null {
            codegen_ice(
                self.sc->ctx,
                p->name.range,
                "RuntimeArrayLowering: rows as a parameter of an 'ffi \"c\"' function; FeatureGate keeps them out",
            )
        }

        return ra
    }

    /// The declaration of `f` whose extents count: the definition, or the first
    /// declaration of a function this build does not define.
    priv static fn _extents_of(f: *FunctionDecl) -> *FunctionDecl {
        var *r? = dyn_cast_if_present<FunctionDecl>(
            NameLookup::representative(f),
        )

        return if (r == &null || r->is_imported()) => (f) else => unwrap!(r)
    }

    /// The parameters of `g` ahead of runtime array `i` that its extent names,
    /// which its length function takes in this order.
    priv static fn _extent_params(g: *FunctionDecl, i: usize) -> [usize] {
        var named = ExtentRefs()
        named.dispatch_expr(unwrap!(runtime_param_extent(g->params[i])))
        var out: [usize]
        for var j: usize = 0; j < i; ++j {
            var *q = g->params[j]
            if q in named.refs {
                out.push(j)
            }
        }

        return out
    }

    /// The length function of runtime-array parameter `i` of `g`, an
    /// _extents_of: `len` of its extent over the parameters the extent names,
    /// each `const`, so a class value is lent. Minted at the first need, in
    /// whichever file that is; g's own file writes the body (_length_fns).
    priv fn _length_fn(self, g: *FunctionDecl, i: usize) -> *FunctionDecl {
        var *p = g->params[i]
        if p->length_fn != &null {
            return cast<FunctionDecl>(unwrap!(p->length_fn))
        }

        var tu = TypeUtil(self.sc)
        var at = p->name.range
        var name = LowerTargets::length_fn(
            tu.decl_name(g),
            LowerTargets::param_spelling(tu.param_name(p), i),
        )

        var *cctx? = NameLookup::ctx_of(g)
        if cctx != &null {
            name += LowerTargets::in_file(pin_stem(cctx->tu))
        }

        var *th = FunctionDecl::create_synth(
            self.sc->ctx,
            at,
            self.synth.ident_for(g, at, name),
            g->semantic_dc,
        )

        th->semantic_dc = g->semantic_dc
        th->lexical_dc  = g->lexical_dc
        th->visibility  = VisibilityKind::Public
        th->is_implicit = true
        th->return_type = self.sc->builtin(BuiltinKind::USize)

        var ps = self.list_builder<*ParamDecl>()
        for j in RuntimeArrayLowering::_extent_params(g, i) {
            var *q          = g->params[j]
            var *ra?        = runtime_array_of(q->type_)
            var ty:  *Type? = q->type_
            if q->is_pack {
                ty = q->pack_type
            } else if ra != &null {
                ty = ra
            }

            var *with = ParamDecl::create(
                self.sc->ctx,
                q->range,
                q->name,
                ty,
                ps.size() as u32,
            )

            with->is_const    = true
            with->semantic_dc = q->semantic_dc
            with->lexical_dc  = q->lexical_dc
            ps.push(with)
        }

        ps.freeze_into(&th->params)
        p->length_fn = th
        return th
    }

    /// The length functions of `g` written beside it, once `g` is lowered.
    priv fn _length_fns(self, g: *FunctionDecl, @inout out: [*Decl]) {
        if RuntimeArrayLowering::_extents_of(g) != g {
            return
        }

        for var i: usize = 0; i < g->params.size(); ++i {
            var *p = g->params[i]
            if self._ffi_array(g, p) == &null {
                continue
            }

            var *th   = self._length_fn(g, i)
            var *ext  = unwrap!(runtime_param_extent(p))
            var *body = CompoundStmt::create(self.sc->ctx, ext->range)
            var b     = self.list_builder<*Stmt>()
            b.push(
                ReturnStmt::create(self.sc->ctx, ext->range, self._length(ext)),
            )

            b.freeze_into(&body->body)
            th->body_block = body
            out.push(th)
        }
    }

    /// The length of runtime-array parameter `i` of `f`: its length function
    /// called on `held`, the local that stands for each parameter of `f` by
    /// position. A null one is the parameter itself, which only f's body has
    /// (`at_call` false).
    priv fn _ffi_length(self,
                        f:          *FunctionDecl,
                        i:          usize,
                        const held: *[*VariableDecl?],
                        at:         SourceRange,
                        at_call:    bool) -> *Expr {
        var *g   = RuntimeArrayLowering::_extents_of(f)
        var args = self.list_builder<*Expr>()
        for j in RuntimeArrayLowering::_extent_params(g, i) {
            var *with? = (*held)[j]
            if with == &null && at_call {
                codegen_ice(
                    self.sc->ctx,
                    at,
                    "RuntimeArrayLowering: an argument an extent names is not bound ahead of its call; SequenceLowering binds it",
                )
            }

            args.push(
                if (with == &null) => (self._param(f->params[j])) else => self._use(
                    unwrap!(with),
                    at,
                ),
            )
        }

        return self.synth.free_call(
            at,
            self._length_fn(g, i),
            &args,
            self.sc->builtin(BuiltinKind::USize),
        )
    }

    /// In the body of `ffi "c"` function `f`, each runtime-array parameter is
    /// the pointer: a view of its length's elements at it, made first, is what
    /// the body names, and what a later extent reads. There is nothing to
    /// compare the length with.
    priv fn _ffi_views(self, f: *FunctionDecl, b: *CompoundStmt?) {
        if b == &null {
            return
        }

        var views: [*Stmt]
        var held:  [*VariableDecl?]
        var rm                      = DeclRemap(self.sc->ctx)
        rm.rename = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p                   = f->params[i]
            var *ra?                 = self._ffi_array(f, p)
            var view: *VariableDecl? = null
            if ra != &null {
                var at = p->name.range
                var *v = self.synth.local(at, "rtview", ra, null)
                var *made = self._rta(
                    at,
                    PreambleHelper::RtaFfiView,
                    [self._param(p), self._ffi_length(f, i, &held, at, false)],
                    &null,
                    ra,
                )

                self._own(v, unwrap!(ra), made)
                views.push(DeclStmt::create(self.sc->ctx, at, v))
                rm.from.push(p)
                rm.to.push(v)
                view = v
            }

            held.push(view)
        }

        if views.size() == 0 {
            return
        }

        rm.remap(unwrap!(b))
        ScopedAllocatorExpand::insert_lead(self.sc, unwrap!(b), views)
    }

    /// Direct call `n`, checked here when its callee takes a runtime array as
    /// the pointer alone (header); `n` itself otherwise. SequenceLowering has
    /// bound each argument a check reads ahead of `n`
    /// (SequenceLowering::_length_args), so nothing is reordered here.
    priv fn _ffi_call(self, n: *CallExpr) -> *Expr {
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(n))
        if f == &null || !f->is_ffi_c() {
            return n
        }

        var params                  = params_of_args(n, unwrap!(f))
        var stmts                   = self.list_builder<*Stmt>()
        var held:  [*VariableDecl?]
        var takes                   = false
        var none:  *VariableDecl?   = null
        for var i: usize = 0; i < f->params.size(); ++i {
            held.push(none)
        }

        for var k: usize = 0; k < n->args.size() && k < params.size(); ++k {
            var **slot = n->args.get(k)
            var i      = params[k]->index as usize
            var *ra?   = self._ffi_array(unwrap!(f), params[k])
            if ra == &null {
                held[i] = RuntimeArrayLowering::_temp_of(*slot)
                continue
            }

            // each view is made ahead of the call, which may move what the
            // next extent reads into its parameter
            var *v = self._checked_view(
                *slot,
                unwrap!(ra),
                params[k],
                self._ffi_length(unwrap!(f), i, &held, (*slot)->range, true),
            )

            stmts.push(DeclStmt::create(self.sc->ctx, v->range, v))
            *slot = self._rta(
                v->range,
                PreambleHelper::RtaFfiData,
                [self._use(v, v->range)],
                &null,
                self.sc->types->pointer(unwrap!(ra)->element, true),
            )

            held[i] = v
            takes   = true
        }

        if !takes {
            return n
        }

        stmts.push(ExpressionStmt::create(self.sc->ctx, n->range, n))
        return self.synth.stmt_expr(n, &stmts, n->type_)
    }

    /// The local argument `e` reads, under an `&`, a move or parentheses.
    priv static fn _temp_of(e: *Expr) -> *VariableDecl? {
        var *x? = strip_parens(e)
        while x != &null {
            var *u? = dyn_cast_if_present<UnaryOperatorExpr>(x)
            var *c? = dyn_cast_if_present<TypeCastExpr>(x)
            if u != &null {
                x = strip_parens(u->operand)
            } else if c != &null {
                x = strip_parens(c->operand)
            } else {
                break
            }
        }

        var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
        return if (id == &null) => &null
               else => dyn_cast_if_present<VariableDecl>(id->resolved_decl)
    }

    /// The local that holds the view of argument `a` of parameter `p`, of
    /// type `ra`, its length checked against `need`.
    priv fn _checked_view(self,
                          a:    *Expr,
                          ra:   *FixedArrayType,
                          p:    *ParamDecl,
                          need: *Expr) -> *VariableDecl {
        var at = a->range

        // an `inout` argument's `&`: the view is taken of the place itself
        var *mk?     = dyn_cast_if_present<UnaryOperatorExpr>(a)
        var *operand = if (mk != &null && mk->is_mode_marker) => (mk->operand) else => a

        // the argument's element type, which names what is in scope here; a
        // generic callee's `T` is not
        var *el = ra->element
        var *have? = dyn_cast_if_present<FixedArrayType>(
            canon_unqual(operand->type_),
        )

        if have != &null {
            el = unwrap!(have)->element
        }

        if p->is_const {
            el = unwrap!(self.sc->types->qualified(el, QUAL_CONST))
        }

        var *view = self._rta(
            at,
            PreambleHelper::RtaFfiArg,
            [operand, need, self._needs_length(p)],
            el,
            ra,
        )

        var *v = self.synth.local(at, "rtview", ra, null)
        self._own(v, ra, view)
        return v
    }

    /// The name of parameter `p`, read.
    priv fn _param(self, p: *ParamDecl) -> *Expr {
        var *use = NamedIdentExpr::create(self.sc->ctx, p->name.range, p->name)
        use->resolved_decl  = p
        use->type_          = p->type_
        use->value_category = Expr::ValueCategory::LValue
        return use
    }

    /// The middle of the message of a failed length check for `p`.
    priv fn _needs_length(self, p: *ParamDecl) -> *Expr {
        var name = self.sc->ctx->get_spelling(p->name)
        return self.synth.text_ptr(
            p->name.range,
            f", but parameter '{name}' needs length ",
        )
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
        if a != &null {
            return self._count(n->range, unwrap!(a))
        }

        var *call? = dyn_cast_if_present<CallExpr>(out)
        return if (call == &null) => (out) else => self._ffi_call(unwrap!(call))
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
