/// --- The Kairo Project ----------------------- AST/Node/Expressions.k --- ///
///
///   Compound expression AST nodes: calls, operators, literals with elements,
///   control-flow, casts, closures and the like.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
/// **Invariant:** Recovery node casting contract:
///
/// When kind == ExprKind::RecoveryExpr and recovery_kind == ExprKind::X,
/// the node was allocated as X and it is ALWAYS safe to cast:
///
///   static_cast<X*>(recovery_expr_ptr)
///
/// This is guaranteed by create_error() on every concrete node class.
/// Sema relies on this invariant for partial recovery type checking.
/// Codegen relies on this to emit defaults for broken nodes.
///
/// DO NOT allocate a bare Expr and set recovery_kind: the cast will
/// read out of bounds. Always use the concrete node's create_error().
ffi "c++" import "Native/Types.hh"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::{
    ConformanceRow,
    InstanceEntry,
}
import AST::ExprFacts::strip_parens
import AST::Kind::ExprKind::ExprKind
import AST::LangItems::{
    LangIntrinsics,
    PreambleHelper,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    AdtCtorForm,
    EnumDecl,
    FnBodyKind,
    FnModifier,
    FunctionDecl,
    GenericParamDecl,
    PanicSetState,
    ParamDecl,
    SlotType,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    MatchCase,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// AssignOperatorExpr::remake bits: the states a whole assignment to a
/// local `finally()` ends was reached in (MoveCheck). Live only: an
/// ordinary assignment. Dead only: it constructs the object again in the
/// storage. Maybe dead, or reached both live and dead: it destroys the
/// object if `live` says one is there, then constructs.
pub const REMAKE_LIVE:  u8 = 1
pub const REMAKE_DEAD:  u8 = 2
pub const REMAKE_MAYBE: u8 = 4

/// CallExpr::finalize: an ordinary call, or `x.finally()` at each stage.
pub enum FinalizeKind derives u8 {
    None = 0,  ///< not a `finally()` call.
    Unchecked, ///< typed by CallTyping; MoveCheck has not decided it.
    Ends,      ///< runs the local's destructor here (its dtor_mode is Elided or Flagged).
    NoEffect,  ///< the local is trivially destroyed: nothing runs (SC305W).
}

/// What a call a lowering makes to stop the program stands for
/// (CallExpr::crash).
pub enum CrashCause derives u8 {
    Null = 0,  ///< an `unwrap!` of a null, and every other call.
    EnumCast,  ///< `v as E`: the value is no variant of a closed enum.
    Downcast,  ///< `p as *D`: the object is not a `D`.
    Unmatched, ///< a complete `match`: the value is none of the variants.
}

/// Requirement `req` of `iface`, as a bound on the dependent type `self_`
/// grants it (CallExpr::dep_req).
pub struct BoundReq {
    pub var self_: *Type         = unset_ptr<Type>()
    pub var iface: *Type         = unset_ptr<Type>()
    pub var req:   *FunctionDecl = unset_ptr<FunctionDecl>()
}

///
///  CallExpr
///  expr(args) function call, method call, constructor call.
///  Callee is any expression. Separate from ChainExpr so sema can resolve
///  the callee expression independently from overload resolution on the args.
///
///  examples:
///    foo(x, y)                callee=NamedIdentExpr("foo")
///    foo.bar(x)               callee=ChainExpr(foo.bar)
///    foo::bar::<T>(x)         callee=ChainExpr(foo::bar::<T>)
///    (get_fn())(x)            callee=CallExpr(get_fn, [])
///    arr[0](x)                callee=SubscriptExpr(arr, 0)
///
pub class CallExpr derives Expr {
    /// the expression being called.
    pub var callee: *Expr = unset_ptr<Expr>()

    /// the argument list. empty for no-arg calls like `foo()`.
    pub var args: FrozenList<*Expr>

    /// Parallel to the CALLEE'S PARAMETERS (`f->params`, `self` included and
    /// occupying slot 0 on a method): the index into `args` of the argument
    /// bound to that parameter, or -1 for "use the parameter's default".
    /// For the pack parameter it is the index of the FIRST pack argument, and
    /// `pack_len` says how many follow it.
    ///
    /// Written once by CallTyping at Selected, and it is the fact CallLowering
    /// reorders from: the argument order at the call site is the user's, the
    /// order C++ needs is the parameter list's, and nothing downstream should
    /// have to re-derive the mapping between them.
    pub var arg_map:  FrozenList<i32>
    pub var pack_len: u32             = 0

    /// A type pack's elements when the arguments did not deduce them:
    /// written (`count<i32, i64>(a, b)`) or the receiver's
    /// (`Row<i32, i64>::make(a, b)`). Argument k of the run converts to
    /// element k. Empty for a deduced pack. Written by CallTyping with
    /// `arg_map`.
    pub var pack_elems: FrozenList<*Type>

    /// A generic callee's registry entry: written by CallTyping at Selected, copied by
    /// OperatorLowering onto the calls it mints. EmitIR spells the instance's
    /// arguments explicitly from it: clang deducing them from the emitted
    /// argument expressions is headroom, and an argument whose C++ type is not
    /// its Kairo type (an int literal typed i64) deduces an instance nobody
    /// homed.
    pub var instance: *InstanceEntry? = null

    /// A constructor call's selected constructor. The callee names the TYPE
    /// (EmitIR spells the type from `type_`), so without this nothing after X
    /// knows which ctor `arg_map` is parallel to. Written by
    /// CallTyping::_ctor_call at Selected.
    pub var ctor_decl: *Decl? = null

    /// An imported function template's clang specialization this call
    /// selected (a `clang::FunctionDecl`) and the HeaderSet it lives in;
    /// null for any other callee. Written by CallTyping at Selected; read by
    /// MoveCheck, which asks what the instance's body moves
    /// (ForeignInstantiate::cxx_moves_out).
    pub var cxx_spec:     unsafe *void = &null
    pub var cxx_spec_set: unsafe *void = &null

    /// The selected callee is one only argument-dependent lookup found: it
    /// is not among the candidates ordinary lookup of the callee's name
    /// gave. Written by CallTyping at Selected, and by OperatorLowering on
    /// the call it mints for a free operator found that way. The Sema
    /// agreement pass compares it with how clang found its callee.
    pub var via_adl: bool = false

    /// A call of a C++ function object, `f(args)` with `f` a value whose
    /// class has `operator()`: the selected operator, which `arg_map` is
    /// parallel to (its `self` is the callee object). EmitIR writes the
    /// call as written and clang picks the same operator. Written by
    /// CallTyping::_functor_call at Selected.
    pub var functor_op: *Decl? = null

    /// A `__builtin_simd_` form's backend form: LANE_PATH_* bits,
    /// each the instruction the function's features have for the form;
    /// 0 is the software path, which gives the same bits everywhere.
    /// Written by LaneLevelCheck from the features of the function the
    /// call is written in; read by EmitIR. For an operand whose type is a
    /// type parameter it is the answer for `f32` lanes (and the 16-byte
    /// lookup), and lane_path_f64 the one for `f64` lanes: the instance
    /// picks; for a concrete operand both are the one answer.
    pub var lane_path:     u8 = 0
    pub var lane_path_f64: u8 = 0

    /// The callee, an `inline` or generic function with no `@target` of its
    /// own, takes or returns a lane vector by value whose form needs a
    /// feature the calling function has and it lacks: it adapts to the
    /// caller instead of being refused. EmitIR makes the call inside the
    /// caller, nothing crossing by value (_adapting_call). Written by
    /// TargetCheck.
    pub var lane_adapt: bool = false

    /// Why the call stops the program, which its callee does not say. Written
    /// by LowerSynth::crash_call and MatchLowering::_policy; one reader,
    /// FnPurityCheck.
    pub var crash: CrashCause = CrashCause::Null

    /// The record a static-member callee is named THROUGH, when that record
    /// is a generic one's instance, so EmitIR spells `Box<int>::zero()`
    /// rather than the bare class template `Box::zero()`, which names no
    /// class. Two writers: CallTyping on a `::` call through `Box<i32>`
    /// (the instance's arguments are on the qualifier and nowhere else), and
    /// CallLowering on a default-thunk call whose owner is generic
    /// (`Box<int>::__kairo_default_m_x()`). Null everywhere else.
    pub var qualifier: *Type? = null

    /// An f-string hole whose value's type only an instance knows
    /// (FormatHole::deferred): `::__kairo_fmt_put(buf, value, name, len,
    /// spec)`, the preamble template that picks the put per instance
    /// (LowerTargets::fmt_dyn), or its two-argument overload
    /// `::__kairo_fmt_put(value, tag)` that holds the value at its hole's
    /// turn. The callee is a placeholder name bound to nothing.
    /// One writer, FStringLowering; one reader, EmitIR.
    pub var fmt_dyn: bool = false

    /// A call of a preamble helper bound to no declaration, minted by a
    /// lowering that names a runtime-support template (ZstLowering's member
    /// read and pointer step, RuntimeArrayLowering's storage and owner), or
    /// a call of an atomic's method, its callee and arguments as written from
    /// CallTyping until AtomicLowering mints the helper's; None on every other
    /// call. `helper_arg` is its
    /// one template argument or null. EmitIR spells
    /// `::<LowerTargets::preamble_helper>  <helper_arg>(args)` and decides
    /// nothing else.
    pub var helper_call: PreambleHelper = PreambleHelper::None
    pub var helper_arg:  *Type?         = null

    /// A call bound to an interface REQUIREMENT (its callee's `semantic_dc`
    /// owner an InterfaceDecl) goes through that interface's witness,
    /// `::N::I_witness<Self, A...>::m(recv, ...)` (Compiler/Spec/Witnesses.md#call-sites).
    /// Written by ExtensionLowering when it puts the receiver in front:
    /// `witness_iface` is the canonical instance of the DECLARING interface,
    /// `witness_self` the canonical Self (a dependent `T` in a generic body).
    /// EmitIR spells the witness from both. Null on every other call.
    /// A qualified call (`Container<i32>::m(x)`) has `witness_iface` earlier:
    /// CallTyping writes the qualifier there, the only place a generic
    /// interface's arguments are, and ConformanceChecking narrows it to the
    /// bound it names before ExtensionLowering reads it.
    pub var witness_iface: *Type? = null
    pub var witness_self:  *Type? = null
    /// A qualified requirement call on a CONCRETE Self (`I::m(x)` with x a
    /// Metric) names no instance to carry its row, so the call carries it.
    /// Written by ConformanceChecking; EmitPlan admits its specialization
    /// from it.
    pub var witness_row: *ConformanceRow? = null

    /// A generic callee's arguments when they are still DEPENDENT, so no
    /// instance exists yet (`inner(Wrap<T>{...})` inside `outer<T>`): what
    /// ConformanceChecking substitutes with each instance of the enclosing
    /// generic, to reach the instances its body needs (M1's transitive
    /// registry, for the witness rows). Written by CallTyping; empty
    /// whenever `instance` is set.
    pub var dep_args: FrozenList<*Type>

    /// A member call Sema left to the instance (`v.size()` with `v` typed
    /// only per instance, under `<T: type>`): every extension member of that
    /// name the TU sees, in no fixed order, then each record's `@implicit
    /// op as` whose result has the member, in ConversionHop's order. An
    /// extension member is no member of the receiver's class, and C++
    /// applies no conversion to find a member, so EmitIR offers these to
    /// the instance after the receiver's own members. Written by
    /// ExtensionLowering; EmitPlan admits each one. Empty on every other
    /// call.
    pub var dep_ext: FrozenList<*Decl>

    /// The same call's requirements of that name that the bounds in scope
    /// grant: in `<U impl I>`, `w.get().m()` on a C++ template over U is I's
    /// `m` in the instances whose receiver is a U, whichever file the
    /// conformance is written in. Tried before the receiver's own member, as
    /// a call on a value typed U binds. Written by ExtensionLowering; EmitPlan
    /// admits each one.
    pub var dep_req: FrozenList<BoundReq>

    /// `x?.f(args)` (Compiler/Spec/Nullables.md#safe-access): the call's OWN result `R`, while the
    /// node is typed what the whole expression is (`R?`, or `R` when it is
    /// already nullable; `void` for a `void` or `-> !` method). Written by
    /// CallTyping; read by CoalesceLowering, whose then-arm is the call
    /// typed `R`. Null on every other call.
    pub var safe_result: *Type? = null

    /// `x in xs` through a user `op in`: the call's operand zero (`xs`, the
    /// receiver, or a free operator's first argument) is the source's RIGHT
    /// operand, evaluated after the other. Written by OperatorLowering;
    /// SequenceLowering binds `x` first when the order is observable.
    pub var recv_last: bool = false

    /// The receiver is only read, though the method takes `self`: the
    /// `op in (self)` of a loop whose binders bind through the type's
    /// `op in (const self)` as well (no mutable `*x`). Written by
    /// IterLowering; ParamPassInference counts the receiver a read.
    pub var recv_reads: bool = false

    /// `x.finally()` / `x.op finally()`, the explicit early destructor call
    /// (Compiler/Spec/Lowering.md#union-storage-locals): what the call does.
    /// CallTyping writes Unchecked (the shape, typed `void`); MoveCheck
    /// decides Ends or NoEffect, or reports. EmitIR reads it.
    pub var finalize: FinalizeKind = FinalizeKind::None

    pub static fn create(ctx: *ASTContext, range: SourceRange, callee: *Expr) -> *CallExpr {
        var *node = unsafe (ctx->alloc<CallExpr>() as *CallExpr)
        node->kind          = ExprKind::CallExpr
        node->range         = range
        node->callee        = callee
        node->pack_len      = 0
        node->arg_map       = create_empty_frozen_list<i32>() // a minted call is positional; nothing may read an unset list.
        node->instance      = &null
        node->ctor_decl     = &null
        node->functor_op    = &null
        node->qualifier     = &null
        node->witness_iface = &null
        node->witness_self  = &null
        node->witness_row   = &null
        node->dep_args      = create_empty_frozen_list<*Type>()
        node->pack_elems    = create_empty_frozen_list<*Type>()
        node->dep_ext       = create_empty_frozen_list<*Decl>()
        node->dep_req       = create_empty_frozen_list<BoundReq>()
        node->safe_result   = &null
        node->recv_last     = false
        node->recv_reads    = false
        node->finalize      = FinalizeKind::None
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *CallExpr {
        var *node = unsafe (ctx->alloc<CallExpr>() as *CallExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::CallExpr
        node->range         = range
        node->pack_len      = 0
        node->arg_map       = create_empty_frozen_list<i32>() // a minted call is positional; nothing may read an unset list.
        node->instance      = &null
        node->ctor_decl     = &null
        node->functor_op    = &null
        node->qualifier     = &null
        node->witness_iface = &null
        node->witness_self  = &null
        node->witness_row   = &null
        node->dep_args      = create_empty_frozen_list<*Type>()
        node->pack_elems    = create_empty_frozen_list<*Type>()
        node->dep_ext       = create_empty_frozen_list<*Decl>()
        node->dep_req       = create_empty_frozen_list<BoundReq>()
        node->recv_last     = false
        node->recv_reads    = false
        node->finalize      = FinalizeKind::None
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::CallExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::CallExpr
    }

    fn arg_count(self) -> usize {
        return self.args.size()
    }
}

///
///  NamedArgExpr
///  `name: value` in an argument list.
///
/// A label is not an expression, so this is not an operator node: a `:`
/// operator token would force every reader of an argument list to recognise
/// that shape and step around the lhs.
/// Placement (CallTyping) reads `name`; everything else reads `value`.
///
pub class NamedArgExpr derives Expr {
    /// the parameter name written at the call site.
    pub var name: Token

    /// the argument value.
    pub var value: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx:   *ASTContext,
                         range: SourceRange,
                         name:  Token,
                         value: *Expr) -> *NamedArgExpr {
        var *node = unsafe (ctx->alloc<NamedArgExpr>() as *NamedArgExpr)
        node->kind  = ExprKind::NamedArgExpr
        node->range = range
        node->name  = name
        node->value = value
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *NamedArgExpr {
        var *node = unsafe (ctx->alloc<NamedArgExpr>() as *NamedArgExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::NamedArgExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::NamedArgExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::NamedArgExpr
    }
}

/// What the consumer of `x[i]` does with the element: which form a split
/// subscript (a type that declares `op []=`) selects. The values are the
/// encoding of SubscriptExpr::place_ctx.
pub enum PlaceCtx derives u8 {
    Read = 0, ///< the read form, `op []`; never the place form.
    Write, ///< the place form, `op []=`: `=`, `op=`, `++`, `--`, a member written through.
    Soft, ///< the place form on a mutable container, else the read form: `&x[i]`, `for *e in`.
    Bind, ///< `var t = a[i..j]`: as Soft.
    Recv, ///< a method receiver: as Soft, then the read form unless the method takes `self`.
    Store, ///< the whole left side of a plain `=` whose result nothing reads: the setter form of `op []=` when one takes the index and the value, else as Write.
}

///
///  SubscriptExpr
///  expr[index] element access or slice.
///  For slices, index is a RangeExpr (e.g. arr[1..3]).
///
///  examples:
///    arr[0]       element access
///    arr[1..3]    slice (index is RangeExpr)
///    arr[..3]     slice from start
///    mat[i][j]    nested: base is another SubscriptExpr
///
pub class SubscriptExpr derives Expr {
    /// the expression being indexed.
    pub var base: *Expr = unset_ptr<Expr>()

    /// the index or range expression inside the brackets.
    pub var index: *Expr = unset_ptr<Expr>()

    /// The user operator overload resolution selected, or null for a builtin
    /// operator. Written by X (OperatorTyping / MemberTyping / CastTyping),
    /// read by OperatorLowering, which rewrites the node into the call.
    pub var resolved_op: *Decl? = null
    pub var op_via_free: bool   = false ///< a free `op` found by ADL (every operand is an argument).
    /// The registry entry of a GENERIC `op []`'s instance (a member
    /// template's, or a bound's generic requirement), as on
    /// BinaryOperatorExpr.
    pub var op_instance: *InstanceEntry? = null
    /// What the use does with the element, set by its consumer before it
    /// types the subscript: which form a SPLIT subscript (a type that
    /// declares `op []=`) selects. A PlaceCtx as u8;
    /// 0 is a read. A type with no `op []=` ignores it. Written by X only.
    pub var place_ctx: u8 = 0
    /// A builtin subscript of a fixed array whose index is proven below the
    /// extent (a constant, or the binder of a bounded loop over it): EmitIR
    /// spells no bounds check. False means checked, so a node no pass has
    /// looked at is never left unchecked. Written by ArrayIndexCheck and
    /// IterLowering.
    pub var in_bounds: bool = false

    pub static fn create(ctx:   *ASTContext,
                         range: SourceRange,
                         base:  *Expr,
                         index: *Expr) -> *SubscriptExpr {
        var *node = unsafe (ctx->alloc<SubscriptExpr>() as *SubscriptExpr)
        node->kind        = ExprKind::SubscriptExpr
        node->range       = range
        node->base        = base
        node->index       = index
        node->resolved_op = &null
        node->op_via_free = false
        node->op_instance = &null
        node->place_ctx   = PlaceCtx::Read as u8
        node->in_bounds   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SubscriptExpr {
        var *node = unsafe (ctx->alloc<SubscriptExpr>() as *SubscriptExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::SubscriptExpr
        node->range         = range
        node->resolved_op   = &null
        node->op_via_free   = false
        node->op_instance   = &null
        node->place_ctx     = 0
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::SubscriptExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::SubscriptExpr
    }
}

/// Where a Slice-typed list literal's backing array lives. X decides;
/// ListLiteralLowering renders.
pub enum ListStorage derives u8 {
    FullExpr = 0, ///< a temporary: dies at the end of the full-expression.
    Extended,     ///< a named local in the scope of the `var` it initializes.
    Pack,         ///< FullExpr, of the values a one-type pack takes: the callee's own.
}

/// CallExpr::lane_path bits.
pub
const LANE_PATH_FMA: u8 = 1 ///< the fused multiply-add instruction
pub
const LANE_PATH_SQRT: u8 = 2 ///< the square root instruction
pub
const LANE_PATH_MINMAX: u8 = 4 ///< the backend's inline IEEE minimum / maximum
pub
const LANE_PATH_PSHUFB: u8 = 8 ///< x86 `ssse3` byte shuffle for a 16-byte lookup
pub
const LANE_PATH_TBL: u8 = 16 ///< aarch64 one-table byte lookup
pub
const LANE_PATH_SWIZZLE: u8 = 32 ///< wasm32 `simd128` byte swizzle
pub
const LANE_PATH_SCALAR: u8 = 64 ///< per lane on the scalar unit (the vector one flushes): with FMA / SQRT, or alone for reduce_add / reduce_mul

///
///  ListLiteralExpr
///  [1, 2, 3]
///
pub class ListLiteralExpr derives Expr {
    pub var elements: FrozenList<*Expr>
    /// `[x; n]`, the repeat literal: `n` elements, each the expression
    /// `elements[0]`, evaluated once per element. Null for a written list.
    pub var repeat_count: *Expr?
    /// The count of a `[x; n]` whose `n` LiteralTyping folded
    /// (`repeat_known`): the list has that many elements, all `elements[0]`.
    pub var repeat_n:     u64  = 0
    pub var repeat_known: bool = false
    /// The count is the length of the `[T; N]` it builds, which only an
    /// instance knows: RuntimeArrayLowering fills the array in a loop.
    pub var repeat_extent: bool = false

    /// Written by X (LiteralTyping / StmtTyping), read by ListLiteralLowering.
    /// The TARGET is `type_` itself: `[T; N]`, Slice or Vector.
    pub var storage:    ListStorage = ListStorage::FullExpr
    pub var slice_ctor: *Decl?      = null ///< Slice(data, len); set for a Slice or non-empty Vector target.
    pub var owner_ctor: *Decl?      = null ///< Vector(items), or Vector() when empty; set for a Vector target.

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *ListLiteralExpr {
        var *node = unsafe (ctx->alloc<ListLiteralExpr>() as *ListLiteralExpr)
        node->kind          = ExprKind::ListLiteralExpr
        node->range         = range
        node->storage       = ListStorage::FullExpr
        node->slice_ctor    = &null
        node->owner_ctor    = &null
        node->repeat_count  = &null
        node->repeat_n      = 0
        node->repeat_known  = false
        node->repeat_extent = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// How many elements the list has: `repeat_n` for a repeat literal
    /// with a folded count.
    pub fn length(self) -> usize {
        return if (self.repeat_count != &null) => (self.repeat_n as usize)
               else => self.elements.size()
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ListLiteralExpr {
        var *node = unsafe (ctx->alloc<ListLiteralExpr>() as *ListLiteralExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::ListLiteralExpr
        node->range         = range
        node->storage       = ListStorage::FullExpr
        node->slice_ctor    = &null
        node->owner_ctor    = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ListLiteralExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ListLiteralExpr
    }
}

///
///  InitListExpr
///  { a, b, c }: the C++ braced-init-list. Lower/ mints it; nothing parses into it.
///
pub class InitListExpr derives Expr {
    pub var elements: FrozenList<*Expr>
    /// `[x; N]`: `repeat_n` elements, each `elements[0]` evaluated anew.
    pub var repeat:   bool = false
    pub var repeat_n: u64  = 0

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *InitListExpr {
        var *node = unsafe (ctx->alloc<InitListExpr>() as *InitListExpr)
        node->kind     = ExprKind::InitListExpr
        node->range    = range
        node->repeat   = false
        node->repeat_n = 0
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub fn length(self) -> usize {
        return if (self.repeat) => (self.repeat_n as usize) else => self.elements.size()
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::InitListExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::InitListExpr
    }
}

///
///  StmtExpr
///  ({ s0; s1; e; }): the value is the last statement, an ExpressionStmt.
///
pub class StmtExpr derives Expr {
    pub var body: *CompoundStmt = unset_ptr<CompoundStmt>()
    /// A `try` expression's arm that LEAVES instead of producing a value:
    /// `catch => return v`, `=> break`, `=> continue` (Compiler/Spec/Panic.md#try-and-arms). The
    /// body is exactly that one jump statement, with no trailing value; the
    /// expression has type `!`, so it fits beside arms of any type. The
    /// parser writes it (ExprParse::_parse_jump_arm); PanicLowering renders
    /// it (a `return` inside a GNU statement expression returns from the
    /// enclosing function, §4.5a E).
    pub var is_jump: bool = false
    /// The `try` this block is lowered from (PanicLowering), null for any other.
    /// The block gives a stored value, so the literals of the arms are found
    /// only here (_number_marks). Read for its shape and its types, never spelled.
    pub var tried: *Expr? = null
    /// The storage the block opens with (VariableDecl::starts_empty) lives
    /// to the end of the whole expression around the block, not to the
    /// block's own: the argument of a base initializer, which no statement
    /// stands ahead of. SequenceLowering writes it, EmitIR::_outliving
    /// renders it.
    pub var outlives: bool = false
    /// The type that the value of such a block is given in
    pub var value_type: SlotType = SlotType::Body
    /// `({ call; () })`, a `void` call whose value is used
    /// (UnitLowering::unit_after), or the writes of a split assignment to a
    /// lane or a bit-field (SequenceLowering::_split_write): a block from the
    /// source of the same shape ends the temporaries of its statements, and
    /// this one does not.
    pub var unit_after: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, body: *CompoundStmt) -> *StmtExpr {
        var *node = unsafe (ctx->alloc<StmtExpr>() as *StmtExpr)
        node->kind  = ExprKind::StmtExpr
        node->range = range
        node->body  = body
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::StmtExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::StmtExpr
    }
}

///
///  VariantInitExpr
///  An ADT enum variant built in place. `fields` are the payload in
///  declaration order; `source_order[i]` is the position field i was written
///  at. One writer: VariantInitLowering, which mints it, typed as the enum and
///  an rvalue, in place of the construction X checked. EmitIR spells it as the
///  tagged constructor the variant's AdtCtorForm names: the fields passed
///  in order, or a lambda that returns the payload struct. A
///  plain enum's variant never becomes one: it is a value, and its `.V` is
///  lowered to the enumerator's name.
///
pub class VariantInitExpr derives Expr {
    /// The pattern EnumDecl: a `*Decl`, as every decl link in this file is.
    pub var en:           *Decl?            = null
    pub var variant:      u32               = 0 ///< position in en->variants.
    pub var fields:       FrozenList<*Expr> ///< declaration order; empty for a nullary variant.
    pub var source_order: FrozenList<u32> ///< parallel to fields.
    /// A generic ADT's variant (AdtCtorForm::Both): this site's instance is
    /// concrete and every field moves, so the field constructor is called.
    /// Otherwise the lambda one, which every such variant has. One writer:
    /// EnumLayoutLowering.
    pub var field_ctor: bool = false
    /// A pack-expanded variant's construction: the pack element built
    /// (`variant`'s expanded index is variant + pack_index) and its type,
    /// what the payload's pack-typed fields hold. -1 / null otherwise.
    pub var pack_index: i32    = -1
    pub var pack_elem:  *Type? = null
    /// A lang item with a site slot (EnumDecl::adt_site_field: the Panic
    /// lang item's u32 beside the tag, Compiler/Spec/Panic.md#site-ids): the site id this
    /// construction stores there, in the same word as the tag. 0 stores
    /// none. One writer: PanicLowering (a `panic X`).
    pub var site: u32 = 0

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         en:      *Decl,
                         variant: u32) -> *VariantInitExpr {
        var *node = unsafe (ctx->alloc<VariantInitExpr>() as *VariantInitExpr)
        node->kind         = ExprKind::VariantInitExpr
        node->range        = range
        node->en           = en
        node->variant      = variant
        node->fields       = create_empty_frozen_list<*Expr>()
        node->source_order = create_empty_frozen_list<u32>()
        node->field_ctor   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *VariantInitExpr {
        var *node = unsafe (ctx->alloc<VariantInitExpr>() as *VariantInitExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::VariantInitExpr
        node->range         = range
        node->en            = &null
        node->variant       = 0
        node->fields        = create_empty_frozen_list<*Expr>()
        node->source_order  = create_empty_frozen_list<u32>()
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// The payload is built by a closure the enum's constructor calls
    /// (AdtCtorForm::Lambda), so what the fields' values make ends there and
    /// not with the statement. EmitIR writes the closure by this answer.
    pub fn in_closure(const self) -> bool {
        var *en? = dyn_cast_if_present<EnumDecl>(self.en)
        if en == &null || (self.variant as usize) >= en->variants.size() {
            return false
        }

        var *v = en->variants[self.variant as usize]
        return v->payload.size() > 0
            && v->adt_ctor != AdtCtorForm::Fields
            && !(v->adt_ctor == AdtCtorForm::Both && self.field_ctor)
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::VariantInitExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::VariantInitExpr
    }
}

///
///  TupleLiteralExpr
///  (1, "two", 3.0)
///
pub class TupleLiteralExpr derives Expr {
    pub var elements: FrozenList<*Expr>

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *TupleLiteralExpr {
        var *node = unsafe (ctx->alloc<TupleLiteralExpr>() as *TupleLiteralExpr)
        node->kind  = ExprKind::TupleLiteralExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TupleLiteralExpr {
        var *node = unsafe (ctx->alloc<TupleLiteralExpr>() as *TupleLiteralExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::TupleLiteralExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::TupleLiteralExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::TupleLiteralExpr
    }
}

///
///  SetLiteralExpr
///  {1, 2, 3}
///
pub class SetLiteralExpr derives Expr {
    pub var elements: FrozenList<*Expr>

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *SetLiteralExpr {
        var *node = unsafe (ctx->alloc<SetLiteralExpr>() as *SetLiteralExpr)
        node->kind  = ExprKind::SetLiteralExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SetLiteralExpr {
        var *node = unsafe (ctx->alloc<SetLiteralExpr>() as *SetLiteralExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::SetLiteralExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::SetLiteralExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::SetLiteralExpr
    }
}

///
///  MapLiteralExpr
///  {"key": value, "other": value2}
///
pub class MapLiteralExpr derives Expr {
    pub struct Entry {
        pub var key:   *Expr       = unset_ptr<Expr>()
        pub var value: *Expr       = unset_ptr<Expr>()
        pub var range: SourceRange
    }

    pub var entries: FrozenList<Self::Entry>

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *MapLiteralExpr {
        var *node = unsafe (ctx->alloc<MapLiteralExpr>() as *MapLiteralExpr)
        node->kind  = ExprKind::MapLiteralExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *MapLiteralExpr {
        var *node = unsafe (ctx->alloc<MapLiteralExpr>() as *MapLiteralExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::MapLiteralExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::MapLiteralExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::MapLiteralExpr
    }
}

/// `of`, the value of a field or one element of the list written for it, typed
/// for a field that is a `number`: a specialization of the generic record gives the
/// field that type, where the first declaration gives it another. One writer:
/// ControlTyping. No check meets it: what holds of `of` is reported there alone.
pub struct ValueForm {
    pub var of:     *Expr
    pub var number: *Type
    pub var value:  *Expr
    /// A check past typing found that `value` is no value for the field: an
    /// instance that needs it is refused as if it had never typed.
    pub var dropped: bool = false
    /// Some declaration gives the field a type that is no number (IfExpr::in_class).
    pub var in_class: bool = false
    /// IfExpr::open.
    pub var open: FrozenList<*Type>
}

pub struct InitField {
    pub var name:  Token       ///< field name token
    pub var value: *Expr?      ///< initializer expression
    pub var range: SourceRange ///< range covering `name: value`
    /// The FieldDecl this field fills: a variant's payload field, or a
    /// record's field (EmitIR still matches a record's fields by name).
    /// Null until X (ControlTyping) checks the field, and left null on a
    /// field the record does not have or that an earlier field already
    /// gave. A lowering that mints an initializer writes its own. Read by
    /// VariantInitLowering, MoveCheck, LowerSynth (the order a variant's
    /// fields are written in) and NamingFixIts.
    pub var field_decl: *Decl? = null
    /// `value` as X typed it. Lowering replaces `value` and keeps this one,
    /// so EmitIR still finds the literals in the arms of a `match`
    /// (_number_marks). Read for its shape and its types, never spelled.
    pub var typed: *Expr? = null
    /// `value` in each other number type a specialization gives the field. The
    /// first lowering (FieldForm) moves them into `value`; no walk enters them
    /// before, but one that defines RecursiveASTVisitor::traverse_value_forms.
    pub var forms: FrozenList<ValueForm>
}

///
///  NamedInitializerExpr
///  Point { x: 1, y: 2 }
///
pub class NamedInitializerExpr derives Expr {
    /// the type being initialized. ChainExpr or NamedIdentExpr; null for the
    /// dotted form, and for an initializer Lower/ mints (RangeLowering), which
    /// EmitIR spells from `type_`.
    pub var type_expr: *Expr?
    pub var ctx:       *ASTContext = unset_ptr<ASTContext>()
    /// field initializers in source order.
    pub var fields: FrozenList<InitField>
    /// `.Variant` / `.Variant { .. }`: a variant of the enum the expected type
    /// names, so there is no head to resolve and `dotted_name` is the
    /// variant's name. A null `type_expr` alone does not say this: a minted
    /// initializer has none either. One writer: the parser
    /// (ExprParse::_parse_dotted_variant).
    pub var is_dotted:   bool  = false
    pub var dotted_name: Token
    /// The braces were written. Always true with a head; the dotted form may
    /// stand alone (`.None`), which a variant without a payload must and one
    /// with a payload must not. One writer: the parser.
    pub var has_braces: bool = true
    /// The EnumVariantDecl this initializer builds (`E::V { .. }`,
    /// `.V { .. }`, `.V`), the pattern enum's own, once X has checked the
    /// fields against its payload; null for a record's initializer and for a
    /// construction that failed. One writer: X (ControlTyping); read through
    /// variant_decl_of. VariantInitLowering replaces the node.
    pub var variant_decl: *Decl? = null
    /// variant_decl is pack-expanded: the element its payload's type picked
    /// (ControlTyping::_check_variant); -1 otherwise.
    pub var variant_pack: i32 = -1
    /// Built field by field in the storage it fills, each field in place,
    /// in the order of `fields` (raw_ordered). One writer: SequenceLowering,
    /// only on the initializer of a local or a part of one.
    pub var raw_order: bool = false
    /// Of a dependent record: every value stands in the braces of an
    /// aggregate, at its field (in_braces). One writer: ZstLowering.
    pub var in_braces: bool = false
    /// Of one in_braces: a class that keeps a field unset is served too
    /// (serves_unset). The same writer.
    pub var unset_too: bool = false
    /// Of a dependent record: every value means the same evaluated in a
    /// function of its own (values_apart). The same writer.
    pub var apart: bool = false

    pub static fn create(ctx:       *ASTContext,
                         range:     SourceRange,
                         type_expr: *Expr?) -> *NamedInitializerExpr {
        var *node = unsafe (ctx->alloc<NamedInitializerExpr>() as *NamedInitializerExpr)
        node->kind         = ExprKind::NamedInitializerExpr
        node->range        = range
        node->type_expr    = type_expr
        node->ctx          = ctx
        node->fields       = create_empty_frozen_list<InitField>() // the bare dotted form has no braces to fill it.
        node->is_dotted    = false
        node->dotted_name  = Token()
        node->has_braces   = true
        node->variant_decl = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *NamedInitializerExpr {
        var *node = unsafe (ctx->alloc<NamedInitializerExpr>() as *NamedInitializerExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::NamedInitializerExpr
        node->range         = range
        node->ctx           = ctx
        node->fields        = create_empty_frozen_list<InitField>()
        node->is_dotted     = false
        node->dotted_name   = Token()
        node->has_braces    = true
        node->variant_decl  = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::NamedInitializerExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::NamedInitializerExpr
    }
}

/// The EnumVariantDecl X recorded on `e` as the variant it builds, or null.
/// A construction is written as one of three nodes: an initializer
/// (`E::V { .. }`, `.V`), a path (`Opt::None`), a bare name (`None` inside its
/// enum), and each carries the fact as its own `variant_decl`. One reader
/// for the three.
pub fn variant_decl_of(e: *Expr?) -> *Decl? {
    if e == &null {
        return &null
    }

    if isa<NamedInitializerExpr>(e) {
        return cast<NamedInitializerExpr>(e)->variant_decl
    }

    if isa<ChainExpr>(e) {
        return cast<ChainExpr>(e)->variant_decl
    }

    if isa<NamedIdentExpr>(e) {
        return cast<NamedIdentExpr>(e)->variant_decl
    }

    return &null
}

///
///  AnonInitializerExpr
///  { .x: 1, .y: 2 }
///  Sema infers the type from context (assignment target, return type, etc.).
///
pub class AnonInitializerExpr derives Expr {
    pub var fields: FrozenList<InitField>
    pub var ctx:    *ASTContext           = unset_ptr<ASTContext>()
    /// As NamedInitializerExpr's.
    pub var raw_order: bool = false
    pub var in_braces: bool = false
    pub var unset_too: bool = false
    pub var apart:     bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *AnonInitializerExpr {
        var *node = unsafe (ctx->alloc<AnonInitializerExpr>() as *AnonInitializerExpr)
        node->kind  = ExprKind::AnonInitializerExpr
        node->range = range
        node->ctx   = ctx
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *AnonInitializerExpr {
        var *node = unsafe (ctx->alloc<AnonInitializerExpr>() as *AnonInitializerExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::AnonInitializerExpr
        node->range         = range
        node->ctx           = ctx
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::AnonInitializerExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::AnonInitializerExpr
    }
}

/// `e` is an initializer built field by field in the storage it fills
/// (raw_order), or an array literal with an element that is one: no prvalue
/// stands for it, since its fields run in the order written and a prvalue's
/// run in declaration order. Only what gives it that storage builds it: the
/// declaration of a local, or the statement a borrowed one is made in.
pub fn raw_ordered(e: *Expr?) -> bool {
    if e == &null {
        return false
    }

    if isa<NamedInitializerExpr>(e) {
        return cast<NamedInitializerExpr>(e)->raw_order
    }

    if isa<AnonInitializerExpr>(e) {
        return cast<AnonInitializerExpr>(e)->raw_order
    }

    var elements = create_empty_frozen_list<*Expr>()
    if isa<ListLiteralExpr>(e) {
        elements = cast<ListLiteralExpr>(e)->elements
    } else if isa<InitListExpr>(e) {
        elements = cast<InitListExpr>(e)->elements
    }

    for var i: usize = 0; i < elements.size(); ++i {
        if raw_ordered(elements[i]) {
            return true
        }
    }

    return false
}

/// Marks the initializer `e` as built in the order written (raw_order).
pub fn set_raw_order(e: *Expr) {
    if isa<NamedInitializerExpr>(e) {
        cast<NamedInitializerExpr>(e)->raw_order = true
    } else if isa<AnonInitializerExpr>(e) {
        cast<AnonInitializerExpr>(e)->raw_order = true
    }
}

/// `e` is braces on a dependent record with a value that no function of its own
/// can evaluate, at or after one that is built in its field, so only the braces
/// of an aggregate build it: an instance whose class is none does not compile,
/// but for the one serves_unset names.
pub fn in_braces(e: *Expr) -> bool {
    return isa<NamedInitializerExpr>(e) && cast<NamedInitializerExpr>(e)->in_braces
        || isa<AnonInitializerExpr>(e) && cast<AnonInitializerExpr>(e)->in_braces
}

/// `e`, in_braces, also builds the instance whose class keeps a field unset: its
/// values are assigned there. Both stand in a closure called at once, so no value
/// of `e` leaves the function.
pub fn serves_unset(e: *Expr) -> bool {
    return isa<NamedInitializerExpr>(e) && cast<NamedInitializerExpr>(e)->unset_too
        || isa<AnonInitializerExpr>(e) && cast<AnonInitializerExpr>(e)->unset_too
}

/// `e` is braces on a dependent record with a `[x; N]` in them, and each of its
/// values means the same evaluated in a function of its own: `x` may be written
/// once, as a function its elements call.
pub fn values_apart(e: *Expr) -> bool {
    return isa<NamedInitializerExpr>(e) && cast<NamedInitializerExpr>(e)->apart
        || isa<AnonInitializerExpr>(e) && cast<AnonInitializerExpr>(e)->apart
}

/// Marks the initializer `e` as one values_apart holds for.
pub fn set_values_apart(e: *Expr) {
    if isa<NamedInitializerExpr>(e) {
        cast<NamedInitializerExpr>(e)->apart = true
    } else if isa<AnonInitializerExpr>(e) {
        cast<AnonInitializerExpr>(e)->apart = true
    }
}

/// Marks the initializer `e` as built in braces (in_braces), with `unset` for
/// a class that keeps a field unset too (serves_unset).
pub fn set_in_braces(e: *Expr, unset: bool) {
    if isa<NamedInitializerExpr>(e) {
        cast<NamedInitializerExpr>(e)->in_braces = true
        cast<NamedInitializerExpr>(e)->unset_too = unset
    } else if isa<AnonInitializerExpr>(e) {
        cast<AnonInitializerExpr>(e)->in_braces = true
        cast<AnonInitializerExpr>(e)->unset_too = unset
    }
}

///
///  UnaryOperatorExpr
///  prefix:  !x  -x  ~x  &x  *x  ++x  --x
///  postfix: x++  x--  x...
///
pub class UnaryOperatorExpr derives Expr {
    pub enum Fix derives u8 {
        Prefix,
        Postfix,
    }

    pub var operand:  *Expr     = unset_ptr<Expr>()
    pub var op_token: Token ///< the operator token (!, -, *, &, ++, --, etc.)
    pub var fix:      Self::Fix
    /// `&x` in argument position, bound to an `@inout` parameter: the `&` is
    /// the call-site MARKER, not address-of. Set by CallTyping after overload
    /// selection (the parser cannot know the callee); `type_` is then the
    /// operand's type and the node is an lvalue. Codegen emits the operand
    /// bare. False for every other `&`.
    pub var is_mode_marker: bool = false
    /// `&e` on a prvalue: the address of its materialized temporary, spelled
    /// `::__kairo_tmp(e)`. Written by ExtensionLowering only. SequenceLowering
    /// binds `e`, never the pointer.
    pub var materialize: bool = false
    /// `v`, a field's value in a struct literal, not evaluated where it is
    /// written: the constructor that takes it evaluates it once, where it
    /// builds the field, so it is built in place. `type_` is the field's.
    /// Nothing leaves `v`, and no temporary of its is seen after it.
    /// Written by ZstLowering only, on a prefix `+`; EmitIR renders it as a
    /// closure (_deferred).
    pub var deferred: bool = false
    /// `++`/`--`/`-`/`~` on an integer whose overflow is proven impossible
    /// (IterLowering's induction variable): EmitIR prints C++'s own operator,
    /// whose UB is then unreachable, instead of the wrapping form. Never
    /// inferred by the emitter.
    pub var no_wrap: bool = false
    /// `const &x`: the address of `x` as a pointer to const, `*const T`
    /// (pointers.mdx). Written by the parser only; the range starts at the
    /// `const`. Only on a prefix `&`.
    pub var const_addr: bool = false

    /// The user operator overload resolution selected, or null for a builtin
    /// operator. Written by X (OperatorTyping / MemberTyping / CastTyping),
    /// read by OperatorLowering, which rewrites the node into the call.
    pub var resolved_op: *Decl? = null
    pub var op_via_free: bool   = false ///< a free `op` found by ADL (every operand is an argument).
    /// The registry entry of a GENERIC free operator's instance, written by X
    /// with resolved_op. OperatorLowering copies it onto the
    /// call it mints, and EmitIR spells the instance's arguments from it.
    pub var op_instance: *InstanceEntry? = null
    /// A narrowed `*x` (Compiler/Spec/Nullables.md#aliases-and-closures, §4): `x` is a closure's pointer
    /// capture of a `T?` the nullness analysis proved non-null here, so the
    /// dereference is typed `T` and this holds the `T?` it was. Null for
    /// every other use. One writer: X (NullnessFlow::read_value); one
    /// reader, NarrowedAccessLowering, which makes it `(*x).__value()`.
    pub var narrowed_from: *Type? = null

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         operand:  *Expr?,
                         op_token: Token,
                         fix:      Self::Fix) -> *UnaryOperatorExpr {
        var *node = unsafe (ctx->alloc<UnaryOperatorExpr>() as *UnaryOperatorExpr)
        node->kind  = ExprKind::UnaryOperatorExpr
        node->range = range
        node->operand = unwrap!(operand)
        // Unwrapped: an operator from a macro body arrives as TkMacroExpand,
        // and every reader of op_token.kind (Sema's operator typing, the
        // printer, EmitIR) wants the operator. The range stays the wrapped
        // token's, so diagnostics still point at the invocation.
        node->op_token       = ctx->unwrap_token(op_token)
        node->fix            = fix
        node->is_mode_marker = false
        node->materialize    = false
        node->deferred       = false
        node->no_wrap        = false
        node->const_addr     = false
        node->resolved_op    = &null
        node->op_via_free    = false
        node->op_instance    = &null
        node->narrowed_from  = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *UnaryOperatorExpr {
        var *node = unsafe (ctx->alloc<UnaryOperatorExpr>() as *UnaryOperatorExpr)
        node->kind           = ExprKind::RecoveryExpr
        node->recovery_kind  = ExprKind::UnaryOperatorExpr
        node->range          = range
        node->is_mode_marker = false
        node->materialize    = false
        node->deferred       = false
        node->no_wrap        = false
        node->resolved_op    = &null
        node->op_via_free    = false
        node->op_instance    = &null
        node->narrowed_from  = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::UnaryOperatorExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::UnaryOperatorExpr
    }

    pub fn is_prefix(self) -> bool {
        return self.fix == Self::Fix::Prefix
    }

    pub fn is_postfix(self) -> bool {
        return self.fix == Self::Fix::Postfix
    }
}

/// How a comparison with no operator of its own is rendered from the one it
/// was derived from (C++20's rewritten candidates, minus the reversed ones).
/// Written by X beside `resolved_op`; read by OperatorLowering, which never
/// looks an operator up again.
pub enum OpRewrite derives u8 {
    None = 0, ///< resolved_op is the operator itself.
    Not,      ///< `a != b` from `op ==`:  `!(a.op==(b))`.
    Cmp,      ///< `a < b`, `a == b` and friends from `op <=>`:  `((a.op<=>(b)) as i8) <op> 0`.
}

///
///  BinaryOperatorExpr
///  x + y | x && y | x == y | x << y | x ** y | etc.
///
pub class BinaryOperatorExpr derives Expr {
    pub var lhs:      *Expr = unset_ptr<Expr>()
    pub var rhs:      *Expr = unset_ptr<Expr>()
    pub var op_token: Token

    /// The user operator overload resolution selected, or null for a builtin
    /// operator. Written by X (OperatorTyping / MemberTyping / CastTyping),
    /// read by OperatorLowering, which rewrites the node into the call.
    pub var resolved_op: *Decl?    = null
    pub var op_via_free: bool      = false ///< a free `op` found by ADL (every operand is an argument).
    pub var op_rewrite:  OpRewrite = OpRewrite::None
    /// `==` / `!=` on two values of one ADT enum that declares no `op ==`:
    /// equal when the variants are, whatever the payloads. resolved_op stays
    /// null (no operator is bound), and OperatorLowering rewrites the node
    /// into a builtin compare of the two tag fields. One writer: X
    /// (OperatorTyping).
    pub var tag_eq: bool = false
    /// `+`/`-`/`*` whose overflow is proven impossible: C++'s own operator,
    /// not the wrapping form (see UnaryOperatorExpr::no_wrap). On `<<` /
    /// `>>`: the count is proven in [0, W), so EmitIR leaves its mask out;
    /// X sets it for a constant or masked count, ArrayIndex for a range
    /// loop's binder.
    pub var no_wrap: bool = false
    /// The registry entry of a GENERIC free operator's instance, written by X
    /// with resolved_op. OperatorLowering copies it onto the
    /// call it mints, and EmitIR spells the instance's arguments from it.
    pub var op_instance: *InstanceEntry? = null
    /// A generic operator selected in a generic body, its arguments still
    /// naming the body's parameters: no instance, so what deduction bound
    /// (CallExpr::dep_args), in instance order. `[T; 4] == [T; 4]` through
    /// the view's `extend <T impl Eq> Slice<T>` binds the extension's T to
    /// `const T`, which the backend would deduce twice and differently.
    /// Written by X with resolved_op; OperatorLowering copies it onto the call.
    pub var op_dep_args: FrozenList<*Type>
    /// `typeof T == U` / `!=` (Compiler/Spec/Eval.md "Type-based branching"): the two
    /// canonical types compared, both set or both null. One writer: X
    /// (OperatorTyping). StmtTyping folds an `eval if` over them and EmitIR
    /// spells `__is_same(L, R)`: the operands are types, never emitted.
    pub var type_cmp_lhs: *Type? = null
    pub var type_cmp_rhs: *Type? = null
    /// `==` / `!=` on two nullables whose inners differ and convert
    /// (`*D?` and `*B?`, `i32?` and `i64?`): the operand type both are
    /// compared as, one of the two. The backend has no equality between two
    /// different nullables, so EmitIR converts the other operand to it as an
    /// initializer would (`T? -> U?` keeps the null, converts the value).
    /// Null on every other operator. One writer: OperatorTyping.
    pub var cmp_type: *Type? = null
    /// The same pair where an operand is dependent (`*T? == *const T?`):
    /// no type to convert to before the instance, so EmitIR tests both
    /// nulls and compares the two values only when neither is null. One
    /// writer: OperatorTyping.
    pub var nullable_eq: bool = false
    /// A float lane `+ - * /` or comparison whose function's vector unit
    /// flushes subnormals and whose scalar unit does not (32-bit ARM with
    /// `neon`, `f32` lanes): EmitIR spells it per lane on the scalar unit.
    /// One writer: LaneLevelCheck.
    pub var lane_scalar: bool = false

    /// Takes the operator Sema selected for `other`: this node stands for it
    /// over other operands. Type and value category stay the caller's.
    pub fn adopt_operator(self, other: *BinaryOperatorExpr) {
        self.resolved_op  = other->resolved_op
        self.op_via_free  = other->op_via_free
        self.op_rewrite   = other->op_rewrite
        self.op_instance  = other->op_instance
        self.op_dep_args  = other->op_dep_args
        self.tag_eq       = other->tag_eq
        self.inout_rivals = other->inout_rivals
    }

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         lhs:      *Expr?,
                         rhs:      *Expr,
                         op_token: Token) -> *BinaryOperatorExpr {
        var *node = unsafe (ctx->alloc<BinaryOperatorExpr>() as *BinaryOperatorExpr)
        node->kind  = ExprKind::BinaryOperatorExpr
        node->range = range
        node->lhs   = unwrap!(lhs)
        node->rhs = rhs
        // Unwrapped, as in UnaryOperatorExpr::create.
        node->op_token     = ctx->unwrap_token(op_token)
        node->resolved_op  = &null
        node->op_via_free  = false
        node->op_rewrite   = OpRewrite::None
        node->tag_eq       = false
        node->no_wrap      = false
        node->op_instance  = &null
        node->op_dep_args  = create_empty_frozen_list<*Type>()
        node->type_cmp_lhs = &null
        node->type_cmp_rhs = &null
        node->cmp_type     = &null
        node->nullable_eq  = false
        node->lane_scalar  = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *BinaryOperatorExpr {
        var *node = unsafe (ctx->alloc<BinaryOperatorExpr>() as *BinaryOperatorExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::BinaryOperatorExpr
        node->range         = range
        node->resolved_op   = &null
        node->op_via_free   = false
        node->op_rewrite    = OpRewrite::None
        node->tag_eq        = false
        node->no_wrap       = false
        node->op_instance   = &null
        node->op_dep_args   = create_empty_frozen_list<*Type>()
        node->type_cmp_lhs  = &null
        node->type_cmp_rhs  = &null
        node->cmp_type      = &null
        node->nullable_eq   = false
        node->lane_scalar   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::BinaryOperatorExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::BinaryOperatorExpr
    }
}

///
///  AssignOperatorExpr
///  x = y | x += y | x -= y | x **= y | etc.
///  Right-associative. Distinct from BinaryOperatorExpr for visitor dispatch.
///
pub class AssignOperatorExpr derives Expr {
    pub var lhs: *Expr = unset_ptr<Expr>()
    pub var rhs: *Expr = unset_ptr<Expr>()
    /// Never `:`: a `name: value` argument is a NamedArgExpr, and `create`
    /// rejects that shape.
    pub var op_token: Token

    /// The user operator overload resolution selected, or null for a builtin
    /// operator. Written by X (OperatorTyping / MemberTyping / CastTyping),
    /// read by OperatorLowering, which rewrites the node into the call.
    pub var resolved_op: *Decl? = null
    pub var op_via_free: bool   = false ///< a free `op` found by ADL (every operand is an argument).
    /// The registry entry of a GENERIC free operator's instance, written by X
    /// with resolved_op. OperatorLowering copies it onto the
    /// call it mints, and EmitIR spells the instance's arguments from it.
    pub var op_instance: *InstanceEntry? = null
    /// `self.f[k] = e` in a constructor that builds array field f element by
    /// element: this write constructs element k (it did not exist before),
    /// so S_pre spells it `init_at(k, e)` on f's slot, not an assignment.
    /// One writer: CtorInitCheck. Read by EmitIR.
    pub var ci_elem_init: bool = false
    /// `self.f = e` in S_pre where f is unassigned on every path and no
    /// loop encloses the write: it builds f, so S_pre spells it `init(e)` on
    /// f's slot, not `put`, whose assignment arm needs T's `op =` (a C++
    /// aggregate with a const member has none). Also every such write of an
    /// atomic f, on any path and in a loop. One writer: CtorInitCheck.
    /// Read by EmitIR.
    pub var ci_init: bool = false
    /// `<<=` / `>>=` whose count is proven in [0, W): EmitIR leaves the count
    /// mask out (see BinaryOperatorExpr::no_wrap). Written by X
    /// (OperatorTyping, a constant or masked count) and ArrayIndex.
    pub var no_wrap: bool = false
    /// `x = e` to a local some `finally()` ends: REMAKE_* bits, the states
    /// it was reached in (Compiler/Spec/Lowering.md#union-storage-locals).
    /// Written by MoveCheck; read by OperatorLowering (a construction runs
    /// no `op =`) and EmitIR. 0 on every other assignment.
    pub var remake: u8 = 0
    /// `+= -= *= /=` on float lanes per lane on the scalar unit
    /// (BinaryOperatorExpr::lane_scalar). One writer: LaneLevelCheck.
    pub var lane_scalar: bool = false

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         lhs:      *Expr,
                         rhs:      *Expr,
                         op_token: Token) -> *AssignOperatorExpr {
        if ctx->unwrap_token(op_token).kind == TokenKind::OpColon {
            kairo::std::ice_fail(
                "AssignOperatorExpr: `:` is not an assignment; a named argument is a NamedArgExpr",
            )
        }

        var *node = unsafe (ctx->alloc<AssignOperatorExpr>() as *AssignOperatorExpr)
        node->kind  = ExprKind::AssignOperatorExpr
        node->range = range
        node->lhs   = lhs
        node->rhs   = rhs
        // Unwrapped, as in UnaryOperatorExpr::create.
        node->op_token    = ctx->unwrap_token(op_token)
        node->resolved_op = &null
        node->op_via_free = false
        node->no_wrap     = false
        node->op_instance = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *AssignOperatorExpr {
        var *node = unsafe (ctx->alloc<AssignOperatorExpr>() as *AssignOperatorExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::AssignOperatorExpr
        node->range         = range
        node->resolved_op   = &null
        node->op_via_free   = false
        node->no_wrap       = false
        node->op_instance   = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::AssignOperatorExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::AssignOperatorExpr
    }
}

///
///  IfExpr
///  Grammar:  'if' expr '{' expr '}'
///            ('else' 'if' expr '{' expr '}')*
///            'else' '{' expr '}'
///
///  Expression-form conditional. Each branch is a SINGLE expression that is the
///  branch's value (Kairo has no implicit tail-return; statement bodies use
///  ConditionalStmt instead). The final `else` is MANDATORY and parser-enforced:
///  an expression must yield a value on every path.
///
///  Flat representation (no nested IfExpr): the primary arm is
///  `condition`/`then_expr`; zero or more `else if` arms live in `else_ifs`;
///  the trailing `else` value is `else_expr`. Sema walks `else_ifs` in order.
///
pub class IfExpr derives Expr {
    pub struct ElseIf {
        pub var condition: *Expr       = unset_ptr<Expr>() ///< the `else if` guard.
        pub var body:      *Expr       = unset_ptr<Expr>() ///< single-expression value for this arm.
        pub var range:     SourceRange
    }

    pub var condition: *Expr                    = unset_ptr<Expr>()
    pub var then_expr: *Expr                    = unset_ptr<Expr>()
    pub var else_ifs:  FrozenList<Self::ElseIf> ///< zero or more `else if` arms, in order.
    pub var else_expr: *Expr                    = unset_ptr<Expr>() ///< mandatory final else value.
    /// Set by FieldForm: the arms are one value, of field `field` of the record
    /// type `field_of`, in the number types the field has in its instances.
    /// `numbers` has the type of each arm but the `else`, in order; an instance
    /// takes the arm of the type its field has, else the `else`, and the
    /// conditions say nothing.
    pub var field_of: *Type?            = null
    pub var field:    *Decl?            = null
    pub var numbers:  FrozenList<*Type>
    /// What X typed for the `else` (InitField::typed, or an element of it).
    pub var typed: *Expr? = null
    /// Some declaration gives the field a type that is no number: the arms stand
    /// in a function that returns it, and control leaves none of them.
    pub var in_class: bool = false
    /// Types of objects the value makes, where the instance decides whether they
    /// have a destructor to run. One that has ends with the statement around the
    /// value, which an arm of a number cannot give it: that instance takes the
    /// `else` (any_drops).
    pub var open: FrozenList<*Type>

    /// Arm `i`, the `else` past the last.
    pub fn arm(self, i: usize) -> *Expr {
        if i > self.else_ifs.size() {
            return self.else_expr
        }

        return if i == 0 => self.then_expr else => self.else_ifs.get(i - 1)->body
    }

    /// The arms that have a condition: arm 0 is the `if`, then each
    /// `else if` in order. The final `else` is `else_expr`.
    pub fn arm_count(self) -> usize {
        return self.else_ifs.size() + 1
    }

    pub fn arm_cond(self, i: usize) -> *Expr {
        return if (i == 0) => (self.condition) else => self.else_ifs.get(i - 1)->condition
    }

    pub static fn create(ctx:       *ASTContext,
                         range:     SourceRange,
                         condition: *Expr,
                         then_expr: *Expr,
                         else_expr: *Expr) -> *IfExpr {
        var *node = unsafe (ctx->alloc<IfExpr>() as *IfExpr)
        node->kind  = ExprKind::IfExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->condition = condition
        node->then_expr = then_expr
        node->else_expr = else_expr
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *IfExpr {
        var *node = unsafe (ctx->alloc<IfExpr>() as *IfExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::IfExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::IfExpr
    }

    /* OVERRIDE */
    static fn expr_kind() -> ExprKind {
        return ExprKind::IfExpr
    }
}

///
///  PanicOpExpr
///  Lowering-only: never parsed. The C++ PanicLowering needs that no Kairo
///  expression spells (Compiler/Spec/Panic.md#preamble-helpers, §4.4):
///
///    Fwd      `::__kairo_fwd<R>(operand)`: the error `operand` (a panic
///             result that is not Ok) as the panic result R, the node's
///             type: the tag and site word copied, the payload moved. Bit
///             for bit when the two layouts agree, else one case per type.
///    FwdAll   the same with Ok forwarded too (a tail `return g()` whose
///             value type is the caller's).
///    SlotPut  the raw slot `slot` (a local marked raw_slot) built from the
///             prvalue `operand`, in place: `new (&slot.b) box{operand}`.
///             void.
///    SlotTake the slot's value moved out into the result and the slot
///             destroyed, a prvalue of the slot's type. Read once, at the
///             `try`'s dispatch.
///    Holds    `operand` holds error `elem` (a bool), where the result's
///             set is dependent (a generic body, Compiler/Spec/Panic.md#generic-bodies): the tag
///             against `elem`'s type id, which only the instance knows.
///    ErrorRef an lvalue of `elem`, the error `operand` holds, read at
///             `elem`'s place in the set C++ ordered, where Sema
///             cannot say which place that is.
///    GenRaise in a generator that may panic: the error `operand` (the
///             generator's `Panic<void, E...>`, the node's type) given to
///             the loop that drives it, as a last suspension. void; a
///             `return` follows it.
///    GenFailed the generator `operand` (the loop's hidden local) stopped
///             at a GenRaise on its last step (a bool).
///    GenTake  the error that GenRaise gave, an rvalue of the node's type
///             that the loop moves from. Read once, after GenFailed.
///
///  `operand` is an lvalue for Fwd / FwdAll when it names a held result
///  (`__kairo_p0`), which it moves from. EmitIR spells every name through
///  LowerTargets.
///
pub enum PanicOp derives u8 {
    Fwd,
    FwdAll,
    SlotPut,
    SlotTake,
    Holds,
    ErrorRef,
    GenRaise,
    GenFailed,
    GenTake,
}

pub fn panic_op_name(k: PanicOp) -> string {
    match k {
        case PanicOp::Fwd {
            return "fwd"
        } case PanicOp::FwdAll {
            return "fwd_all"
        } case PanicOp::SlotPut {
            return "slot_put"
        } case PanicOp::SlotTake {
            return "slot_take"
        } case PanicOp::Holds {
            return "holds"
        } case PanicOp::ErrorRef {
            return "error_ref"
        } case PanicOp::GenRaise {
            return "gen_raise"
        } case PanicOp::GenFailed {
            return "gen_failed"
        } case PanicOp::GenTake {
            return "gen_take"
        }
    }
}

pub class PanicOpExpr derives Expr {
    pub var which:   PanicOp = PanicOp::Fwd
    pub var operand: *Expr?  = null
    pub var slot:    *Expr?  = null
    /// Holds / ErrorRef: the error type asked about (dependent).
    pub var elem: *Type? = null

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         which:   PanicOp,
                         operand: *Expr?,
                         slot:    *Expr?) -> *PanicOpExpr {
        var *node = unsafe (ctx->alloc<PanicOpExpr>() as *PanicOpExpr)
        node->kind    = ExprKind::PanicOpExpr
        node->range   = range
        node->which   = which
        node->operand = operand
        node->slot    = slot
        node->elem    = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::PanicOpExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::PanicOpExpr
    }
}

///
///  TryCatchExpr
///  Grammar:  'try' '{' expr '}'
///            ('catch' ('var'|'const')? identifier ':' type '{' expr '}')*
///            ('catch' ('var'|'const')? identifier? '{' expr '}')?
///
///  Expression-form try/catch. The try body and every catch body is a SINGLE
///  expression (the value of that path). At least one catch arm is required
///  (parser-enforced). Catch arms split into:
///    - typed:   `catch e: Error { v }`          (filter != null)
///    - default: `catch { v }` / `catch e { v }` (filter == null)
///  A default arm is terminal: nothing may follow it (parser-enforced, which
///  also rejects multiple defaults). Exhaustiveness is a sema concern.
///
///  Binding mutability follows the usual rule: bare `e` is mutable, `const e`
///  is immutable, `var e` is the explicit mutable form. `has_binding` is false
///  only for the bare `catch { }` default.
///
pub class TryCatchExpr derives Expr {
    pub struct CatchArm {
        pub var has_binding: bool             = false ///< false for bare `catch { }`.
        pub var is_const:    bool             = false ///< `const e`; false for `e` / `var e`.
        pub var binding:     *NamedIdentExpr?         ///< null when !has_binding.
        pub var filter:      *Type?                   ///< null for a default (untyped) arm.
        pub var body:        *Expr?                   ///< single-expression branch value.
        pub var range:       SourceRange
        /// Declaration introduced by `binding`; see Statements.k Binding::decl.
        /// Null when !has_binding.
        pub var decl: *Decl? = null ///< always a VariableDecl; see Binding::decl.
        /// The arm never runs (Statements.k CatchArm::is_dead).
        pub var is_dead: bool = false
        /// A C++ exception arm (Statements.k CatchArm::is_cxx).
        pub var is_cxx: bool = false
    }

    pub var try_expr:   *Expr                      = unset_ptr<Expr>()
    pub var catch_arms: FrozenList<Self::CatchArm>
    /// The operand's panic set (Statements.k TryCatchStmt::reach).
    pub var reach: FrozenList<*Type>

    pub static fn create(ctx: *ASTContext, range: SourceRange, try_expr: *Expr) -> *TryCatchExpr {
        var *node = unsafe (ctx->alloc<TryCatchExpr>() as *TryCatchExpr)
        node->kind  = ExprKind::TryCatchExpr
        node->range = range
        node->init_annotations(&ctx->ast_alloc)
        node->try_expr = try_expr
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TryCatchExpr {
        var *node = unsafe (ctx->alloc<TryCatchExpr>() as *TryCatchExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::TryCatchExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::TryCatchExpr
    }

    /* OVERRIDE */
    static fn expr_kind() -> ExprKind {
        return ExprKind::TryCatchExpr
    }
}

///  MatchExpr :  match scrutinee { (case pattern.. (where guard)? { expr })+ }
///
///  Expression-form match. Each case yields a single value expression (held in
///  MatchCase.expression; body stays null in expr form). Exhaustiveness is a
///  sema concern. The scrutinee is the matched operand.
pub class MatchExpr derives Expr {
    pub var scrutinee: *Expr?                = null
    pub var cases:     FrozenList<MatchCase>

    /// Facts about this match. One writer: PatternChecking.
    /// is_exhaustive: every value of the scrutinee type reaches an arm.
    /// covering_arm:  the arm the remainder falls to (the last arm) when
    ///                exhaustive; -1 otherwise.
    /// open_tail:     exhaustive only because a closed enum's variants are all
    ///                listed; an undeclared discriminant reaches no arm, and
    ///                MatchLowering applies UnmatchedPolicy to it.
    pub var is_exhaustive: bool         = true
    pub var covering_arm:  i32          = -1
    pub var open_tail:     bool         = false
    pub var decision:      unsafe *void = &null ///< PatternCompilation's *DecisionTree. One writer: PatternCompilation; read by MatchLowering and SemaDump.
    /// A match on a `T?` whose first arm is `case null` (Compiler/Spec/Nullables.md#match):
    /// every later arm matches the unwrapped `T`. One writer: X (the match
    /// typing, which also reports a `T?` match without it); read by
    /// PatternChecking and PatternCompilation (arm 0 is no row; the column
    /// is `T`), CoalesceLowering (which splits arm 0 off) and SemaDump.
    pub var null_arm: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, scrutinee: *Expr) -> *MatchExpr {
        var *node = unsafe (ctx->alloc<MatchExpr>() as *MatchExpr)
        node->kind      = ExprKind::MatchExpr
        node->range     = range
        node->scrutinee = scrutinee
        node->init_annotations(&ctx->ast_alloc)
        node->is_exhaustive = true
        node->covering_arm  = -1
        node->open_tail     = false
        node->decision      = &null
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *MatchExpr {
        var *node = unsafe (ctx->alloc<MatchExpr>() as *MatchExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::MatchExpr
        node->range         = range
        node->scrutinee     = &null
        node->init_annotations(&ctx->ast_alloc)
        node->is_exhaustive = true
        node->covering_arm  = -1
        node->open_tail     = false
        node->decision      = &null
        return node
    }

    /* OVERRIDE */
    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::MatchExpr
    }

    /* OVERRIDE */
    static fn expr_kind() -> ExprKind {
        return ExprKind::MatchExpr
    }
}

///
///  RangeExpr
///  x..y | x..=y | ..y | x.. | ..
///
pub class RangeExpr derives Expr {
    pub var begin:        *Expr? = null ///< null for `..y` or `..`
    pub var end:          *Expr? = null ///< null for `x..` or `..`
    pub var is_inclusive: bool   = false ///< true for `..=`
    pub var as_index:     bool   = false ///< the index of a subscript (`a[i..j]`); written by X (MemberTyping).
    pub var as_iterable:  bool   = false ///< the iterable of a ranged for (`for i in a..b`); written by X (StmtTyping).

    pub static fn create(ctx:          *ASTContext,
                         range:        SourceRange,
                         begin:        *Expr?,
                         end:          *Expr?,
                         is_inclusive: bool) -> *RangeExpr {
        var *node = unsafe (ctx->alloc<RangeExpr>() as *RangeExpr)
        node->kind         = ExprKind::RangeExpr
        node->range        = range
        node->begin        = begin
        node->end          = end
        node->is_inclusive = is_inclusive
        node->as_index     = false
        node->as_iterable  = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *RangeExpr {
        var *node = unsafe (ctx->alloc<RangeExpr>() as *RangeExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::RangeExpr
        node->range         = range
        node->as_index      = false
        node->as_iterable   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::RangeExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::RangeExpr
    }
}

///
///  UnwrapExpr
///  unwrap!(expr)
///
///  The value of a nullable, or the program aborts with a message naming
///  the expression and where it is (Compiler/Spec/Nullables.md#unwrap). Not a panic. `range`
///  covers `unwrap!(...)`; the operand's own range is the text the message
///  quotes.
///
pub class UnwrapExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *UnwrapExpr {
        var *node = unsafe (ctx->alloc<UnwrapExpr>() as *UnwrapExpr)
        node->kind    = ExprKind::UnwrapExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *UnwrapExpr {
        var *node = unsafe (ctx->alloc<UnwrapExpr>() as *UnwrapExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::UnwrapExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::UnwrapExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::UnwrapExpr
    }
}

///
///  DefinedExpr
///  `defined!(NAME)` the preprocessor could not answer from Kairo's macro
///  table: a clang macro (predefined, or from an ffi header) or none.
///  EvalIfFolding folds it to a bool literal (Compiler/Spec/Eval.md#defined).
///
pub class DefinedExpr derives Expr {
    pub var name: Token

    pub static fn create(ctx: *ASTContext, range: SourceRange, name: Token) -> *DefinedExpr {
        var *node = unsafe (ctx->alloc<DefinedExpr>() as *DefinedExpr)
        node->kind  = ExprKind::DefinedExpr
        node->range = range
        node->name  = name
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::DefinedExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::DefinedExpr
    }
}

///
///  AttributedExpr
///  `@name operand` / `@name(args) operand`: an attribute applied to an
///  expression (`var *cfg = @create Config(8080)`). `name` is the identifier
///  after `@`; `args` the attribute's argument list, empty when none was
///  written (`has_args` tells `@a()` from `@a`); `operand` the unary
///  expression it applies to. `range` covers all three.
///
pub class AttributedExpr derives Expr {
    pub var name:     Token
    pub var args:     FrozenList<*Expr>
    pub var has_args: bool              = false
    /// null for an allocation attribute written with arguments and no
    /// operand, which FeatureGateCheck reports
    pub var operand: *Expr? = null

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         name:    Token,
                         operand: *Expr?) -> *AttributedExpr {
        var *node = unsafe (ctx->alloc<AttributedExpr>() as *AttributedExpr)
        node->kind     = ExprKind::AttributedExpr
        node->range    = range
        node->name     = name
        node->args     = create_empty_frozen_list<*Expr>()
        node->has_args = false
        node->operand  = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *AttributedExpr {
        var *node = unsafe (ctx->alloc<AttributedExpr>() as *AttributedExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::AttributedExpr
        node->range         = range
        node->args          = create_empty_frozen_list<*Expr>()
        node->has_args      = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::AttributedExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::AttributedExpr
    }
}

///
///  AwaitExpr
///  await expr
///
pub class AwaitExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *AwaitExpr {
        var *node = unsafe (ctx->alloc<AwaitExpr>() as *AwaitExpr)
        node->kind    = ExprKind::AwaitExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *AwaitExpr {
        var *node = unsafe (ctx->alloc<AwaitExpr>() as *AwaitExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::AwaitExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::AwaitExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::AwaitExpr
    }
}

///
///  SpawnExpr
///  spawn expr
///
pub class SpawnExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *SpawnExpr {
        var *node = unsafe (ctx->alloc<SpawnExpr>() as *SpawnExpr)
        node->kind    = ExprKind::SpawnExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SpawnExpr {
        var *node = unsafe (ctx->alloc<SpawnExpr>() as *SpawnExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::SpawnExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::SpawnExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::SpawnExpr
    }
}

///
///  ThreadExpr
///  thread expr
///
pub class ThreadExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *ThreadExpr {
        var *node = unsafe (ctx->alloc<ThreadExpr>() as *ThreadExpr)
        node->kind    = ExprKind::ThreadExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ThreadExpr {
        var *node = unsafe (ctx->alloc<ThreadExpr>() as *ThreadExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::ThreadExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ThreadExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ThreadExpr
    }
}

///
///  SizeOfExpr
///  sizeof T | sizeof(T)
///
///
///  ConstraintExpr
///  T impl Foo | T derives Base
///
///  A type conformance constraint used inside `requires` clauses. `lhs` is the
///  constrained operand as parsed (a NamedIdentExpr / ChainExpr naming the
///  generic param or type; sema resolves it to a type), `op_token` is `impl` or
///  `derives`, `rhs` is the interface/base type. Bool-typed at compile time.
///  Sema classifies these as conformance conjuncts (feeding the bound table)
///  as opposed to value predicates like `sizeof T > 10`.
///
pub class ConstraintExpr derives Expr {
    pub var lhs:      *Expr = unset_ptr<Expr>() ///< the constrained operand (names a type).
    pub var rhs:      *Type = unset_ptr<Type>() ///< the interface/base type.
    pub var op_token: Token                     ///< KwImpl or KwDerives.

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         lhs:      *Expr,
                         rhs:      *Type,
                         op_token: Token) -> *ConstraintExpr {
        var *node = unsafe (ctx->alloc<ConstraintExpr>() as *ConstraintExpr)
        node->kind  = ExprKind::ConstraintExpr
        node->range = range
        node->lhs   = lhs
        node->rhs   = rhs
        // Unwrapped, as in UnaryOperatorExpr::create.
        node->op_token = ctx->unwrap_token(op_token)
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ConstraintExpr {
        var *node = unsafe (ctx->alloc<ConstraintExpr>() as *ConstraintExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::ConstraintExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// true if op is `derives` (nominal); false if `impl` (structural).
    pub fn is_derives(self) -> bool {
        return self.op_token.kind == TokenKind::KwDerives
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ConstraintExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ConstraintExpr
    }
}

pub class SizeOfExpr derives Expr {
    pub var type_arg: *Type = unset_ptr<Type>()
    /// `T` is zero-sized or not per generic instance: Kairo's answer, which
    /// may be 0, is the preamble's per-instance one. One writer,
    /// ZstLowering; off, the backend's own query is Kairo's.
    pub var instance_sized: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, type_arg: *Type) -> *SizeOfExpr {
        var *node = unsafe (ctx->alloc<SizeOfExpr>() as *SizeOfExpr)
        node->kind     = ExprKind::SizeOfExpr
        node->range    = range
        node->type_arg = type_arg
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *SizeOfExpr {
        var *node = unsafe (ctx->alloc<SizeOfExpr>() as *SizeOfExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::SizeOfExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::SizeOfExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::SizeOfExpr
    }
}

///
///  AlignOfExpr
///  alignof T | alignof(T)
///
pub class AlignOfExpr derives Expr {
    pub var type_arg: *Type = unset_ptr<Type>()
    /// `T` is zero-sized or not per generic instance: Kairo's answer, which
    /// may be 0, is the preamble's per-instance one. One writer,
    /// ZstLowering; off, the backend's own query is Kairo's.
    pub var instance_sized: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, type_arg: *Type) -> *AlignOfExpr {
        var *node = unsafe (ctx->alloc<AlignOfExpr>() as *AlignOfExpr)
        node->kind     = ExprKind::AlignOfExpr
        node->range    = range
        node->type_arg = type_arg
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *AlignOfExpr {
        var *node = unsafe (ctx->alloc<AlignOfExpr>() as *AlignOfExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::AlignOfExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::AlignOfExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::AlignOfExpr
    }
}

/// A type fact a condition can read (Compiler/Spec/Eval.md#deferred-conditions). Only the facts Sema has
/// an oracle for exist (ClassLifecycle's two triviality bits), so the
/// late `eval if` fold can answer every one of them before C++ does, and C++
/// computes each with the clang builtin of the same name. None is the
/// parser's "this name is not one". Itself is no fact: the node stands for
/// its type, the right side of `typeof A == T` when T is written as a type
/// that is no name (`i32?`, `[i32]`, `*T`, `(i32, bool)`, `fn(i32) -> i32`).
pub enum TypeTraitKind derives u8 {
    None = 0,
    TriviallyCopyable,
    TriviallyDestructible,
    Itself,
}

/// The fact the intrinsic `name` spells (without its `!`), or None.
pub fn type_trait_of(const name: string) -> TypeTraitKind {
    if name == LangIntrinsics::is_trivially_copyable() {
        return TypeTraitKind::TriviallyCopyable
    }

    if name == LangIntrinsics::is_trivially_destructible() {
        return TypeTraitKind::TriviallyDestructible
    }

    return TypeTraitKind::None
}

/// `k` as Kairo spells it, without its `!`.
pub fn type_trait_spelling(k: TypeTraitKind) -> string {
    if k == TypeTraitKind::TriviallyCopyable {
        return LangIntrinsics::is_trivially_copyable()
    }

    if k == TypeTraitKind::TriviallyDestructible {
        return LangIntrinsics::is_trivially_destructible()
    }

    return ""
}

/// The clang builtin that computes `k`: what C++ answers for the same type.
pub fn type_trait_cxx(k: TypeTraitKind) -> string {
    if k == TypeTraitKind::TriviallyCopyable {
        return "__is_trivially_copyable"
    }

    if k == TypeTraitKind::TriviallyDestructible {
        return "__is_trivially_destructible"
    }

    return ""
}

///
///  TypeTraitExpr
///  is_trivially_copyable!(T) | is_trivially_destructible!(T) | T
///
pub class TypeTraitExpr derives Expr {
    pub var fact:     TypeTraitKind = TypeTraitKind::None
    pub var type_arg: *Type         = unset_ptr<Type>()

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         fact:     TypeTraitKind,
                         type_arg: *Type) -> *TypeTraitExpr {
        var *node = unsafe (ctx->alloc<TypeTraitExpr>() as *TypeTraitExpr)
        node->kind     = ExprKind::TypeTraitExpr
        node->range    = range
        node->fact     = fact
        node->type_arg = type_arg
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::TypeTraitExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::TypeTraitExpr
    }
}

///
///  TypeOfExpr
///  typeof expr | typeof(expr)
///
pub class TypeOfExpr derives Expr {
    pub var operand:       *Expr  = unset_ptr<Expr>()
    pub var resolved_type: *Type? = &null             ///< set by sema.

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *TypeOfExpr {
        var *node = unsafe (ctx->alloc<TypeOfExpr>() as *TypeOfExpr)
        node->kind    = ExprKind::TypeOfExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TypeOfExpr {
        var *node = unsafe (ctx->alloc<TypeOfExpr>() as *TypeOfExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::TypeOfExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::TypeOfExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::TypeOfExpr
    }
}

///
///  OffsetOfExpr
///  offsetof S.f.g | offsetof e.f | offsetof p->f | offsetof(...)
///
///  `operand` is the place as written. With a type at its head it is the
///  type form, a usize byte offset; otherwise the object form, an
///  `unsafe *F` to the field in that object, which is `addr` (`&operand`)
///  under `&`'s own rules with the result made raw. ChainBinding decides
///  which (type_arg); the type form drops `addr` when it is typed, so no
///  later pass reads the type's name as a value.
///
pub class OffsetOfExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()
    /// `&operand`: a UnaryOperatorExpr until a lowering rewrites it.
    pub var addr: *Expr?
    /// The type form's type, set by ChainBinding; null for the object form.
    pub var type_arg: *Type? = null
    /// The type form: the first field step of head_chain(); the steps
    /// before it are the type's own `::` path.
    pub var path_start: u32 = 0
    /// The type form's offset, when ExprTyper knows the layout (a record
    /// that is no generic instance): emitted as the constant, so it never
    /// depends on the backend's access to the field.
    pub var folded:    u64  = 0
    pub var is_folded: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *OffsetOfExpr {
        var *node = unsafe (ctx->alloc<OffsetOfExpr>() as *OffsetOfExpr)
        node->kind     = ExprKind::OffsetOfExpr
        node->range    = range
        node->operand  = operand
        node->type_arg = null
        node->addr = UnaryOperatorExpr::create(
            ctx,
            operand->range,
            operand,
            Token(range, TokenKind::OpAmp),
            UnaryOperatorExpr::Fix::Prefix,
        )

        node->path_start = 0
        node->folded     = 0
        node->is_folded  = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *OffsetOfExpr {
        var *node = unsafe (ctx->alloc<OffsetOfExpr>() as *OffsetOfExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::OffsetOfExpr
        node->range         = range
        node->addr          = null
        node->type_arg      = null
        node->path_start    = 0
        node->folded        = 0
        node->is_folded     = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// The chain at the head of the operand, through the subscripts and
    /// chains written on it: `S.a` of `S.a[2].b`. Null when there is none.
    pub fn head_chain(self) -> *ChainExpr? {
        var found: *ChainExpr? = null
        var e:     *Expr?      = self.operand
        while e != &null {
            if isa<ChainExpr>(e) {
                found = cast<ChainExpr>(e)
                e     = cast<ChainExpr>(e)->base
            } else if isa<SubscriptExpr>(e) {
                e = cast<SubscriptExpr>(e)->base
            } else {
                break
            }
        }

        return found
    }

    /// A field step somewhere on the path: `offsetof x` and `offsetof m::C`
    /// name no field to take.
    pub fn names_a_field(self) -> bool {
        var head: *ChainExpr? = self.head_chain()
        if head == &null {
            return false
        }

        for var i: usize = 0; i < unwrap!(head)->steps.size(); ++i {
            if unwrap!(head)->steps.get(i)->access_kind != ChainExpr::AccessKind::ColonColon {
                return true
            }
        }

        return false
    }

    /// `c` is one of the chains the field path is written with (head_chain()
    /// or one after a subscript), not a chain inside an index.
    pub fn on_path(self, c: *ChainExpr?) -> bool {
        var e: *Expr? = self.operand
        while e != &null && c != &null {
            if e == c {
                return true
            }

            if isa<ChainExpr>(e) {
                e = cast<ChainExpr>(e)->base
            } else if isa<SubscriptExpr>(e) {
                e = cast<SubscriptExpr>(e)->base
            } else {
                break
            }
        }

        return false
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::OffsetOfExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::OffsetOfExpr
    }
}

///
///  EvalExpr
///  eval expr forces compile-time evaluation.
///
pub class EvalExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *EvalExpr {
        var *node = unsafe (ctx->alloc<EvalExpr>() as *EvalExpr)
        node->kind    = ExprKind::EvalExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *EvalExpr {
        var *node = unsafe (ctx->alloc<EvalExpr>() as *EvalExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::EvalExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::EvalExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::EvalExpr
    }
}

///
///  UnsafeExpr
///  unsafe expr permits otherwise-restricted operations.
///
pub class UnsafeExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()
    /// The operand was written in parentheses or braces: `unsafe (f(x))`.
    /// The prefix still covers the raw operations inside, but only a call
    /// written directly after it (`unsafe f(x)`) selects an unsafe overload.
    pub var grouped: bool = false

    pub static fn create(ctx: *ASTContext, range: SourceRange, operand: *Expr) -> *UnsafeExpr {
        var *node = unsafe (ctx->alloc<UnsafeExpr>() as *UnsafeExpr)
        node->kind    = ExprKind::UnsafeExpr
        node->range   = range
        node->operand = operand
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *UnsafeExpr {
        var *node = unsafe (ctx->alloc<UnsafeExpr>() as *UnsafeExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::UnsafeExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::UnsafeExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::UnsafeExpr
    }
}

///
///  DeleteExpr
///  @cxx::delete p | @cxx::delete [] p    (C++'s `delete p` / `delete[] p`)
///
///  Kairo has no `delete` expression (0.2.0): a bare `delete p` is S091E,
///  parsed into this node only for recovery (is_cxx false); `@destroy p`
///  frees Kairo memory. `@cxx::delete` frees memory C++'s own allocation
///  made (c-cpp-memory.mdx, "Memory that belongs to C++").
///
pub class DeleteExpr derives Expr {
    pub var operand:  *Expr = unset_ptr<Expr>()
    pub var is_array: bool  = false
    /// Written `@cxx::delete`: the only form that reaches codegen.
    pub var is_cxx: bool = false

    pub static fn create(ctx:      *ASTContext,
                         range:    SourceRange,
                         operand:  *Expr,
                         is_array: bool) -> *DeleteExpr {
        var *node = unsafe (ctx->alloc<DeleteExpr>() as *DeleteExpr)
        node->kind     = ExprKind::DeleteExpr
        node->range    = range
        node->operand  = operand
        node->is_array = is_array
        node->is_cxx   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *DeleteExpr {
        var *node = unsafe (ctx->alloc<DeleteExpr>() as *DeleteExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::DeleteExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::DeleteExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::DeleteExpr
    }
}

///
///  CxxNewExpr
///  @cxx::new T(args) | @cxx::new [T; n]    (C++'s `new T(args)` / `new T[n]`)
///
///  An `unsafe *T` from C++'s own allocation, for memory a C++ library will
///  free (c-cpp-memory.mdx). The single form keeps the construction as Kairo
///  types it, `T(args)` (init: the constructor is chosen as for any `T(args)`),
///  and C++ receives `new T(<init>)`, which C++17 initializes in place from
///  the prvalue: no copy or move, so a NON_TRANSFER T is fine. The array form
///  keeps `sizeof T` (elem_size, a SizeOfExpr whose type_arg is T) rather than
///  a bare type, so every pass that plans a sizeof operand complete plans T
///  complete, as `new T[n]` needs; and the count.
///
///  `@create T(args)` / `@try_create T(args)` and their `in: A` forms are the
///  single form with a storage call (AllocSugarDesugar): alloc.k's block for
///  one T, from the allocator in effect or A, whose failure runs the OOM hook
///  or raises AllocError. The node is then a safe `*T`, and the construction
///  is built in that block as in `new`, so its arguments bind to T's
///  constructor exactly as a direct `T(args)` binds them. The storage call is
///  evaluated first, as a placement argument is.
///
pub class CxxNewExpr derives Expr {
    pub var init:      *Expr? = null ///< single form: `T(args)`
    pub var elem_size: *Expr? = null ///< array form: `sizeof T`
    pub var count:     *Expr? = null ///< array form: n
    pub var storage:   *Expr? = null ///< `@create`: the call that returns the block

    pub static fn create(ctx: *ASTContext, range: SourceRange, init: *Expr) -> *CxxNewExpr {
        var *node = unsafe (ctx->alloc<CxxNewExpr>() as *CxxNewExpr)
        node->kind      = ExprKind::CxxNewExpr
        node->range     = range
        node->init      = init
        node->elem_size = &null
        node->count     = &null
        node->storage   = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// `@create T(args)`: `init` built in the block `storage` returns.
    pub static fn create_in_storage(ctx:     *ASTContext,
                                    range:   SourceRange,
                                    storage: *Expr,
                                    init:    *Expr) -> *CxxNewExpr {
        var *node = CxxNewExpr::create(ctx, range, init)
        node->storage = storage
        return node
    }

    pub static fn create_array(ctx:       *ASTContext,
                               range:     SourceRange,
                               elem_size: *Expr,
                               count:     *Expr) -> *CxxNewExpr {
        var *node = unsafe (ctx->alloc<CxxNewExpr>() as *CxxNewExpr)
        node->kind      = ExprKind::CxxNewExpr
        node->range     = range
        node->init      = &null
        node->elem_size = elem_size
        node->count     = count
        node->storage   = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *CxxNewExpr {
        var *node = unsafe (ctx->alloc<CxxNewExpr>() as *CxxNewExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::CxxNewExpr
        node->range         = range
        node->init          = &null
        node->elem_size     = &null
        node->count         = &null
        node->storage       = &null
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub fn is_array(self) -> bool {
        return self.elem_size != &null
    }

    /// The element type of the array form.
    pub fn elem_type(self) -> *Type? {
        if self.elem_size == &null || !isa<SizeOfExpr>(self.elem_size) {
            return &null
        }

        return cast<SizeOfExpr>(self.elem_size)->type_arg
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::CxxNewExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::CxxNewExpr
    }
}

///
///  PackExpansionExpr
///  foo... variadic unpack expansion.
///
pub class PackExpansionExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()
    /// The pack is read again after this expansion on some path (MoveCheck),
    /// so it must not forward (a forward moves each element), and
    /// EmitIR spells it `xs...`, which copies into a by-value parameter.
    pub var reread: bool = false

    pub static fn create(ctx:     *ASTContext,
                         range:   SourceRange,
                         operand: *Expr) -> *PackExpansionExpr {
        var *node = unsafe (ctx->alloc<PackExpansionExpr>() as *PackExpansionExpr)
        node->kind    = ExprKind::PackExpansionExpr
        node->range   = range
        node->operand = operand
        node->reread  = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *PackExpansionExpr {
        var *node = unsafe (ctx->alloc<PackExpansionExpr>() as *PackExpansionExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::PackExpansionExpr
        node->range         = range
        node->reread        = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::PackExpansionExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::PackExpansionExpr
    }
}

/// Which `as` was written. The word after `as` selects a DIFFERENT ladder,
/// not a hint on the same one: `static` disables the dynamic rungs, `const`
/// asserts the const-cast rung and errors on anything else, `unsafe` opens
/// the reinterpret rung. CastTyping dispatches on this before it looks at
/// either type.
pub enum CastMode derives u8 {
    Default = 0, ///< `a as T`
    Static,      ///< `a as static T`
    Const,       ///< `a as const T`
    Unsafe,      ///< `a as unsafe *T`
}

///
///  TypeCastExpr
///  expr as Type
///  expr as unsafe *Derived   (unsafe pointer cast)
///
pub class TypeCastExpr derives Expr {
    pub var operand: *Expr = unset_ptr<Expr>()
    pub var target:  *Type = unset_ptr<Type>()

    /// Mirrors `mode == CastMode::Unsafe`; the printer and ClangDiagAdapter
    /// still read the bool.
    pub var is_unsafe: bool     = false
    pub var mode:      CastMode = CastMode::Default
    /// A lowering's `T&&` that moves only where the value cannot be copied
    /// (SemaContext::instance_move_sites): the instance of the generic body
    /// decides, and EmitIR spells it with LowerTargets::instance_move().
    pub var instance_move: bool = false

    /// The user operator overload resolution selected, or null for a builtin
    /// operator. Written by X (OperatorTyping / MemberTyping / CastTyping),
    /// read by OperatorLowering, which rewrites the node into the call.
    pub var resolved_op: *Decl? = null
    pub var op_via_free: bool   = false ///< a free `op` found by ADL (every operand is an argument).

    /// The registered instance of a GENERIC extension's `op as` chosen as
    /// resolved_op (`extend <T> [T] { fn op as ... }` on a `[i32]`), or null:
    /// ExtensionLowering spells the call's template arguments from it. A
    /// member's `op as` has none; C++ finds `operator T` on the instance.
    pub var op_instance: *InstanceEntry? = null

    /// The converting constructor rung 5d selected, or null. Separate from
    /// resolved_op: a constructor has no op_token to spell. OperatorLowering
    /// rewrites the cast into the construction.
    pub var resolved_ctor: *Decl? = null

    /// A widening the implicit rules would also do (a lattice I/W rung or a
    /// pointer upcast). Written by CastTyping; read where the slot's type is
    /// only known after the cast was typed (a call argument, before
    /// overload resolution picks the parameter) to decide the
    /// redundant-cast lint there.
    pub var widening: bool = false

    /// The operand already has the written type (SC031W): the cast converts
    /// nothing and is its operand, so a transfer of the cast is a transfer of
    /// the operand (MoveCheck) and lowering hands the operand on. Written by
    /// CastTyping; a narrowed nullable or a literal taking the cast's type is
    /// not one.
    pub var identity: bool = false

    /// `x as T?` from an x of type T: the implicit T -> T? written out.
    /// Written by CastTyping; MoveCheck transfers the operand into the
    /// nullable as it does at an implicit site, so a MOVE x is moved, not
    /// copied, and is moved-from after the cast.
    pub var nullable_wrap: bool = false

    /// `p as (*D)?` from a `*B` with D below B: the CHECKED downcast
    /// (casting.md), null when the dynamic type is not a D. Written by
    /// CastTyping; EmitIR spells it as a dynamic_cast whose null pointer
    /// becomes the null nullable (a static_cast to `Null<D*>` would
    /// neither check nor map null).
    pub var checked_downcast: bool = false

    /// `x as U?` from a `T?` with no conversion of its own: the cast
    /// converts the value and keeps null (Compiler/Spec/Nullables.md#casts).
    /// Written by CastTyping, which judged the cast from `T`; every other
    /// verdict on the node (resolved_op, resolved_ctor, checked_downcast,
    /// enum_check) is the `T as U?` one. CoalesceLowering expands it into
    /// `if x? => <value> as U? else null` and clears it.
    pub var null_lift: bool = false

    /// `p as *D` from a `*B` with D below B: the ASSERTING downcast
    /// (Compiler/Spec/Panic.md#crashes-are-not-panics), which crashes when the dynamic type is not a D.
    /// Written by CastTyping; OperatorLowering expands it into a
    /// statement expression over a `dynamic_only` cast and a crash call,
    /// and clears it.
    pub var asserting_downcast: bool = false

    /// The local whose destructor this move disarms: a cast CopyMoveLowering
    /// made at a move site a provider disarmed (SemaContext::disarm_sites,
    /// Optimize/LocalDisposition.k). EmitIR ends the local's lifetime
    /// here without running its destructor. Null on every other cast.
    pub var disarms: *Decl? = null
    /// The by-value parameter (a ParamDecl) this value is the argument of,
    /// when it may hand its storage to the callee: the parameter's type as
    /// the call instantiates it is the value's own, and nothing can leave
    /// the call between the argument's evaluation and the call itself
    /// (SemaContext::hand_sites). On a move's cast, or on a cast of a
    /// prvalue to its own type that CopyMoveLowering wraps it in to carry
    /// this. EmitIR hands the storage over only where the callee ends the
    /// object (ParamOwner, EmitIR::_value_arg), and writes the wrapped
    /// prvalue as it stands everywhere else.
    pub var hand: *Decl? = null

    /// This move is into a parameter MoveCheck could not see
    /// (SemaContext::kept_move_sites): the moved place keeps whatever
    /// destroys it, so nothing is lost when the callee does not take the
    /// value.
    pub var kept: bool = false

    /// The member of the C++ record `taker_of` this move is the one
    /// argument of, when the instance picks its overload (SemaContext::
    /// forward_takers), else null: EmitIR hands over the moved place itself
    /// where that member takes a `T&&`, and a temporary moved from it where
    /// it does not (LowerTargets::move_to).
    pub var taker:    *ChainExpr::Step? = null
    pub var taker_of: *Type?            = null

    /// The bare `dynamic_cast<D*>(p)`, a null pointer on a miss: only
    /// OperatorLowering's expansion of an asserting downcast makes one.
    /// EmitIR spells it as is.
    pub var dynamic_only: bool = false

    /// E, for `v as E` (or `v as E?`) into a CLOSED plain enum (not
    /// `@open`) from an operand that is not a constant, else null: the value
    /// is checked against E's variants at run time and a miss crashes (the crash family, Compiler/Spec/Panic.md#crashes-are-not-panics). Written
    /// by CastTyping once the operand is known not to fold (a constant is
    /// checked there, at compile time); OperatorLowering builds the check.
    pub var enum_check: *Decl? = null

    /// `p as unsafe *B` between two record pointees one of which derives
    /// from the other: the address moves to (or back from) the base
    /// subobject, as an implicit upcast already does. A reinterpret there
    /// is right only for a first base at offset 0; through any other base
    /// it reads the wrong fields. Written by CastTyping; EmitIR spells it
    /// as static_cast (a C-style cast when it also drops a qualifier).
    pub var base_adjust: bool = false

    /// CastTyping took the reinterpret rung: written `as unsafe`, or a
    /// target whose canonical is an unsafe pointer however it is spelled (a
    /// C pointer typedef, an alias). EmitIR keys the C++ cast on this, not
    /// on the spelling: static_cast cannot turn an integer into a pointer
    /// or retype a pointer to an unrelated record.
    pub var reinterpret: bool = false

    pub static fn create(ctx:       *ASTContext,
                         range:     SourceRange,
                         operand:   *Expr,
                         target:    *Type?,
                         is_unsafe: bool = false,
                         mode:      CastMode = CastMode::Default) -> *TypeCastExpr {
        var *node = unsafe (ctx->alloc<TypeCastExpr>() as *TypeCastExpr)
        node->kind    = ExprKind::TypeCastExpr
        node->range   = range
        node->operand = operand
        node->target        = unwrap!(target)
        node->is_unsafe     = is_unsafe
        node->mode          = mode
        node->resolved_op   = &null
        node->op_via_free   = false
        node->resolved_ctor = &null
        node->base_adjust   = false
        node->reinterpret   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *TypeCastExpr {
        var *node = unsafe (ctx->alloc<TypeCastExpr>() as *TypeCastExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::TypeCastExpr
        node->range         = range
        node->resolved_op   = &null
        node->op_via_free   = false
        node->resolved_ctor = &null
        node->base_adjust   = false
        node->reinterpret   = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::TypeCastExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::TypeCastExpr
    }
}

///
///  ImplicitBoundaryCastExpr
///  Inserted by sema at FFI call boundaries. Not visible in source.
///  Carries original expr + source type + target ABI type for codegen.
///
pub class ImplicitBoundaryCastExpr derives Expr {
    pub var original:    *Expr = unset_ptr<Expr>()
    pub var source_type: *Type = unset_ptr<Type>()
    pub var target_type: *Type = unset_ptr<Type>()

    pub static fn create(ctx:         *ASTContext,
                         range:       SourceRange,
                         original:    *Expr,
                         source_type: *Type,
                         target_type: *Type) -> *ImplicitBoundaryCastExpr {
        var *node = unsafe (ctx->alloc<ImplicitBoundaryCastExpr>() as *ImplicitBoundaryCastExpr)
        node->kind        = ExprKind::ImplicitBoundaryCastExpr
        node->range       = range
        node->original    = original
        node->source_type = source_type
        node->target_type = target_type
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ImplicitBoundaryCastExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ImplicitBoundaryCastExpr
    }
}

// // free function: is_primary_expr
// eval fn is_primary_expr(expr: *Expr) -> bool {
//     switch expr->kind {
//         case ExprKind::IntegerLiteralExpr:
//         case ExprKind::FloatingLiteralExpr:
//         case ExprKind::StringLiteralExpr:
//         case ExprKind::CharacterLiteralExpr:
//         case ExprKind::BooleanLiteralExpr:
//         case ExprKind::NullLiteralExpr:
//         case ExprKind::ListLiteralExpr:
//         case ExprKind::TupleLiteralExpr:
//         case ExprKind::SetLiteralExpr:
//         case ExprKind::MapLiteralExpr:
//         case ExprKind::ArrayInitializerExpr:
//         case ExprKind::VectorInitializerExpr:
//         case ExprKind::MapInitializerExpr:
//         case ExprKind::SetInitializerExpr:
//         case ExprKind::NamedInitializerExpr: // ambiguous
//         case ExprKind::AnonInitializerExpr:
//         case ExprKind::ChainExpr: // ambiguous
//         case ExprKind::NamedIdentExpr:
//         case ExprKind::SelfExpr:
//         case ExprKind::GroupingExpr:
//         case ExprKind::IfExpr:
//         case ExprKind::InlineTryCatchExpr:
//         case ExprKind::ClosureExpr:
//         case ExprKind::MacroInvocationExpr: // ambiguous
//         case ExprKind::SizeOfExpr:
//         case ExprKind::AlignOfExpr:
//         case ExprKind::TypeOfExpr:
//         case ExprKind::AwaitExpr:
//         case ExprKind::SpawnExpr:
//         case ExprKind::ThreadExpr:
//         case ExprKind::EvalExpr:
//         case ExprKind::UnaryOperatorExpr: // ambiguous
//         case ExprKind::PackExpansionExpr: // ambiguous
//             return true;

//         default:
//             return false;
//     }

//     return false;
// }
///
///  ParenExpr
///  ( expr )
///
///  Source-fidelity only. See ExprKind::ParenExpr.
///
pub class ParenExpr derives Expr {
    pub var inner: *Expr = unset_ptr<Expr>()

    pub static fn create(ctx: *ASTContext, range: SourceRange, inner: *Expr) -> *ParenExpr {
        var *node = unsafe (ctx->alloc<ParenExpr>() as *ParenExpr)
        node->kind  = ExprKind::ParenExpr
        node->range = range
        node->inner = inner
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ParenExpr {
        var *node = unsafe (ctx->alloc<ParenExpr>() as *ParenExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::ParenExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    /// Strips any number of nested ParenExpr layers. What sema/codegen want
    /// whenever a Verbatim-parsed tree reaches them.
    fn strip(self) -> *Expr? {
        return strip_parens(self.inner)
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ParenExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ParenExpr
    }
}

///
///  VerbatimExpr
///  an unmodelled source span, reproduced as written
///
///  Source-fidelity only. See ExprKind::VerbatimExpr.
///
pub class VerbatimExpr derives Expr {
    /// The exact source span to reproduce. `range` (from Expr) covers the same
    /// text; `span` is kept separate so a future lowering can rewrite `range`
    /// without losing what to print.
    pub var span: SourceRange

    static fn create(ctx: *ASTContext, range: SourceRange, span: SourceRange) -> *VerbatimExpr {
        var *node = unsafe (ctx->alloc<VerbatimExpr>() as *VerbatimExpr)
        node->kind  = ExprKind::VerbatimExpr
        node->range = range
        node->span  = span
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn create_error(ctx: *ASTContext, range: SourceRange) -> *VerbatimExpr {
        var *node = unsafe (ctx->alloc<VerbatimExpr>() as *VerbatimExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::VerbatimExpr
        node->range         = range
        node->span          = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::VerbatimExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::VerbatimExpr
    }
}

/// How a closure holds one captured binding, as ClosureCaptures decided it
/// (Sema/Check/CaptureAnalysis.k) and EmitIR spells it in the lambda's
/// capture list (Compiler/Spec/Codegen.md#emitir, Closures).
///
///   Copy        its own copy (`x`): no list, or `|x|`.
///   Move        its own value, moved in (`x = static_cast<T&&>(x)`): a by-copy
///               capture of a MOVE type (ownership.md, Default capture).
///   Ptr         a pointer to the original (`x = &x`): `|*x|`, `|*|`.
///   ConstPtr    a `*const T` to it (`x = static_cast<const T*>(&x)`).
///   Self        the enclosing `self`, a pointer already (`this`, or an
///               extension member's receiver parameter).
///
/// A binding an enclosing closure already holds by pointer is that pointer
/// inside it (ExprTyper::_capture_view), so an inner closure copies the
/// pointer (Copy) or converts it (ConstPtr with `via_ptr`), never takes its
/// address again.
pub enum CaptureMode derives u8 {
    Copy,
    Move,
    Ptr,
    ConstPtr,
    Receiver, // `self` (a method's receiver); not `Self`, a Stage 1 keyword
}

///
///  ClosureExpr
///  fn <T> (x: T, y: i32)|captured| -> i32 { x + y + captured }
///  fn (x: i32) { std::print(x) }
///
///  params, generics, captures, return type, and body are all parsed by
///  DeclParse since they share structure with function declarations.
///  The body is a *Stmt (block statement) or *Expr (single expression).
///
pub class ClosureExpr derives Expr {
    pub struct Capture {
        pub var name:     *NamedIdentExpr? ///< the captured variable's name token.
        pub var by_ptr:   bool             = false ///< true if `|&captured|`, false if `|captured|`.
        pub var is_const: bool             = false ///< true if `|const &captured|`, false otherwise.
    }

    pub var captures:       FrozenList<Self::Capture> ///< captured variables, in source order.
    pub var params:         FrozenList<*ParamDecl>
    pub var generic_params: FrozenList<*GenericParamDecl>
    pub var body_block:     *CompoundStmt?                = null
    pub var body_expr:      *Expr?                        = null
    pub var return_type:    *Type? ///< null if inferred.
    pub var body_kind:      FnBodyKind                    = FnBodyKind::None
    pub var modifiers:      FnModifier                    = FnModifier::None
    /// `fn (x: i32) panic(E) -> T`: the declared set, as on FunctionDecl.
    pub var panic_set: FrozenList<*Type>
    /// As on FunctionDecl: the specifier as written and the parameter
    /// list's `)`, for fix-its; the final set and whether it is readable.
    pub var panic_range: SourceRange
    pub var params_end:  SourceRange
    pub var panic_eff:   FrozenList<*Type>
    pub var panic_state: PanicSetState     = PanicSetState::None
    /// As on FunctionDecl: the lambda's C++ result when it panics.
    pub var panic_result:        *Type? = null
    pub var is_variadic:         bool   = false ///< trailing `...name: T` pack param.
    pub var is_noreturn:         bool   = false
    pub var explicit_no_capture: bool   = false
    /// `|...|` / `||` as written, for a fix-it; invalid when there is none.
    pub var capture_range: SourceRange

    /// One binding the closure holds.
    pub struct Held {
        pub var decl: *Decl?      = null
        pub var mode: CaptureMode = CaptureMode::Copy
        /// An enclosing closure holds `decl` by pointer, so the name is that
        /// pointer here.
        pub var via_ptr: bool = false
        /// The first use of the capture in the closure (a named capture's
        /// own name in the list): what MoveCheck reads as the capture's
        /// read. The tree's, before any lowering rebuilds it.
        pub var first_use: *NamedIdentExpr? = null
        /// A Move capture that empties a local whose moves are disarmed
        /// (LocalEnds::settle): EmitIR builds the capture out of the
        /// local's union storage and clears its flag there, so the
        /// moved-from object is not destroyed.
        pub var disarms: bool = false
    }

    /// What the closure holds, decided once by ClosureCaptures (CHECK) and
    /// read by MoveCheck, FinallyLowering and EmitIR: the captured bindings
    /// in first-use order (a named list's order for a named list).
    /// `caps_resolved` is false until the check has run; EmitIR ICEs on it.
    pub var held:          FrozenList<Self::Held>
    pub var caps_resolved: bool                   = false
    /// As on FunctionDecl: the closure is a C++ function of its own.
    pub var dynamic_frame: bool = false
    /// A generic closure's parameters are uniqued on a decl like any
    /// template's: this function (FunctionDecl::closure_of), made by
    /// TypeResolution, which shares the closure's generic parameters,
    /// parameters and result. Null when the closure is not generic.
    pub var generic_owner: *FunctionDecl? = null

    pub static fn create(ctx: *ASTContext, range: SourceRange) -> *ClosureExpr {
        var *node = unsafe (ctx->alloc<ClosureExpr>() as *ClosureExpr)
        node->kind          = ExprKind::ClosureExpr
        node->range         = range
        node->body_kind     = FnBodyKind::None
        node->body_block    = &null
        node->body_expr     = &null
        node->return_type   = &null
        node->generic_owner = &null
        node->capture_range = SourceRange::invalid()
        node->caps_resolved = false
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    pub static fn create_error(ctx: *ASTContext, range: SourceRange) -> *ClosureExpr {
        var *node = unsafe (ctx->alloc<ClosureExpr>() as *ClosureExpr)
        node->kind          = ExprKind::RecoveryExpr
        node->recovery_kind = ExprKind::ClosureExpr
        node->range         = range
        node->init_annotations(&ctx->ast_alloc)
        return node
    }

    static fn classof(ptr: *const Expr) -> bool {
        return ptr->kind == ExprKind::ClosureExpr
    }

    static fn expr_kind() -> ExprKind {
        return ExprKind::ClosureExpr
    }
}
