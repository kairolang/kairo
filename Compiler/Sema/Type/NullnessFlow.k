/// --- The Kairo Project --------------------- Sema/Type/NullnessFlow.k --- ///
///
/// The nullness analysis (Compiler/Spec/Nullables.md#nullness-analysis, §4, §5):
/// what each nullable place holds at each point of a body, and
/// the one classifier every spelling of the null test goes through.
///
///   \detail
///     `x?` is the null test; every other spelling desugars to it (2.1, 2.2):
///
///       x?            present     x != null     present     null != x   present
///       !x?           absent      x == null     absent      null == x   absent
///
///     looking through parentheses, and through `!` / `not` at any depth
///     (each flips the polarity: `!(x == null)` is `x?`). `null_test_of`
///     is the ONLY place that knows these spellings. NullTestLowering lowers
///     through it and the analysis below narrows through it, so a spelling
///     cannot lower one way and narrow another. A new spelling (the `x?`
///     inside a desugared `??` / `?.` / `unwrap!()`) is added here and
///     nowhere else.
///
///     It classifies TYPED trees. A test is one only when its operand's
///     type is nullable: a user `op ?` on a record (resolved_op set) is that
///     record's operator, not a null test, and `p == &null` on an `unsafe
///     *T` is a pointer comparison.
///
///     THE ANALYSIS runs during typing (§5): the type of a use depends on it.
///     ExprTyper and its mixins own none of it; they REPORT what they walk
///     and ASK at each use:
///
///       enter() / leave()      a function or closure body (TyperFrame);
///                              a function starts from nothing known, a
///                              closure from its by-copy captures
///       define / assign        a definition or `=` and its right side SET
///                              the state from the value (§3.2)
///       cond_of / store_cond   a condition's true and false sets (§3.3);
///                              `&&` / `||` store theirs while typed
///       safe_call_enter/leave  a `?.` call: its arguments are typed with
///                              the receiver chain's `?.` prefixes NonNull
///       join / diverge         control-flow merges, and `return` /
///                              `break` / `continue` / `panic` / a `-> !`
///                              call (the env becomes unreachable, which a
///                              join ignores: that is the early exit)
///       loop_enter/leave,      loops (see below), and `break`'s state;
///         on_break, label_next a label names the loop it precedes
///       finally_enter/leave,   a `finally` body and the block it is in
///         block_leave          (see below)
///       after_call             any call: globals, statics and escaped
///                              places are Maybe again
///       passed                 an argument or an operand given to a resolved
///                              callee, by a call or by what typing makes
///                              one of (implied_call, converted, iterated)
///       deferred_call          the same, for a callee an instance picks
///       generator_made,        a generator keeps what it was given, and its
///         suspended            caller runs while it is suspended
///       weaken, inout_arg,     a write the analysis cannot see the value
///         mutable_self_call    of (3.4)
///       note_read / read_value a use names a nullable place / the consumer
///                              needs its VALUE (§4)
///
///     A PLACE is a local, a parameter or a global, plus a path of fields
///     read with `.` (`o.cache.v`); a vector of decls, root first. Its state
///     is NonNull, Null or Maybe; a place with no fact is Maybe. An
///     assignment to a place drops the facts of every path under it.
///
///     A read is NARROWED lazily, by the consumer that needs the value. The
///     use itself (`_type_ident`, a chain ending on a nullable field) only
///     records the state its place had at that point (note_read); a
///     consumer that reads the value (an operator, `.` / `->`, `*`, a
///     conversion to `T`, a call taking `T`) calls read_value: a NonNull
///     place is then typed `T` and marked (NamedIdentExpr::narrowed_from,
///     ChainExpr::Step::narrowed_from) for NarrowedAccessLowering; a Maybe
///     or Null one is the §4.2 error. Every other use (`x?`, `== null`,
///     `= null`, passing to a `T?`) never asks, so it keeps `T?`. The state
///     is the one recorded at the use, so a consumer typed after a later
///     assignment (`f(x, x = null)`) still reads the state x had where it
///     was written, and the memo (one type per node) is never contradicted.
///
///     WEAKENING (3.4): a write the analysis cannot see the value of makes
///     a place Maybe, noted with what did it: a call that is given the place
///     for a parameter it may write (param_may_write, for Kairo and C++
///     callees alike: an `@inout` argument, a C++ `T&`), a call taking the
///     place's owner as a mutable `self` (every path under the receiver, and
///     the receiver itself only when the method extends the nullable), and a
///     pointer. A call is one typing resolves, whether or not it is written:
///     an operator, a cast, a conversion, a subscript, a `for`, an f-string's
///     hole. A callee an instance picks writes unless every candidate only
///     reads. While a generator is suspended its caller may write the place it
///     was yielded, `self` and the `@inout` arguments. A `&x` is followed from
///     where it is typed (address_taken): until a consumer accounts for it
///     (the `@inout` marker; a `*const` parameter) it may be anywhere, so
///     every later call (after_call) and every write the analysis cannot
///     place (`*p = v`, `p->f = v`: write_through) weakens `x`. A `const`
///     pointer, a `const self` call and a by-value pass weaken nothing; a
///     move is MoveCheck's (its moved-from rule reports the later use).
///
///     LOOPS (3.5): the body is typed once, from the head, so the head's
///     state must hold on every back edge. loop_enter pre-scans the body
///     path by path (NullLoopScan): a place proven before the loop stays
///     proven unless some path may bring it back holding anything else.
///     The condition is typed at the head, so `while x?` proves `x` at the
///     top of the body whatever the body does; after a loop, its false set
///     joined with each `break` (a labeled one joins into its own loop).
///
///     FINALLY: a `finally` body runs at every exit of its block (falling
///     off the end, `return`, `break`, `continue`, a panic), after any part
///     of the rest of the block ran. finally_enter types it from the state
///     at the `finally` less every place the rest may change anywhere
///     (NullLoopScan::run_unordered, as for a `catch` arm), each noted with
///     the change and the exit the body runs at; finally_leave puts the
///     state at the `finally` back for the code after it, which runs first.
///     The body's own writes land where it runs: at the block's end
///     (block_leave) and on a `break` out of the block (on_break).
///
///     ALIASES (3.7): a CARRIER is a local holding a pointer or a closure
///     that captures by non-const pointer; it carries the places a write
///     through it, or a call of it, may change (`var p = &x`, `var clear =
///     fn ()|*x| {..}`, a copy `var q = p`; closure_made records a closure's
///     set). A carrier's value, like a fresh `&x` or closure, has ESCAPED
///     until a consumer accounts for it (consumed): `*p`, `p->f`, `p()`
///     (call_value, which weakens what it carries), a copy into a local, a
///     `*const` parameter, the `@inout` marker, a null test (`p?`,
///     `p == null`). Any other use (an argument, a field, a global,
///     `return`) leaves it escaped, and then every call weakens what it
///     carries (after_call). A write that is no place goes through
///     _through: through a carrier it weakens what that carries, through
///     anything else every escaped place. A closure body
///     starts (_closure_entry) with its by-copy captures in the state they
///     had where it was made, less what the body assigns them (the copy
///     persists between calls); a by-pointer capture is the pointer there
///     (ExprTyper::_capture_view types `x` as `*T`, marking the name
///     capture_ptr), so `x` is no place and `*x` is the variable's: a
///     place rooted at its decl, which starts Maybe and is `global`
///     (_shared), since anything holding a pointer to the variable may
///     write it during any call.
///
///     BINDERS: a `match` binder that reads the payload in place
///     (BinderBorrow::binder_in_place) has a fact under the place matched,
///     from the arm's start (bind_arm): NonNull until a write there, by the
///     rules above, makes it Maybe (_unbind). Reading the binder then is an
///     error. The place goes on through pointers and elements
///     (null_loose_place). Where a pointer is certain to point at one place
///     (NullFact::to), a match through it files its binders there too (`via`),
///     and a write certain to land there ends them. The fact changes no type,
///     so no scan guesses it ahead of the code that decides it: where code runs
///     again, or later than it is typed, the reads (_uses) and the changes
///     (_ended) met while typing are compared afterwards. A loop's head is
///     reached with what its back edges left (loop_leave), a `catch` arm after
///     any change in its `try` (try_entry), and a `finally` body after any
///     change in the rest of its block (block_leave). A `yield` ends no binder.
///
///   Phase: TYPE (the analysis, driven by ExprTyper); the classifier is
///   also called by LOWER (NullTestLowering).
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
ffi "c++" import "vector"

import AST::ASTSupport::{
    FrozenList,
    create_empty_frozen_list,
}
import AST::Context::SymbolTable::{
    DeclName,
    OverloadCell,
}
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_cxx_handoff,
    decl_pack_param,
    is_mutable_lref,
    null_flow_is_global,
    param_may_write,
    peel_ref,
}
import AST::ExprFacts::{
    arg_place,
    callee_decl,
    const_lvalue,
    for_by_pointer,
    member_path,
    past_expansion,
    place_subscript,
    subscript_of,
}
import AST::Kind::StmtKind::StmtKind
import AST::LangItems::{
    LangAttrs,
    TUPLE_MAX_ARITY,
}
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    RecordType,
    canon_has_atomic,
    canon_has_const,
    canon_quals,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
    StructDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Expressions::TupleLiteralExpr
import AST::Node::Patterns::{
    AlternationPattern,
    BindingPattern,
    ConstructorPattern,
    TupleDestructurePattern,
}
import AST::Node::PrimaryExpressions::{
    BooleanLiteralExpr,
    ChainExpr,
    CharacterLiteralExpr,
    FloatingLiteralExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    NullLiteralExpr,
    StringLiteralExpr,
}
import AST::Node::Statements
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    NullableType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::VisibilityFacts::decl_in_library
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Registry::DiagID
import Location::SourceLocation::SourceLocation
import Location::SourceRange::SourceRange
import Sema::Check::CaptureAnalysis::{
    FreeVarScan,
    closure_declares,
}
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
    moves_on_pass,
}
import Sema::Check::PatternSpace::PatternSpace
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::SemaContext
import Sema::Type::BinderBorrow::{
    binder_copies,
    binder_in_place,
    binder_kept,
    binder_sizeless,
    match_in_place,
    refuse_changed_binder,
}
import Sema::Type::Substitution::Substitution
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// One classified null test. `operand` is the nullable tested, null when
/// the expression is no null test. `present` is the polarity: true when the
/// expression is true exactly when `operand` holds a value (`x?`,
/// `x != null`), false when it is true exactly when it is null (`!x?`,
/// `x == null`).
pub struct NullTest {
    var operand: *Expr? = null
    var present: bool   = true
}

/// `e` without the parentheses around it.
pub fn null_flow_strip_parens(e: *Expr?) -> *Expr? {
    var *x? = e
    while x != &null && isa<Expressions::ParenExpr>(x) {
        x = cast<Expressions::ParenExpr>(x)->inner
    }

    return x
}

/// `e` is the `null` (or `&null`) literal, through parentheses: that
/// literal, else null. Untyped on purpose: OperatorTyping asks before it
/// types the operands, so a `null` against a non-nullable gets the null
/// comparison's error, not the literal's "cannot infer".
pub fn null_literal_of(e: *Expr) -> *NullLiteralExpr? {
    var *x? = null_flow_strip_parens(e)
    if x == &null || !isa<NullLiteralExpr>(x) {
        return &null
    }

    return cast<NullLiteralExpr>(x)
}

/// `t` is a nullable, read as a value (a C++ `T?&` is its `T?`).
pub fn null_flow_type_is_nullable(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = canon_unqual(peel_ref(t))
    return c != &null && isa<NullableType>(c)
}

/// `e` has a nullable type, read as a value (a C++ `T?&` is its `T?`).
pub fn null_flow_is_nullable(e: *Expr?) -> bool {
    if e == &null {
        return false
    }

    return null_flow_type_is_nullable(e->type_)
}

/// The canonical of `t` through one nullable: `(*T)?` is `*T`, `T` is `T`.
/// What a pointer or scalar test asks of a value that may be nullable.
pub fn null_flow_through_nullable(t: *Type?) -> *Type? {
    var *c? = canon_unqual(t)
    if c != &null && isa<NullableType>(c) {
        c = canon_unqual(cast<NullableType>(c)->inner)
    }

    return c
}

/// The null test `e` is, or one with no operand. See the file header for
/// the spellings.
pub fn null_test_of(e: *Expr) -> NullTest {
    var out = NullTest{}
    var *x? = null_flow_strip_parens(e)
    if x == &null {
        return out
    }

    if isa<Expressions::UnaryOperatorExpr>(x) {
        var *u = cast<Expressions::UnaryOperatorExpr>(x)
        if u->resolved_op != &null { // a user operator, never the test.
            return out
        }

        var k = u->op_token.kind
        if u->is_postfix() && k == TokenKind::OpQuestion {
            if !null_flow_is_nullable(u->operand) {
                return out
            }

            out.operand = u->operand
            out.present = true
            return out
        }

        if u->is_prefix() && (k == TokenKind::OpExclaim || k == TokenKind::KwNot) {
            var inner = null_test_of(u->operand)
            if inner.operand != &null {
                inner.present = !inner.present
            }

            return inner
        }

        return out
    }

    if isa<Expressions::BinaryOperatorExpr>(x) {
        var *b = cast<Expressions::BinaryOperatorExpr>(x)
        if b->resolved_op != &null {
            return out
        }

        var k = b->op_token.kind
        if k != TokenKind::OpEqualEqual && k != TokenKind::OpExclaimEqual {
            return out
        }

        var *ln? = null_literal_of(b->lhs)
        var *rn? = null_literal_of(b->rhs)
        if ln != &null == (rn != &null) { // neither, or `null == null`.
            return out
        }

        var *other = if (ln != &null) => (b->rhs) else => b->lhs
        if !null_flow_is_nullable(other) { // `p == &null` on a raw pointer.
            return out
        }

        out.operand = other
        out.present = k == TokenKind::OpExclaimEqual
        return out
    }

    return out
}

/// # The analysis

/// What a place is proven to hold (Compiler/Spec/Nullables.md#places-and-states). A place with no fact is
/// Maybe: sound, not complete.
pub enum Nullness derives u8 {
    Maybe = 0,
    NonNull,
    Null,
}

/// Why a place has its state, for the note on an access error.
pub enum NullWhy derives u8 {
    None = 0,
    Assigned,  ///< a definition or `=` gave it this value (`at`).
    Tested,    ///< the null test at `at` decided it on this path.
    Called,    ///< a global, after the call at `at`.
    Looped,    ///< assigned at `at` inside the loop whose head this is.
    Inout,     ///< passed `@inout` at `at`: the callee may have written it.
    MutSelf,   ///< a path under the receiver of the mutable-self call at `at`.
    Escaped,   ///< a pointer to it, taken at `at`, is out of the analysis's sight.
    Through,   ///< written through a pointer to it at `at`.
    Aliased,   ///< the call at `at` runs a closure that holds a pointer to it.
    Caught,    ///< changed at `at` in a `try` that may have thrown after it.
    Finally,   ///< changed at `at` after a `finally` whose body runs at `runs`.
    Ran,       ///< changed at `at` by a `finally` body that ran when its block was left.
    Passed,    ///< given at `at` to a call that may write it.
    Suspended, ///< within the caller's reach while the function is suspended at `at`.
    Atomic,    ///< never known: each read of an atomic is a new one (null_place_atomic).
}

/// How a write is known to land in a place: it names it, it goes through a
/// pointer certain to point there (NullFact::to), or through one that may.
pub enum NullBy derives u8 {
    Name = 0,
    Aim,
    Maybe,
}

/// A pointer to `place`, taken by the `&` at `node` (at `at`), that no
/// consumer has accounted for yet: until one does (an `@inout` marker, a
/// `*const` parameter), any call may write through it, and so may any
/// write the analysis cannot place (`*p = ...`).
/// With `inside` the pointer reaches the paths strictly under `place`
/// alone (a `self` a suspended generator keeps). `yielded`: the place was
/// handed to the generator's caller, which ends no binder matched in it.
pub struct NullEscape {
    var node:    *Expr?      = null
    var place:   [*Decl]
    var at:      SourceRange
    var inside:  bool        = false
    var yielded: bool        = false
}

extend NullEscape impl Copyable {
    pub fn copy(const self) -> NullEscape {
        return NullEscape {
            node:    self.node,
            place:   self.place.copy(),
            at:      self.at,
            inside:  self.inside,
            yielded: self.yielded,
        }
    }
}

/// One fact: `place` holds `state` here. Every test copies a whole state,
/// so a fact owns nothing: its place is in the arena.
pub struct NullFact {
    var place:  FrozenList<*Decl>
    var state:  Nullness          = Nullness::Maybe
    var why:    NullWhy           = NullWhy::None
    var at:     SourceRange
    var global: bool              = false
    var guard:  bool              = false           ///< a guard changed it, before its arm.
    var runs:   SourceRange                         ///< Finally: the exit where the body runs.
    /// What the pointer `place` holds points at, while it is NonNull and that
    /// is certain: all of this one place. Empty: not known.
    var to: FrozenList<*Decl>
    /// A binder's: `place` is what a pointer it was matched through pointed
    /// at. Only a write that is certain to land there ends it.
    var via: bool = false
}

/// The state at one program point. `dead` is the state after a divergence:
/// unreachable, so a join ignores it, and a read there is allowed.
pub struct NullEnv {
    var facts: [NullFact]
    var dead:  bool       = false
}

extend NullEnv impl Copyable {
    pub fn copy(const self) -> NullEnv {
        return NullEnv { facts: self.facts.copy(), dead: self.dead }
    }
}

/// What the guard of case `arm` may have written of the matched value
/// (NullnessFlow::guard_wrote).
pub struct NullFall {
    var arm:   usize      = 0
    var wrote: [NullFact]
}

/// A free function: a member call on a dependent receiver reaches C++ as a
/// member, and `copy` is not one.
pub fn null_env_copy(const e: NullEnv) -> NullEnv {
    return e.copy()
}

/// A condition's two sets (3.3): what holds when it is true, when false.
pub struct NullCond {
    var t: NullEnv
    var f: NullEnv
}

extend NullCond impl Copyable {
    pub fn copy(const self) -> NullCond {
        return NullCond { t: self.t.copy(), f: self.f.copy() }
    }
}

/// An access error held back while the right side of a §4.1 trap is
/// typed: whether it gets the parenthesizing fix-it depends on every
/// error the right side has.
pub struct NullHeld {
    var e:       *Expr?      = null
    var range:   SourceRange
    var fact:    NullFact
    var on_trap: bool        = false ///< it reads the place the trap's `&&` tested.
}

extend NullHeld impl Copyable {
    pub fn copy(const self) -> NullHeld {
        return NullHeld { e: self.e, range: self.range, fact: self.fact, on_trap: self.on_trap }
    }
}

/// A read, by `e`, of a match binder that was good there: `fact` is the
/// binder's.
pub struct NullUse {
    var e:    *Expr?   = null
    var fact: NullFact
}

/// A call written at `at` and typed once `reads` reads were recorded, of a
/// conversion or a receiver's subscript: it takes the value at `place` as a
/// mutable `self`, and may write any global when `shared`.
pub struct NullConv {
    var place:  [*Decl]
    var at:     SourceRange
    var reads:  u64         = 0
    var shared: bool        = false
}

extend NullConv impl Copyable {
    pub fn copy(const self) -> NullConv {
        return NullConv {
            place:  self.place.copy(),
            at:     self.at,
            reads:  self.reads,
            shared: self.shared,
        }
    }
}

/// `a? && y || z` being typed: z is analysed under the false set of
/// `a? && y`, where `a` is Maybe. Parenthesizing `y || z` puts z on the
/// checked path (4.1).
pub struct NullTrap {
    var place:    [*Decl]
    var open_at:  SourceLocation ///< the start of y.
    var close_at: SourceLocation ///< the end of z.
    var held:     [NullHeld]
}

extend NullTrap impl Copyable {
    pub fn copy(const self) -> NullTrap {
        return NullTrap {
            place:    self.place.copy(),
            open_at:  self.open_at,
            close_at: self.close_at,
            held:     self.held.copy(),
        }
    }
}

/// A note's location (invalid: none), text and own label (invalid: none).
pub struct NullNote {
    var at:    SourceLocation
    var msg:   string         = ""
    var range: SourceRange
}

/// A `finally` whose body is typed, while the rest of its `block` is: the
/// body runs at each exit of the block (block_leave, on_break), from any
/// state the rest leaves. `loops` and `frame` are the depths it was
/// written at: a `break` to a loop below `loops` runs it, a closure body
/// does not. `ran` holds the facts the body itself set, as it left them.
/// `uses` to `uses_end` are the body's reads of a binder (_uses), `ended` to
/// `ended_end` its changes to one (_ended): the rest of the block's follow.
/// `here` is the state where the `finally` is written, until finally_leave.
pub struct NullFinally {
    var block:     *Stmt?     = null
    var body:      *Stmt?     = null
    var loops:     usize      = 0
    var frame:     usize      = 0
    var ran:       [NullFact]
    var uses:      usize      = 0
    var uses_end:  usize      = 0
    var ended:     usize      = 0
    var ended_end: usize      = 0
    var here:      NullEnv
}

extend NullFinally impl Copyable {
    pub fn copy(const self) -> NullFinally {
        return NullFinally {
            block:     self.block,
            body:      self.body,
            loops:     self.loops,
            frame:     self.frame,
            ran:       self.ran.copy(),
            uses:      self.uses,
            uses_end:  self.uses_end,
            ended:     self.ended,
            ended_end: self.ended_end,
            here:      self.here.copy(),
        }
    }
}

/// A local holding a pointer or a pointer-capturing closure (3.7): the
/// places a write through it, or a call of it, may change. `var p = &x`
/// carries `{x}`; `var clear = fn ()|*x| { ... }` carries `{x}`; a copy
/// carries what its source does. A `*const` one carries nothing.
pub struct NullCarrier {
    var decl:   *Decl?    = null
    var places: [[*Decl]]
    var inside: bool      = false ///< it may point at a part of one of them.
}

extend NullCarrier impl Copyable {
    pub fn copy(const self) -> NullCarrier {
        return NullCarrier { decl: self.decl, places: self.places.copy(), inside: self.inside }
    }
}

/// Where a write through a pointer lands: `known`, the places a
/// carrier carries (none: storage no place is under); else anywhere a
/// pointer escaped to, and in `places`, each of them in an element. `placed`:
/// in those alone, though no null fact is filed under an element.
pub struct NullThrough {
    var known:  bool      = false
    var placed: bool      = false
    var places: [[*Decl]]
}

extend NullThrough impl Copyable {
    pub fn copy(const self) -> NullThrough {
        return NullThrough { known: self.known, placed: self.placed, places: self.places.copy() }
    }
}

pub struct NullFrame {
    var env:        NullEnv
    var closure:    *Expressions::ClosureExpr? = null ///< the body is this closure's.
    var loops_base: usize                      = 0
    var traps_base: usize                      = 0
    var escapes:    [NullEscape]                      ///< the enclosing body's, kept for leave().
    var carriers:   [NullCarrier]                     ///< likewise.
    var yields:     *Type?                     = null ///< likewise (NullnessFlow::yields).
}

extend NullFrame impl Copyable {
    pub fn copy(const self) -> NullFrame {
        return NullFrame {
            env:        self.env.copy(),
            closure:    self.closure,
            loops_base: self.loops_base,
            traps_base: self.traps_base,
            escapes:    self.escapes.copy(),
            carriers:   self.carriers.copy(),
            yields:     self.yields,
        }
    }
}

/// The state trial_leave() takes back: how long each list was, and what a trial
/// may change in place.
pub struct NullTrial {
    var env:      NullEnv
    var escapes:  [NullEscape]
    var carriers: [NullCarrier]
    var used:     usize         = 0
    var convs:    usize         = 0
    var uses:     usize         = 0
    var ended:    usize         = 0
    var wiped:    usize         = 0
    var blind:    usize         = 0
}

/// A loop being typed: the states its `break`s leave. The rest is for the
/// binders good at its head (`bound`), whose state there the body may change
/// (loop_leave): the states its `continue`s and its `for`'s update bring back,
/// how many reads (_uses) and writes through a pointer (_blind) came before
/// it, and how many jumps each loop around it had (`marks`: breaks, then
/// continues).
pub struct NullLoop {
    var breaks: [NullEnv]
    var label:  string      = "" ///< the loop's label, or empty.
    var bound:  [NullFact]
    var conts:  [NullEnv]
    var update: NullEnv
    var uses:   usize       = 0
    var blind:  usize       = 0
    var marks:  [usize]
    var body:   SourceRange
}

extend NullLoop impl Copyable {
    pub fn copy(const self) -> NullLoop {
        return NullLoop {
            breaks: self.breaks.copy(),
            label:  self.label.copy(),
            bound:  self.bound.copy(),
            conts:  self.conts.copy(),
            update: self.update.copy(),
            uses:   self.uses,
            blind:  self.blind,
            marks:  self.marks.copy(),
            body:   self.body,
        }
    }
}

/// `a` and `b` name the same place.
pub fn null_place_eq(a: *[*Decl], b: *[*Decl]) -> bool {
    if a->size() != b->size() {
        return false
    }

    for var i: usize = 0; i < a->size(); ++i {
        if (*a)[i] != (*b)[i] {
            return false
        }
    }

    return true
}

/// `f` is `place`'s fact.
pub fn null_fact_of(f: *NullFact, place: *[*Decl]) -> bool {
    return f->place.size() == place->size() && null_fact_under(f, place)
}

/// `f` is the fact of `root` or of a path under it.
pub fn null_fact_under(f: *NullFact, root: *[*Decl]) -> bool {
    if f->place.size() < root->size() {
        return false
    }

    for var i: usize = 0; i < root->size(); ++i {
        if f->place[i] != (*root)[i] {
            return false
        }
    }

    return true
}

/// `a` and `b`, places in the arena, are the same.
pub fn null_kept_eq(a: *const FrozenList<*Decl>, b: *const FrozenList<*Decl>) -> bool {
    if a->size() != b->size() {
        return false
    }

    for var i: usize = 0; i < a->size(); ++i {
        if (*a)[i] != (*b)[i] {
            return false
        }
    }

    return true
}

/// `a` and `b` are facts of one place.
pub fn null_fact_same_place(a: *NullFact, b: *NullFact) -> bool {
    return null_kept_eq(const &a->place, const &b->place)
}

/// The place `p`, out of the arena.
pub fn null_unkept(p: *const FrozenList<*Decl>) -> [*Decl] {
    var out: [*Decl]
    for var i: usize = 0; i < p->size(); ++i {
        out.push((*p)[i])
    }

    return out
}

/// The place of `f`.
pub fn null_fact_place(const f: NullFact) -> [*Decl] {
    return null_unkept(const &f.place)
}

/// `p` is `root` or a path under it.
pub fn null_place_under(const p: [*Decl], const root: [*Decl]) -> bool {
    if p.size() < root.size() {
        return false
    }

    for var i: usize = 0; i < root.size(); ++i {
        if (p)[i] != (root)[i] {
            return false
        }
    }

    return true
}

/// The join at a merge: the weaker state (3.1).
pub fn null_join_state(a: Nullness, b: Nullness) -> Nullness {
    if a == b {
        return a
    }

    return Nullness::Maybe
}

/// The index of `place`'s fact in `env`, or -1.
pub fn null_env_find(env: *NullEnv, place: *[*Decl]) -> i64 {
    for var i: usize = 0; i < env->facts.size(); ++i {
        if null_fact_of(&env->facts[i], place) {
            return i as i64
        }
    }

    return -1
}

/// The index in `env` of the fact of `f`'s place, or -1. A place has one
/// fact, so where the search starts (`from`, wrapping round) changes only
/// its cost.
pub fn null_env_find_same(env: *NullEnv, f: *NullFact, from: usize = 0) -> i64 {
    var n = env->facts.size()
    for var k: usize = 0; k < n; ++k {
        var i = (from + k) % n
        if null_fact_same_place(&env->facts[i], f) {
            return i as i64
        }
    }

    return -1
}

/// `env` with `f` as `f.place`'s fact, the old one replaced. Paths under
/// it keep theirs: a test does not change them, nor what a pointer points at.
/// `from`: where the search for the old one starts (null_env_find_same).
/// Returns the index of `f`.
pub fn null_env_put(env: *NullEnv, f: NullFact, from: usize = 0) -> usize {
    var i = null_env_find_same(env, &f, from)
    if i >= 0 {
        var old = env->facts[i as usize]
        env->facts[i as usize] = f
        if f.why == NullWhy::Tested
            && f.state == Nullness::NonNull
            && old.state == Nullness::NonNull {
            env->facts[i as usize].to = old.to
        }

        return i as usize
    }

    env->facts.push(f)
    return env->facts.size() - 1
}

/// Drop the fact of `place` and of every path under it: what an
/// assignment to `place` does to them before it sets its own. A binder's
/// stays: it is weakened (NullnessFlow::_unbind), so its next read is an error.
pub fn null_env_kill_under(env: *NullEnv, place: *[*Decl]) {
    var any = false
    for var i: usize = 0; i < env->facts.size() && !any; ++i {
        any = null_fact_under(&env->facts[i], place)
    }

    if !any {
        return
    }

    var keep: [NullFact]
    for var i: usize = 0; i < env->facts.size(); ++i {
        if !null_fact_under(&env->facts[i], place) || null_fact_binds(&env->facts[i]) {
            keep.push(env->facts[i])
        }
    }

    env->facts = keep
}

/// The facts of `place` and every path under it (only the paths strictly
/// under it when `strict`) become Maybe, noted `why` at `at`: what a
/// write the analysis cannot see the value of does (3.4). The facts are
/// kept, Maybe, so the access error can say what ended the check. A binder's
/// is another question (null_binder_hit). `strict` leaves a pointer at
/// `place` proven, but it may point elsewhere.
pub fn null_env_weaken_under(env:    *NullEnv,
                             place:  *[*Decl],
                             strict: bool,
                             why:    NullWhy,
                             at:     SourceRange) {
    for var i: usize = 0; i < env->facts.size(); ++i {
        var *f = &env->facts[i]
        if null_fact_binds(f) || !null_fact_under(f, place) {
            continue
        }

        if strict && f->place.size() == place->size() {
            f->to.truncate(0)
            continue
        }

        f->state = Nullness::Maybe
        f->why   = why
        f->at    = at
    }
}

/// ## binders
///
/// A match binder that reads the payload in place is good while nothing
/// wrote what was matched. Its fact is filed under that place, the binder's
/// decl last (`self.state` and `v`): NonNull while `v` holds what the arm
/// matched, Maybe once a write may have changed it.

/// One of the steps `from` up to `to` of the place `p` goes through a pointer
/// (null_loose_place).
pub fn null_place_hops(const p: [*Decl], from: usize, to: usize) -> bool {
    for var i = from; i < to && i < p.size(); ++i {
        if i > 0 && p[i] == p[0] {
            return true
        }
    }

    return false
}

/// `d` is a member of a union, stored in the same bytes as each other one: a
/// C++ record's fields include those of a union without a name in it.
pub fn null_union_member(d: *Decl) -> bool {
    var *f? = dyn_cast<FieldDecl>(d)
    if f == &null {
        return false
    }

    for var i: usize = 0; i < f->cxx_unnamed.size(); ++i {
        if f->cxx_unnamed[i] % 2 == 1 {
            return true
        }
    }

    var *dc? = d->semantic_dc
    return dc != &null && isa_and_present<UnionDecl>(dc->owner_decl())
}

/// `a` and `b` are fields that may lie in the same bytes: the innermost record
/// that holds both, one without a name included, is a union. The fields of an
/// unnamed struct in a union lie side by side.
pub fn null_fields_overlap(a: *Decl, b: *Decl) -> bool {
    var *x?  = dyn_cast<FieldDecl>(a)
    var *y?  = dyn_cast<FieldDecl>(b)
    var *dc? = a->semantic_dc
    if x == &null || y == &null || dc == &null || dc != b->semantic_dc {
        return false // two bases have no field in common bytes.
    }

    var n: usize = 0
    while n < x->cxx_unnamed.size()
        && n < y->cxx_unnamed.size()
        && x->cxx_unnamed[n] == y->cxx_unnamed[n] {
        ++n
    }

    return if (n > 0) => (x->cxx_unnamed[n - 1] % 2 == 1)
           else => isa_and_present<UnionDecl>(dc->owner_decl())
}

/// How many elements the record of the element `d` has: a tuple's, or
/// TUPLE_MAX_ARITY for one of a list (null_list_element). 0 for any other decl.
pub fn null_element_arity(d: *Decl) -> usize {
    var *dc? = d->semantic_dc
    var *owner? = if (isa<FieldDecl>(d) && dc != &null) => (dc->owner_decl()) else => &null
    return if (isa_and_present<StructDecl>(owner)) => (cast<StructDecl>(unwrap!(owner))->tuple_arity as usize) else => 0
}

/// The element of a vector or an array that `s` names, as a decl that every
/// list shares: the field of that number of the widest tuple, or its record
/// where `s` has no literal to say which. Null for what is no list.
pub fn null_list_element(tu: *TypeUtil, s: *Expressions::SubscriptExpr) -> *Decl? {
    var *t? = canon_unqual(peel_ref(s->base->type_))
    if t == &null || !isa<FixedArrayType>(t) && !tu->is_vector_like(t) {
        return &null
    }

    var *all? = dyn_cast_if_present<StructDecl>(
        tu->sc->tuple_pattern(TUPLE_MAX_ARITY),
    )

    var *i? = null_flow_strip_parens(s->index)
    if all == &null || !isa_and_present<IntegerLiteralExpr>(i) {
        return all
    }

    var *n = cast<IntegerLiteralExpr>(unwrap!(i))
    if n->imm == &null
        || n->is_big()
        || n->get_value_hi() != (0 as u64)
        || n->get_value_lo() >= all->fields.size() as u64 {
        return all
    }

    return all->fields[n->get_value_lo() as usize]
}

/// `f` is a binder's fact.
pub fn null_fact_binds(f: *NullFact) -> bool {
    return f->place.size() > 1 && !isa<FieldDecl>(f->place[f->place.size() - 1])
}

/// `f`, a binder's fact, is a guard's mark (NullnessFlow::_marks).
pub fn null_fact_marks(f: *NullFact) -> bool {
    return f->place[f->place.size() - 1] == f->place[0]
}

/// A write to the place `q` may change what the binder at `p` names: one of
/// the two holds the other, or they lie in two members of one union, or
/// behind them: the members may hold one pointer. Two
/// elements of different numbers do not meet. Assigning a pointer (`assign`)
/// leaves what it pointed at (null_loose_place) as it was; so does a new value
/// of a record of pointers and numbers (`flat`), for a binder matched in a
/// record or an enum that one of the pointers leads to: `q` holds neither, and
/// lies in neither where no step of it is the first one behind the pointer. The
/// steps say so only from a variable of this function on: what a pointer, a
/// `self` or an `@inout` leads to may lie in anything.
pub fn null_binder_hit(const p: [*Decl],
                       const q: [*Decl],
                       assign:  bool,
                       flat:    bool = false) -> bool {
    var n = p.size() - 1
    for var i: usize = 0; i < n && i < q.size(); ++i {
        if p[i] != q[i] {
            var a = null_element_arity(p[i])
            var b = null_element_arity(q[i])
            if a > 0 && b > 0 { // two elements may hold one pointer.
                return null_place_hops(p, i, n) && null_place_hops(q, i, q.size())
            }

            if isa<StructDecl>(p[i]) && b > 0 || isa<StructDecl>(q[i]) && a > 0 {
                continue // any element, that one too.
            }

            if a + b > 0 || isa<StructDecl>(p[i]) || isa<StructDecl>(q[i]) {
                return true // one place gives up where the other goes on.
            }

            return i > 0
                && null_fields_overlap(p[i], q[i])
                && null_place_hops(p, i, n) == null_place_hops(q, i, q.size())
        }
    }

    var k = q.size()
    while k < n && (isa<StructDecl>(p[k]) || null_element_arity(p[k]) == TUPLE_MAX_ARITY) {
        ++k // a new list leaves what the pointers in it pointed at.
    }

    if assign
        && flat
        && !null_shared_with_caller(q[0])
        && !null_place_hops(q, 0, q.size())
        && null_place_hops(p, k, n) {
        var h = n // the first step in what the last pointer leads to.
        while p[h - 1] != p[0] {
            --h
        }

        var apart = h < n && null_element_arity(p[h]) == 0 && !null_union_member(p[h])
        for var i: usize = 0; i < q.size() && apart; ++i {
            apart = q[i] != p[h] // else that may hold `q`.
        }

        for var i = h; i < n && apart; ++i {
            var *f? = dyn_cast<FieldDecl>(p[i])
            if f != &null
                && f->type_ != &null
                && isa_and_present<RecordType>(canon_unqual(unwrap!(f->type_)->canonical)) {
                return false
            }
        }
    }

    return !(assign && k < n && null_place_hops(p, k, k + 1))
}

/// `env` holds `f`'s binder changed: `f` takes that fact.
pub fn null_env_ended(env: *NullEnv, f: *NullFact) -> bool {
    var i = if (env->dead) => (-1 as i64) else => null_env_find_same(env, f)
    if i < 0 || env->facts[i as usize].state != Nullness::Maybe {
        return false
    }

    *f = env->facts[i as usize]
    return true
}

/// The binder of `f`, a changed one's fact, is changed in `env` too.
pub fn null_env_end(env: *NullEnv, f: *NullFact) {
    var i = if (env->dead) => (-1 as i64) else => null_env_find_same(env, f)
    if i >= 0 {
        env->facts[i as usize] = *f
    }
}

/// The env at a merge of `a` and `b`. A dead side contributes nothing. A
/// place proven on one side only is Maybe after; a Maybe keeps its note. A
/// binder one side alone knows is out of scope. What a guard wrote in a place
/// reached through a pointer counts only when both sides wrote it.
/// Both sides hold what they share in one order, so each search starts after
/// the last hit: from the front, n tests in a row cost n^3.
pub fn null_env_join(a: *NullEnv, b: *NullEnv) -> NullEnv {
    if a->dead {
        return (*b).copy()
    }

    if b->dead {
        return (*a).copy()
    }

    var out         = NullEnv{}
    var next: usize = 0
    for var i: usize = 0; i < a->facts.size(); ++i {
        var fa = a->facts[i]
        var j  = null_env_find_same(b, &fa, next)
        if j < 0 {
            if fa.state == Nullness::Maybe && !null_fact_binds(&fa) {
                out.facts.push(fa)
            }

            continue
        }

        next = (j as usize) + 1

        var fb = b->facts[j as usize]
        if fa.via && fa.state != fb.state && null_fact_marks(&fa) {
            out.facts.push(
                if (fa.state == Nullness::NonNull) => (fa) else => fb,
            )

            continue
        }

        var st = null_join_state(fa.state, fb.state)
        if st == fa.state {
            if !null_kept_eq(const &fa.to, const &fb.to) {
                fa.to.truncate(0)
            }

            out.facts.push(fa)
            continue
        }

        // NonNull against Null, or one side Maybe: Maybe, noted by whichever
        // side says why.
        if fb.state == Nullness::Maybe {
            out.facts.push(fb)
            continue
        }

        var m = fa
        m.state = Nullness::Maybe
        m.why   = NullWhy::None
        out.facts.push(m)
    }

    next = 0
    for var i: usize = 0; i < b->facts.size(); ++i {
        if b->facts[i].state != Nullness::Maybe || null_fact_binds(&b->facts[i]) {
            continue
        }

        var fb = b->facts[i]
        var j  = null_env_find_same(a, &fb, next)
        if j >= 0 {
            next = (j as usize) + 1
            continue
        }

        out.facts.push(fb)
    }

    return out
}

/// The decl at the root of the storage `e` names, through parentheses,
/// `.` / `->` chains and subscripts; null when `e` names none (a call, a
/// dereference). Used only for the conservative "this root may be written
/// somewhere" scans.
pub fn null_root_decl(e: *Expr?) -> *Decl? {
    var *x? = null_flow_strip_parens(e)
    while x != &null {
        if isa<NamedIdentExpr>(x) {
            return cast<NamedIdentExpr>(x)->resolved_decl
        }

        if isa<ChainExpr>(x) {
            x = null_flow_strip_parens(cast<ChainExpr>(x)->base)
            continue
        }

        if isa<Expressions::SubscriptExpr>(x) {
            x = null_flow_strip_parens(
                cast<Expressions::SubscriptExpr>(x)->base,
            )

            continue
        }

        return &null
    }

    return &null
}

/// `x ?? y`, the built-in one.
pub fn null_is_coalesce(x: *Expr) -> bool {
    if !isa<Expressions::BinaryOperatorExpr>(x) {
        return false
    }

    var *b = cast<Expressions::BinaryOperatorExpr>(x)
    return b->resolved_op == &null && b->op_token.kind == TokenKind::OpQuestionQuestion
}

/// The step that makes `x` no place a null check follows, as an SC265E names
/// it: a subscript, or a dereference that is not a pointer capture's. Empty
/// for anything else.
pub fn null_unplaced_step(x: *Expr) -> string {
    if isa<Expressions::SubscriptExpr>(x) {
        return "a subscript"
    }

    if isa<Expressions::UnaryOperatorExpr>(x) {
        var *u = cast<Expressions::UnaryOperatorExpr>(x)
        if u->is_prefix() && u->op_token.kind == TokenKind::OpStar && null_place_of(x).size() == 0 {
            return "a dereference"
        }
    }

    return ""
}

/// The place `e` names, or an empty one: a local, parameter or global
/// (VariableDecl / ParamDecl), or `*x` where `x` is a closure's pointer
/// capture of one (3.7: the dereference is the variable, so its place is
/// the variable's decl; the name `x` itself is the pointer, no place),
/// then any number of `.` steps naming instance fields. Syntactic over
/// bound steps; an unbound step (one the typer has not reached yet) ends
/// it, and so does a capture the typer has not marked yet (capture_ptr).
pub fn null_place_of(e: *Expr?) -> [*Decl] {
    var out: [*Decl]
    var *x?          = null_flow_strip_parens(e)
    if x == &null {
        return out
    }

    if isa<NamedIdentExpr>(x) {
        var *n = cast<NamedIdentExpr>(x)
        if n->capture_ptr {
            return out
        }

        var *d? = n->resolved_decl
        if d != &null && (isa<VariableDecl>(d) || isa<ParamDecl>(d)) {
            out.push(d)
        }

        return out
    }

    if isa<Expressions::UnaryOperatorExpr>(x) {
        var *u = cast<Expressions::UnaryOperatorExpr>(x)
        if !u->is_prefix() || u->op_token.kind != TokenKind::OpStar || u->resolved_op != &null {
            return out
        }

        var *o? = null_flow_strip_parens(u->operand)
        if o == &null || !isa<NamedIdentExpr>(o) {
            return out
        }

        var *on = cast<NamedIdentExpr>(o)
        if !on->capture_ptr {
            return out
        }

        var *d? = on->resolved_decl
        if d != &null && (isa<VariableDecl>(d) || isa<ParamDecl>(d)) {
            out.push(d)
        }

        return out
    }

    if !isa<ChainExpr>(x) {
        return out
    }

    var *c = cast<ChainExpr>(x)
    if c->steps.size() == 0 {
        return out
    }

    return null_chain_place(c, c->steps.size() - 1) // every step
}

/// The place `p` is an atomic, whose next read may give another value. Its T
/// is a scalar, so no step of a place goes on from one: the last decl decides.
pub fn null_place_atomic(const p: [*Decl]) -> bool {
    return p.size() > 0 && canon_has_atomic(null_scan_decl_type(p[p.size() - 1]))
}

/// The place `c.base` + steps 0..=`upto` names, or an empty one.
/// `through_safe`: a `?.` step counts as `.`, for a safe call's arguments,
/// which run only once every `?.` prefix held a value (`a?.b?.f(a.b.d)`).
pub fn null_chain_place(c: *ChainExpr, upto: usize, through_safe: bool = false) -> [*Decl] {
    var out: [*Decl]
    if c->base == &null || upto >= c->steps.size() {
        return out
    }

    var root = null_place_of(c->base)
    if root.size() == 0 {
        return out
    }

    for var i: usize = 0; i <= upto; ++i {
        var *st = c->steps.get(i)
        if is_null_addr(st)
            || (st->access_kind != ChainExpr::AccessKind::Dot
                && !(through_safe && st->access_kind == ChainExpr::AccessKind::QuestionDot))
            || st->is_operator()
            || st->is_tuple_index() {
            return []
        }

        var *d? = st->resolved_decl
        if d == &null || (!isa<FieldDecl>(d)) || cast<FieldDecl>(d)->is_static() {
            return []
        }

        root.push(d)
    }

    return root
}

/// The place `e` names as far as a binder's fact follows one: past the point
/// where null_place_of gives up. A step through a pointer is the first decl
/// once more (`p->f` is `p`, `p`, `f`), `t.0` is a field of the tuple's
/// record, `xs[0]` of a list has a decl too (null_list_element), and any other
/// element, or a step that is no field, is all of what holds it. Empty where
/// `e` starts at no variable.
pub fn null_loose_place(tu: *TypeUtil, e: *Expr?) -> [*Decl] {
    var out = null_place_of(e)
    var *x? = null_flow_strip_parens(e)
    if out.size() > 0 || x == &null {
        return out
    }

    if isa<NamedIdentExpr>(x) { // a closure's pointer capture.
        var *d? = cast<NamedIdentExpr>(x)->resolved_decl
        if d != &null && (isa<VariableDecl>(d) || isa<ParamDecl>(d)) {
            out.push(d)
        }

        return out
    }

    if isa<Expressions::SubscriptExpr>(x) {
        var *s = cast<Expressions::SubscriptExpr>(x)
        out = null_loose_place(tu, s->base)
        var *d? = null_list_element(tu, s)
        if out.size() > 0 && d != &null {
            out.push(unwrap!(d))
        }

        return out
    }

    if isa<Expressions::UnwrapExpr>(x) {
        return null_loose_place(tu, cast<Expressions::UnwrapExpr>(x)->operand)
    }

    if isa<Expressions::UnaryOperatorExpr>(x) {
        var *u = cast<Expressions::UnaryOperatorExpr>(x)
        if u->is_prefix() && u->op_token.kind == TokenKind::OpStar && u->resolved_op == &null {
            return null_loose_pointee(tu, u->operand)
        }

        return out
    }

    if isa<ChainExpr>(x) {
        var *c = cast<ChainExpr>(x)
        return null_loose_chain(tu, c, c->steps.size())
    }

    return out
}

/// null_loose_place of what the pointer `p` points at.
pub fn null_loose_pointee(tu: *TypeUtil, p: *Expr?) -> [*Decl] {
    var out = null_loose_place(tu, p)
    if out.size() > 0 {
        out.push(out[0])
    }

    return out
}

/// One of the steps of `p` (null_loose_place) is an element, which no null fact
/// is filed under.
pub fn null_in_element(const p: [*Decl]) -> bool {
    for var i: usize = 1; i < p.size(); ++i {
        if isa<StructDecl>(p[i]) || null_element_arity(p[i]) > 0 {
            return true
        }
    }

    return false
}

/// The instance field that the typed `.` step `st` names in what it is taken
/// on, else null: a `->`, an operator, a member found through a conversion.
pub fn null_step_field(st: *ChainExpr::Step) -> *Decl? {
    var *d? = st->resolved_decl
    if st->access_kind != ChainExpr::AccessKind::Dot
        || st->is_operator()
        || st->hop_conv != &null
        || d == &null
        || !isa<FieldDecl>(d)
        || cast<FieldDecl>(d)->is_static() {
        return &null
    }

    return d
}

/// The place `e` names, as null_place_of, and in an element of a list or a
/// tuple too (null_loose_place). Empty where it is not that alone: behind a
/// pointer, in an element of a map.
pub fn null_held_place(tu: *TypeUtil, e: *Expr?) -> [*Decl] {
    var *x? = null_flow_strip_parens(e)
    while x != &null && null_place_of(x).size() == 0 {
        if isa<Expressions::SubscriptExpr>(x) {
            var *s = cast<Expressions::SubscriptExpr>(x)
            if null_list_element(tu, s) == &null {
                return []
            }

            x = null_flow_strip_parens(s->base)
            continue
        }

        if !isa<ChainExpr>(x) {
            return []
        }

        var *c = cast<ChainExpr>(x)
        for var i: usize = 0; i < c->steps.size(); ++i {
            if null_step_field(c->steps.get(i)) == &null {
                return []
            }
        }

        x = null_flow_strip_parens(c->base)
    }

    return null_loose_place(tu, e)
}

/// null_loose_place of the base of `c` and its first `n` steps.
pub fn null_loose_chain(tu: *TypeUtil, c: *ChainExpr, n: usize) -> [*Decl] {
    var out = null_loose_place(tu, c->base)
    for var i: usize = 0; i < n && out.size() > 0; ++i {
        var *st = c->steps.get(i)
        if st->access_kind == ChainExpr::AccessKind::Arrow {
            var *b? = null_flow_strip_parens(c->base)
            // a pointer capture `x`: `*x` is the place of its decl.
            if !(i == 0
                && b != &null
                && isa<NamedIdentExpr>(b)
                && cast<NamedIdentExpr>(b)->capture_ptr) {
                out.push(out[0])
            }
        }

        if st->is_operator() {
            return out
        }

        var *d? = st->resolved_decl // of `t.0` the field of the tuple's record.
        if d == &null || !isa<FieldDecl>(d) || cast<FieldDecl>(d)->is_static() {
            return out
        }

        out.push(unwrap!(d))
    }

    return out
}

/// null_loose_place of what the last step of the callee `c` is called on.
pub fn null_loose_receiver(tu: *TypeUtil, c: *ChainExpr) -> [*Decl] {
    var k   = c->steps.size() - 1
    var out = null_loose_chain(tu, c, k)
    if out.size() > 0 && c->steps.get(k)->access_kind == ChainExpr::AccessKind::Arrow {
        out.push(out[0])
    }

    return out
}

/// The fields `e` names behind the pointer it is reached through: `f` and `g`
/// of `p->f.g`. None behind a second pointer, which may lead anywhere.
pub fn null_fields_behind(tu: *TypeUtil, e: *Expr?) -> [*Decl] {
    var loose         = null_loose_place(tu, e)
    var out:  [*Decl]
    for var i: usize = 1; i < loose.size(); ++i {
        if (loose[i] == loose[0]) != (i == 1) {
            return []
        }

        if i > 1 {
            out.push(loose[i])
        }
    }

    return out
}

/// How many patterns that take a value apart lie one in the other in `p`.
/// Read before `p` is typed; one of an enum's variants (`.V(..)`) is a leaf.
pub fn null_pattern_depth(p: *AstPattern?) -> usize {
    if p == &null {
        return 0
    }

    var subs        = create_empty_frozen_list<*AstPattern>()
    var step: usize = 1
    if isa<AlternationPattern>(p) {
        subs = cast<AlternationPattern>(p)->alternatives
        step = 0
    } else if isa<TupleDestructurePattern>(p) {
        subs = cast<TupleDestructurePattern>(p)->elements
    } else if isa<ConstructorPattern>(p) && !cast<ConstructorPattern>(p)->is_dotted {
        subs = cast<ConstructorPattern>(p)->subpatterns
    }

    var deep: usize = 0
    for var i: usize = 0; i < subs.size(); ++i {
        var one = null_pattern_depth(subs[i]) + step
        if one > deep {
            deep = one
        }
    }

    return deep
}

/// The place of the fields `fields` of `place`.
pub fn null_place_in(const place: [*Decl], const fields: [*Decl]) -> [*Decl] {
    var out = place.copy()
    for var i: usize = 0; i < fields.size(); ++i {
        out.push(fields[i])
    }

    return out
}

/// `t` is a `*const T`: nothing is written through it.
pub fn null_points_const(t: *Type?) -> bool {
    var *c? = null_flow_through_nullable(t)
    return c != &null && isa<PointerType>(c) && canon_has_const(cast<PointerType>(c)->pointee)
}

/// Nothing writes `place`: its root is const, and no pointer leads out of it.
pub fn null_fixed_place(const place: [*Decl]) -> bool {
    if place.size() == 0 {
        return false
    }

    for var i: usize = 1; i < place.size(); ++i {
        if place[i] == place[0] {
            return false
        }
    }

    var *v? = dyn_cast<VariableDecl>(place[0])
    var *p? = dyn_cast<ParamDecl>(place[0])
    return v != &null && v->is_const() || p != &null && p->is_const
}

/// `into` with every place of `from` it does not hold yet.
pub fn null_places_union(into: *[[*Decl]], from: *[[*Decl]]) {
    for var i: usize = 0; i < from->size(); ++i {
        var dup = false
        for var j: usize = 0; j < into->size(); ++j {
            if null_place_eq(&(*into)[j], &(*from)[i]) {
                dup = true
                break
            }
        }

        if !dup {
            into->push((*from)[i].copy())
        }
    }
}

/// The carrier of `d` in `list`, or -1.
pub fn null_carrier_find(const list: [NullCarrier], d: *Decl?) -> i64 {
    if d == &null {
        return -1
    }

    for var i: usize = 0; i < list.size(); ++i {
        if (list)[i].decl == d {
            return i as i64
        }
    }

    return -1
}

/// `d` is a local or a parameter (not a global or static): a carrier can
/// only be one, since anything else is reachable from any call.
pub fn null_flow_is_local(d: *Decl?) -> bool {
    if d == &null || (!isa<VariableDecl>(d)) && !isa<ParamDecl>(d) {
        return false
    }

    return !null_flow_is_global(d)
}

/// The places a closure `c` can write when it is called: what it captures
/// by non-const pointer (named, or every outer local it names under `|*|`)
/// and what each carrier it captures by copy carries (`carriers`).
pub fn null_closure_places(c: *Expressions::ClosureExpr?, carriers: *[NullCarrier]) -> [[*Decl]] {
    var out: [[*Decl]]
    if c == &null {
        return out
    }

    var all_ptr   = false
    var all_const = false
    var named     = false
    for var i: usize = 0; i < c->captures.size(); ++i {
        var *cap = c->captures.get(i)
        if cap->name == &null {
            if cap->by_ptr {
                all_ptr   = true
                all_const = cap->is_const
            }

            continue
        }

        named = true
        var *d? = unwrap!(cap->name)->resolved_decl
        if !null_flow_is_local(d) {
            continue
        }

        if cap->by_ptr {
            if cap->is_const {
                continue
            }

            var p: [*Decl]
            p.push(unwrap!(d))
            var one: [[*Decl]]
            one.push(p)
            null_places_union(&out, &one)
            continue
        }

        var k = null_carrier_find(*carriers, d)
        if k >= 0 {
            null_places_union(&out, &(*carriers)[k as usize].places)
        }
    }

    // `|*|`, or no list at all (every name used is captured by copy): the
    // closure's free locals.
    if all_ptr || !named && !c->explicit_no_capture {
        var fv = FreeVarScan()
        if c->body_block != &null {
            fv.run(c->body_block)
        }

        if c->body_expr != &null {
            fv.dispatch_expr(c->body_expr)
        }

        for var i: usize = 0; i < fv.free.size(); ++i {
            var *d = fv.free[i]
            if !null_flow_is_local(d) {
                continue
            }

            if all_ptr {
                if all_const {
                    continue
                }

                var p: [*Decl]
                p.push(d)
                var one: [[*Decl]]
                one.push(p)
                null_places_union(&out, &one)
                continue
            }

            var k = null_carrier_find(*carriers, d)
            if k >= 0 {
                null_places_union(&out, &(*carriers)[k as usize].places)
            }
        }
    }

    return out
}

/// # The loop pre-scan (3.5)

/// What the paths through a loop body may have done to one place, as bits:
/// left it alone, written a value proven non-null, or something else (a
/// `null`, a value that may be null, a write the analysis cannot see).
pub
const NULL_SCAN_KEPT: u8 = 1
pub
const NULL_SCAN_VALUE: u8 = 2
pub
const NULL_SCAN_LOST: u8 = 4
/// It was changed in place (`p += 1`): as null as it was, but a pointer there
/// points elsewhere.
pub
const NULL_SCAN_MOVED: u8 = 8

/// One path's effect on each candidate place, by index; `at` is where the
/// candidate was last lost on it. A dead path (it returned, broke out, or
/// went back to an outer loop) reaches no back edge.
pub struct NullScanState {
    var flags: [u8]
    var at:    [SourceRange]
    var dead:  bool          = false
}

extend NullScanState impl Copyable {
    pub fn copy(const self) -> NullScanState {
        return NullScanState { flags: self.flags.copy(), at: self.at.copy(), dead: self.dead }
    }
}

/// A loop the scan is inside: the scanned loop itself first, then each
/// nested one, with the paths that leave it by `break` and go back to its
/// head by `continue`.
pub struct NullScanLoop {
    var label:  string          = ""
    var breaks: [NullScanState]
    var conts:  [NullScanState]
}

extend NullScanLoop impl Copyable {
    pub fn copy(const self) -> NullScanLoop {
        return NullScanLoop {
            label:  self.label.copy(),
            breaks: self.breaks.copy(),
            conts:  self.conts.copy(),
        }
    }
}

/// A proven fact in state `state` survives a scan that left its place
/// with flags `fl`: NonNull survives what may only keep it or give it a
/// proven value; Null survives only being left alone.
pub fn null_scan_kept(state: Nullness, fl: u8) -> bool {
    if state == Nullness::Null {
        return (fl & (NULL_SCAN_VALUE | NULL_SCAN_LOST)) == 0
    }

    return (fl & NULL_SCAN_LOST) == 0
}

/// The merge of two paths: each place may have had what either did to it.
pub fn null_scan_join(a: *NullScanState, b: *NullScanState) -> NullScanState {
    if a->dead {
        return (*b).copy()
    }

    if b->dead {
        return (*a).copy()
    }

    var out = (*a).copy()
    null_scan_pad(&out, b->flags.size())
    for var i: usize = 0; i < b->flags.size(); ++i {
        var lost_a = (out.flags[i] & NULL_SCAN_LOST) != 0
        out.flags[i] = out.flags[i] | b->flags[i]
        if !lost_a && (b->flags[i] & NULL_SCAN_LOST) != 0 {
            out.at[i] = b->at[i]
        }
    }

    // a slot only `a` has was not declared yet on `b`'s path
    for var i = b->flags.size(); i < out.flags.size(); ++i {
        out.flags[i] = out.flags[i] | NULL_SCAN_KEPT
    }

    return out
}

/// Grow `s` to `n` places. A loop-local's slot is added when the scan
/// reaches its declaration, so a state saved before that is shorter; the
/// local was not declared on that path, which leaves it alone.
pub fn null_scan_pad(s: *NullScanState, n: usize) {
    while s->flags.size() < n {
        s->flags.push(NULL_SCAN_KEPT)
        s->at.push(SourceRange())
    }
}

/// `t` is a builtin scalar (through a nullable): an operator on it is the
/// builtin one, whose result is never null.
pub fn null_scan_is_scalar(t: *Type?) -> bool {
    if t == &null {
        return false
    }

    var *c? = null_flow_through_nullable(t)
    return c != &null && isa<BuiltinType>(c)
}

/// The declared type of the decl `d` names, if it is known yet.
pub fn null_scan_decl_type(d: *Decl?) -> *Type? {
    if d == &null {
        return &null
    }

    if isa<VariableDecl>(d) {
        var *v = cast<VariableDecl>(d)
        return if (v->type_ != &null) => (unwrap!(v->type_)->canonical) else => &null
    }

    if isa<ParamDecl>(d) {
        var *p = cast<ParamDecl>(d)
        return if (p->type_ != &null) => (unwrap!(p->type_)->canonical) else => &null
    }

    if isa<FieldDecl>(d) {
        var *f = cast<FieldDecl>(d)
        return if (f->type_ != &null) => (unwrap!(f->type_)->canonical) else => &null
    }

    return &null
}

/// `f` is known to return no nullable: a declared, non-dependent,
/// non-nullable return type (a block body with none returns nothing).
pub fn null_scan_returns_value(d: *Decl?) -> bool {
    if d == &null || !isa<FunctionDecl>(d) {
        return false
    }

    var *f = cast<FunctionDecl>(d)
    if f->return_type == &null {
        return f->body_kind != FnBodyKind::Expr
    }

    var *t? = unwrap!(f->return_type)->canonical
    if t == &null || t->is_dependent() {
        return false
    }

    return !null_flow_type_is_nullable(t)
}

/// Every decl `cell` holds returns no nullable.
pub fn null_scan_cell_returns_value(cell: *OverloadCell?) -> bool {
    if cell == &null || cell->size() == 0 {
        return false
    }

    for var i: usize = 0; i < cell->size(); ++i {
        if !null_scan_returns_value(cell->get(i)) {
            return false
        }
    }

    return true
}

/// The parameter of `f` its argument `i` goes to, by position (`recv`:
/// called through a receiver, so a method's `self` is no argument): the pack
/// for one in its run, null for one past the last.
pub fn null_param_at(f: *FunctionDecl, i: usize, recv: bool) -> *ParamDecl? {
    var k = if (recv && f->is_method()) => (i + 1) else => i
    if k < f->params.size() && !is_null_addr(f->params[k]) && !f->params[k]->is_pack {
        return f->params[k]
    }

    return decl_pack_param(f)
}

/// A call of `d` may write its argument `i` (param_may_write), or, with
/// `named`, one given by name, whichever parameter that is. True for a `d`
/// that says nothing about it (a record: any of its constructors).
pub fn null_call_writes(d: *Decl?, i: usize, named: bool, recv: bool) -> bool {
    if d == &null {
        return true
    }

    if !isa<FunctionDecl>(d) {
        var *t? = canon_unqual(null_scan_decl_type(d))
        if t == &null || !isa<FunctionPointerType>(t) {
            return true
        }

        var *fp = cast<FunctionPointerType>(t)
        for var k: usize = 0; k < fp->params.size(); ++k {
            if k < fp->modes.size() && fp->modes[k] == ParamMode::Inout
                || is_mutable_lref(fp->params[k]) {
                return true
            }
        }

        return false
    }

    var *f = cast<FunctionDecl>(d)
    if !named {
        return param_may_write(f, null_param_at(f, i, recv))
    }

    for var k: usize = 0; k < f->params.size(); ++k {
        var *p = f->params[k]
        if !is_null_addr(p) && !p->is_self && param_may_write(f, p) {
            return true
        }
    }

    return false
}

/// A call of `d` may write argument `i` of `args` (null_call_writes). One
/// behind an expansion is given to the parameter arg_place finds; where only
/// the instance knows, to any that no argument ahead of the expansion fills
pub fn null_arg_writes(d:     *Decl?,
                       args:  FrozenList<*Expr>,
                       i:     usize,
                       named: bool,
                       recv:  bool) -> bool {
    var *f? = dyn_cast_if_present<FunctionDecl>(d)
    if named || f == &null || !past_expansion(args, i) {
        return null_call_writes(d, i, named, recv)
    }

    var view: [*ParamDecl]
    for var k: usize = 0; k < f->params.size(); ++k {
        if !(recv && f->is_method() && f->params[k]->is_self) {
            view.push(f->params[k])
        }
    }

    var at = arg_place(args, i, unwrap!(f), view)
    if at < view.size() {
        return param_may_write(f, view[at])
    }

    for var k: usize = 0; k < view.size(); ++k {
        var filled = k < args.size()
            && !past_expansion(args, k + 1)
            && arg_place(args, k, unwrap!(f), view) == k
        if !filled && !view[k]->is_self && param_may_write(f, view[k]) {
            return true
        }
    }

    return false
}

/// `d`, the root of a place, is storage the caller of the function shares:
/// it may write it while the function is suspended.
pub fn null_shared_with_caller(d: *Decl?) -> bool {
    if d == &null || !isa<ParamDecl>(d) {
        return false
    }

    var *p = cast<ParamDecl>(d)
    return p->is_self || p->mode == ParamMode::Inout
}

/// `d` is a member an `extend T?` declares: its `self` is the nullable, so
/// a `self` it may write may become null.
pub fn null_self_is_nullable(d: *Decl?) -> bool {
    var *x? = decl_extension_of(d)
    return x != &null
        && x->target != &null
        && null_flow_type_is_nullable(unwrap!(x->target)->canonical)
}

/// `d` is a method taking a `const self`.
pub fn null_scan_const_method(d: *Decl?) -> bool {
    if d == &null || !isa<FunctionDecl>(d) {
        return false
    }

    var *f = cast<FunctionDecl>(d)
    if !f->is_method() {
        return false
    }

    return f->is_const() || f->params[0]->is_const
}

/// `e`, an operand, is known to be a builtin scalar: a numeric, `bool` or
/// character literal, or a place declared as one (or as one's nullable).
pub fn null_scan_scalar_operand(e: *Expr) -> bool {
    var *x? = null_flow_strip_parens(e)
    if x == &null {
        return false
    }

    if isa<IntegerLiteralExpr>(x)
        || isa<FloatingLiteralExpr>(x)
        || isa<BooleanLiteralExpr>(x)
        || isa<CharacterLiteralExpr>(x) {
        return true
    }

    var p = null_place_of(x)
    if p.size() == 0 {
        return false
    }

    return null_scan_is_scalar(null_scan_decl_type(p[p.size() - 1]))
}

/// Read before typing, `rhs` is known to be no null (Compiler/Spec/Nullables.md#definitions-and-conditions's
/// rows, on what the syntax and the declarations already say): a literal,
/// `&e`, an initializer, a call to a function declared to return a `T`, a
/// constructor, a place declared `T`, a builtin operator on scalars, a cast
/// to a `T`, an if-expression whose every arm is one, and, with `scan`, a
/// local of the loop being scanned that holds such a value on this path
/// (NullLoopScan::local_value). Anything else may be null (false): sound,
/// not complete.
pub fn null_scan_rhs_value(rhs: *Expr, scan: *NullLoopScan? = null) -> bool {
    var *x? = null_flow_strip_parens(rhs)
    if x == &null {
        return false
    }

    if isa<NullLiteralExpr>(x) {
        return false
    }

    if isa<IntegerLiteralExpr>(x)
        || isa<FloatingLiteralExpr>(x)
        || isa<BooleanLiteralExpr>(x)
        || isa<CharacterLiteralExpr>(x)
        || isa<StringLiteralExpr>(x) {
        return true
    }

    if isa<Expressions::NamedInitializerExpr>(x)
        || isa<Expressions::AnonInitializerExpr>(x)
        || isa<Expressions::ListLiteralExpr>(x)
        || isa<Expressions::TupleLiteralExpr>(x)
        || isa<Expressions::SetLiteralExpr>(x)
        || isa<Expressions::MapLiteralExpr>(x) {
        return true
    }

    if isa<Expressions::UnaryOperatorExpr>(x) {
        var *u = cast<Expressions::UnaryOperatorExpr>(x)
        var k  = u->op_token.kind
        if u->is_prefix() && k == TokenKind::OpAmp {
            return true
        }

        if u->is_prefix()
            && (k == TokenKind::OpMinus
                || k == TokenKind::OpExclaim
                || k == TokenKind::KwNot
                || k == TokenKind::OpTilde) {
            return null_scan_scalar_operand(u->operand)
        }

        if u->is_postfix() && k == TokenKind::OpQuestion { // the null test is a bool.
            return true
        }

        return false
    }

    if isa<Expressions::BinaryOperatorExpr>(x) {
        var *b = cast<Expressions::BinaryOperatorExpr>(x)
        var k  = b->op_token.kind
        // `x ?? y` is non-null exactly when its fallback is (Compiler/Spec/Nullables.md#coalesce).
        if k == TokenKind::OpQuestionQuestion {
            return null_scan_rhs_value(b->rhs, scan)
        }

        if null_literal_of(b->lhs) != &null || null_literal_of(b->rhs) != &null { // `x == null`: a bool.
            return true
        }

        return null_scan_scalar_operand(b->lhs) && null_scan_scalar_operand(b->rhs)
    }

    if isa<Expressions::UnwrapExpr>(x) { // `unwrap!(e)`: a value, or the program ended.
        return true
    }

    if isa<Expressions::TypeCastExpr>(x) {
        var *tc = cast<Expressions::TypeCastExpr>(x)
        if is_null_addr(tc->target) || tc->target->canonical == &null {
            return false
        }

        return !null_flow_type_is_nullable(tc->target->canonical)
    }

    if isa<Expressions::IfExpr>(x) {
        var *ie = cast<Expressions::IfExpr>(x)
        if !null_scan_rhs_value(ie->then_expr, scan) {
            return false
        }

        for var i: usize = 0; i < ie->else_ifs.size(); ++i {
            if !null_scan_rhs_value(ie->else_ifs.get(i)->body, scan) {
                return false
            }
        }

        return null_scan_rhs_value(ie->else_expr, scan)
    }

    if isa<Expressions::CallExpr>(x) {
        var *callee? = null_flow_strip_parens(
            cast<Expressions::CallExpr>(x)->callee,
        )

        if callee == &null {
            return false
        }

        if isa<NamedIdentExpr>(callee) {
            var *id = cast<NamedIdentExpr>(callee)
            if id->resolved_decl != &null {
                var *d? = id->resolved_decl
                if isa_and_present<FunctionDecl>(d) {
                    return null_scan_returns_value(d)
                }

                // A record's name called is its constructor.
                return isa_and_present<StructDecl>(d) || isa_and_present<ClassDecl>(d)
            }

            return null_scan_cell_returns_value(id->candidate_cell)
        }

        if isa<ChainExpr>(callee) {
            var *c = cast<ChainExpr>(callee)
            if c->steps.size() == 0 {
                return false
            }

            // `a?.get()` is null when `a` is, whatever `get` returns (2.5).
            if c->has_optional_chaining() {
                return false
            }

            var *st = c->steps.get(c->steps.size() - 1)
            if st->resolved_decl != &null {
                var *d? = st->resolved_decl
                if isa_and_present<FunctionDecl>(d) {
                    return null_scan_returns_value(d)
                }

                return isa_and_present<StructDecl>(d) || isa_and_present<ClassDecl>(d)
            }

            return null_scan_cell_returns_value(st->candidate_cell)
        }

        return false
    }

    var p = null_place_of(x)
    if p.size() == 1 && scan != &null && scan->local_value(p[0]) {
        return true
    }

    if p.size() > 0 {
        var *t? = null_scan_decl_type(p[p.size() - 1])
        return t != &null && !t->is_dependent() && !null_flow_type_is_nullable(t)
    }

    return false
}

/// `e` is a bare `&x`, the shape of the `@inout` marker: its operand.
pub fn mode_marker_like(e: *Expr?) -> *Expr? {
    if e == &null || !isa<Expressions::UnaryOperatorExpr>(e) {
        return &null
    }

    var *u = cast<Expressions::UnaryOperatorExpr>(e)
    if !u->is_prefix() || u->op_token.kind != TokenKind::OpAmp {
        return &null
    }

    return u->operand
}

/// The function `d` takes its argument `i` `@inout` (`recv` as null_param_at).
pub fn null_scan_inout_at(d: *Decl?, i: usize, recv: bool) -> bool {
    if d == &null || !isa<FunctionDecl>(d) {
        return false
    }

    var *p? = null_param_at(cast<FunctionDecl>(d), i, recv)
    return p != &null && !p->is_pack && p->mode == ParamMode::Inout
}

/// The function `d` takes its argument `i` as a `*const T`.
pub fn null_scan_const_at(d: *Decl?, i: usize, recv: bool) -> bool {
    return d != &null
        && isa<FunctionDecl>(d)
        && null_points_const(
            null_scan_decl_type(null_param_at(cast<FunctionDecl>(d), i, recv)),
        )
}

/// The key of the root `d` in NullLoopScan::touched: 0 for no one root.
pub fn null_touch_key(part: u64, d: *Decl?) -> u64 {
    return part ^ (if (d != &null) => (unwrap!(d) as usize as u64) else => 0)
}

/// With no more proven places than this, following them all costs less than
/// first asking which ones a part may write (NullnessFlow::_written).
eval NULL_WRITTEN_MIN: usize = 8

/// The loop pre-scan (3.5): what one pass through a loop body may have
/// done to each place proven at its head (`cands`) by the time it gets
/// back there, path by path. The typer walks the body once, from the
/// head's state, so that state must already hold on every back edge: a
/// candidate the body may leave anything but what it found (or, for a
/// NonNull one, a value proven non-null) is Maybe at the head.
///
/// The scan runs before the body is typed, so it reads only the syntax
/// and what is already known (bound names, declared types), and errs
/// toward "lost". It must lose at least what the typer itself weakens
/// there: an assignment of anything not known non-null (null_scan_rhs_
/// value), `&e` (an `@inout` marker or a pointer kept), a place passed to
/// a call that may take it `@inout` unmarked, a method or user operator
/// on a place that may take it as mutable `self` (the paths under it),
/// and anything in an if-expression, a `&&` / `||` right side, a `catch`
/// or `finally`, where the order is not followed (a `finally` body runs
/// after every later write, so its losses also hold at the end). Calls'
/// effect on globals
/// and on escaped places is the caller's (it weakens those always). It
/// does not look into closures: their bodies do not run where they are
/// written, and a by-pointer capture is followed elsewhere.
pub class NullLoopScan derives RecursiveASTVisitor<NullLoopScan> {
    pub var sc:    *SemaContext   = unset_ptr<SemaContext>()
    pub var cands: [[*Decl]]
    pub var st:    NullScanState
    pub var loops: [NullScanLoop]
    /// > 0: inside a part whose order is not followed; an effect adds to
    /// what a place may have instead of replacing it.
    pub var taint: u32 = 0
    /// What a type declares by a name, for a step or an operator the typer
    /// has not reached yet.
    pub var ml: *MemberLookup? = null
    /// A `yield` of the scanned body hands over a nullable, so its caller
    /// may make the place yielded null.
    pub var yields_null: bool = false
    /// What the `for` being scanned iterates: a generator made there ends
    /// with the loop, and one made elsewhere keeps what it was given.
    priv var _iterable: *Expr? = null
    /// A place whose value the code around it uses as it is (_scan_used).
    priv var _as_is: *Expr? = null
    /// The carriers live at the loop's head (3.7), and those the body makes.
    pub var carriers: [NullCarrier]
    /// Per candidate: a pointer to it may outlive this pass (an `&` not
    /// known to be the `@inout` marker, a by-pointer capture, a carrier
    /// passed on): on a later pass any call before that point may write
    /// it, so it is lost at the head whatever the paths say.
    pub var sticky:    [u8]
    pub var sticky_at: [SourceRange]
    /// collect: every effect also lands here, whatever path or order (a
    /// `catch` arm may start after any of them).
    pub var collect: bool          = false
    pub var all:     NullScanState
    /// A label waiting for the loop statement it labels.
    pub var pending: string = ""
    /// > 0: inside a `finally` body. It runs when its block is left, after
    /// every later write on the way, so what it loses stays lost (sticky).
    pub var in_finally: u32 = 0
    /// exits: per candidate, the first exit of the scanned part (a
    /// `return`, a `panic`, a `break` / `continue` out of it) that a path
    /// reaches with the candidate lost; invalid when none does.
    pub var exits:   bool          = false
    pub var exit_at: [SourceRange]
    /// Set for a scan that follows no place and only files here, under
    /// `part` (null_touch_key), the root of each place the part may write
    /// and the last statement of the part that may.
    pub var  touched: *llvm::DenseMap<u64, u64>? = null
    pub var  part:    u64                        = 0
    priv var _now:    u64                        = 0
    /// exits: the candidates lost on some path and noted at no exit yet.
    priv var _unnoted: [usize]
    /// The candidates of one root: the last one by root, and before each the
    /// one it follows (usize::MAX: none).
    priv var _last: llvm::DenseMap<u64, u64>
    priv var _prev: [usize]
    /// The locals the scanned part declares with no type yet or a nullable
    /// one, each followed as one more candidate (`local_cand`) from its
    /// declaration on. `local_depth` is loops.size() there: only a read in
    /// that same loop sees its value, since one pass over a nested loop's
    /// body cannot tell which of its iterations wrote the local. `local_at`
    /// is each one's index in the two lists.
    pub var local_at:    llvm::DenseMap<u64, u64>
    pub var local_cand:  [usize]
    pub var local_depth: [usize]

    fn NullLoopScan(self) { }

    /// The back edge of the loop over `body` (with `update` run after
    /// it), labeled `label`: the join of the end of the body and every
    /// `continue` to it, then the update.
    priv fn _init(self) {
        self.st = NullScanState{}
        for var i: usize = 0; i < self.cands.size(); ++i {
            self.st.flags.push(NULL_SCAN_KEPT)
            self.st.at.push(SourceRange())
            self.sticky.push(0)
            self.sticky_at.push(SourceRange())
            self.exit_at.push(SourceRange())
            self._index(i)
        }

        self.all = self.st.copy()
    }

    /// Files candidate `i`, the newest, under its root.
    priv fn _index(self, i: usize) {
        var before = usize::MAX
        if self.cands[i].size() > 0 {
            var key = self.cands[i][0] as usize as u64
            var it  = self._last.find(key)
            if it != self._last.end() {
                before = it->second as usize
            }

            self._last[key] = i as u64
        }

        self._prev.push(before)
    }

    /// Files a write to the root `d` (null: to any) by the statement the
    /// scan is at.
    priv fn _touch(self, d: *Decl?) {
        var *to = unwrap!(self.touched)
        var key = null_touch_key(self.part, d)
        var it  = to->find(key)
        if it == to->end() || it->second < self._now {
            (*to)[key] = self._now
        }
    }

    /// The candidates at or under the place `q`; every one for an empty `q`.
    priv fn _under(self, q: *[*Decl]) -> [usize] {
        var out: [usize]
        if self.touched != &null {
            var root: *Decl? = null
            if q->size() > 0 {
                root = (*q)[0]
            }

            self._touch(root)
            return out
        }

        if q->size() == 0 {
            for var i: usize = 0; i < self.cands.size(); ++i {
                out.push(i)
            }

            return out
        }

        var it = self._last.find((*q)[0] as usize as u64)
        if it == self._last.end() {
            return out
        }

        for var i = it->second as usize; i != usize::MAX; i = self._prev[i] {
            if null_place_under(self.cands[i], *q) {
                out.push(i)
            }
        }

        return out
    }

    /// What may run after `body` (or `value`) ran any part of the way (a
    /// `catch` arm; a `finally` body, after the rest of its block): every
    /// effect anywhere in it, unordered. `skip` > 0 scans a block `body`
    /// from its statement `skip` on.
    fn run_unordered(self, body: *Stmt?, value: *Expr?, skip: usize = 0) -> NullScanState {
        self._init()
        self.collect = true
        var l = NullScanLoop{}
        self.loops.push(l)
        if body != &null && skip > 0 && body->kind == StmtKind::CompoundStmt {
            var *c = cast<Statements::CompoundStmt>(body)
            for var i = skip; i < c->body.size(); ++i {
                self._now = i as u64
                self.scan_stmt(c->body[i])
            }
        } else if body != &null {
            self.scan_stmt(body)
        }

        self.scan_expr(value)
        self.loops.pop()
        for var i: usize = 0; i < self.cands.size(); ++i {
            if self.sticky[i] == 0 {
                continue
            }

            if (self.all.flags[i] & NULL_SCAN_LOST) == 0 {
                self.all.at[i] = self.sticky_at[i]
            }

            self.all.flags[i] = self.all.flags[i] | NULL_SCAN_LOST
        }

        return self.all.copy()
    }

    fn run(self, body: *Stmt?, update: *Expr?, const label: string) -> NullScanState {
        self._init()
        var l = NullScanLoop{}
        l.label = label.copy()
        self.loops.push(l)
        if body != &null {
            self.scan_stmt(body)
        }

        var back = self.st.copy()
        var *top = &self.loops[self.loops.size() - 1]
        for var i: usize = 0; i < top->conts.size(); ++i {
            back = null_scan_join(&back, &top->conts[i])
        }

        self.loops.pop()
        if update != &null {
            self.st = back
            self.scan_expr(update)
            back = self.st.copy()
        }

        if !back.dead {
            null_scan_pad(&back, self.cands.size())
            for var i: usize = 0; i < self.cands.size(); ++i {
                if self.sticky[i] == 0 {
                    continue
                }

                if (back.flags[i] & NULL_SCAN_LOST) == 0 {
                    back.at[i] = self.sticky_at[i]
                }

                back.flags[i] = back.flags[i] | NULL_SCAN_LOST
            }
        }

        return back
    }

    /// ## effects

    priv fn _set(self, i: usize, v: u8, at: SourceRange) {
        if self.in_finally > 0 && v == NULL_SCAN_LOST && self.sticky[i] == 0 {
            self.sticky[i]    = 1
            self.sticky_at[i] = at
        }

        if self.collect {
            self.all.flags[i] = self.all.flags[i] | v
            if v == NULL_SCAN_LOST {
                self.all.at[i] = at
            }
        }

        if self.st.dead {
            return
        }

        null_scan_pad(&self.st, i + 1)
        if self.exits
            && v == NULL_SCAN_LOST
            && (self.st.flags[i] & NULL_SCAN_LOST) == 0
            && self.exit_at[i].is_invalid() {
            self._unnoted.push(i)
        }

        if self.taint > 0 {
            self.st.flags[i] = self.st.flags[i] | v
        } else {
            self.st.flags[i] = v
        }

        if v == NULL_SCAN_LOST {
            self.st.at[i] = at
        }
    }

    /// `q = rhs`: `q` itself takes the value, every path under it is lost.
    priv fn _write(self, q: *[*Decl], value: bool, at: SourceRange) {
        var hit = self._under(q)
        for var k: usize = 0; k < hit.size(); ++k {
            var i = hit[k]
            if self.cands[i].size() == q->size() {
                self._set(
                    i,
                    if (value) => (NULL_SCAN_VALUE) else => NULL_SCAN_LOST,
                    at,
                )
            } else {
                self._set(i, NULL_SCAN_LOST, at)
            }
        }
    }

    /// `q` and every path under it (only those strictly under it, when
    /// `strict`) may hold anything.
    priv fn _lose(self, q: *[*Decl], strict: bool, at: SourceRange) {
        if q->size() == 0 {
            return
        }

        var hit = self._under(q)
        for var k: usize = 0; k < hit.size(); ++k {
            if strict && self.cands[hit[k]].size() == q->size() {
                self._moved(hit[k])
                continue
            }

            self._set(hit[k], NULL_SCAN_LOST, at)
        }
    }

    /// Candidate `i` is changed in place, on top of what else a path did to it.
    priv fn _moved(self, i: usize) {
        if self.collect {
            self.all.flags[i] = self.all.flags[i] | NULL_SCAN_MOVED
        }

        if !self.st.dead {
            null_scan_pad(&self.st, i + 1)
            self.st.flags[i] = self.st.flags[i] | NULL_SCAN_MOVED
        }
    }

    /// Every place of `set` (with `strict`, every path strictly under one)
    /// may hold anything, and stays so at the head.
    priv fn _lose_sticky(self, @inout set: [[*Decl]], at: SourceRange, strict: bool = false) {
        for var j: usize = 0; j < set.size(); ++j {
            var *q  = &(set)[j]
            var hit = self._under(q)
            for var k: usize = 0; k < hit.size(); ++k {
                var i = hit[k]
                if self.sticky[i] == 0 && !(strict && self.cands[i].size() == q->size()) {
                    self.sticky[i]    = 1
                    self.sticky_at[i] = at
                }
            }

            self._lose(q, strict, at)
        }
    }

    priv fn _lose_set(self, @inout set: [[*Decl]], at: SourceRange) {
        for var j: usize = 0; j < set.size(); ++j {
            self._lose(&(set)[j], false, at)
        }
    }

    /// The places `d` carries, if it is a carrier.
    priv fn _carried(self, d: *Decl?) -> [[*Decl]] {
        var k = null_carrier_find(self.carriers, d)
        if k < 0 {
            return []
        }

        return self.carriers[k as usize].places.copy()
    }

    /// Every place any carrier carries: what a call through a function
    /// value the scan cannot follow may write.
    priv fn _all_carried(self) -> [[*Decl]] {
        var out: [[*Decl]]
        for var i: usize = 0; i < self.carriers.size(); ++i {
            null_places_union(&out, &self.carriers[i].places)
        }

        return out
    }

    /// The places the value `e` carries, read before typing: `&place`, a
    /// carrier's name, a closure.
    priv fn _carry_of(self, e: *Expr?) -> [[*Decl]] {
        var out: [[*Decl]]
        var *x?            = null_flow_strip_parens(e)
        if x == &null {
            return out
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->is_prefix() && u->op_token.kind == TokenKind::OpAmp {
                var q = self._place(u->operand)
                if q.size() > 0 {
                    out.push(q)
                    return out
                }

                return self._carried(null_root_decl(u->operand))
            }

            return out
        }

        if isa<NamedIdentExpr>(x) {
            return self._carried(cast<NamedIdentExpr>(x)->resolved_decl)
        }

        if isa<Expressions::ClosureExpr>(x) {
            return null_closure_places(
                cast<Expressions::ClosureExpr>(x),
                &self.carriers,
            )
        }

        if isa<Expressions::TypeCastExpr>(x) {
            return self._carry_of(cast<Expressions::TypeCastExpr>(x)->operand)
        }

        return out
    }

    /// `d` now (also) holds what `value` carries.
    priv fn _carry_into(self, d: *Decl, value: *Expr?) {
        if !null_flow_is_local(d) {
            return
        }

        var set = self._carry_of(value)
        if set.size() == 0 {
            return
        }

        var k = null_carrier_find(self.carriers, d)
        if k < 0 {
            var c = NullCarrier{}
            c.decl = d
            self.carriers.push(c)
            k = ((self.carriers.size() - 1) as i64)
        }

        null_places_union(&self.carriers[k as usize].places, &set)
    }

    /// `var d = init` in the scanned part: a local whose declaration says
    /// nothing about null yet (no type before typing, or a nullable one)
    /// becomes a candidate holding what `init` holds, so an assignment from
    /// it is classified like one from `init` (null_scan_rhs_value).
    priv fn _declare(self, d: *Decl, init: *Expr?, at: SourceRange) {
        if !null_flow_is_local(d) {
            return
        }

        var *t? = null_scan_decl_type(d)
        if t != &null && !null_flow_type_is_nullable(t) {
            return // a place declared `T`: its type already says it.
        }

        if self.touched != &null {
            self._touch(d)
            return
        }

        var k = self._local_slot(d)
        if k < 0 {
            var place: [*Decl]
            place.push(d)
            var i = self.cands.size()
            self.cands.push(place)
            self._index(i)
            self.sticky.push(0)
            self.sticky_at.push(SourceRange())
            self.exit_at.push(SourceRange())
            null_scan_pad(&self.all, self.cands.size())
            self.local_at[d as usize as u64] = self.local_cand.size() as u64
            self.local_cand.push(i)
            self.local_depth.push(self.loops.size())
        } else {
            self.local_depth[k as usize] = self.loops.size()
        }

        var r: [*Decl]
        r.push(d)
        self._write(&r, init != &null && null_scan_rhs_value(init, &self), at)
    }

    priv fn _local_slot(self, d: *Decl?) -> i64 {
        if d == &null {
            return -1
        }

        var it = self.local_at.find(unwrap!(d) as usize as u64)
        return if (it != self.local_at.end()) => (it->second as i64) else => -1
    }

    /// The local `d` of the scanned part holds a value known non-null on
    /// every path here: each one declared or assigned it such a value
    /// within the current iteration of the loop it is declared in. Unordered
    /// parts (taint) never prove it.
    fn local_value(self, d: *Decl?) -> bool {
        if self.taint > 0 || self.st.dead {
            return false
        }

        var k = self._local_slot(d)
        if k < 0 || self.local_depth[k as usize] != self.loops.size() {
            return false
        }

        var i = self.local_cand[k as usize]
        return i < self.st.flags.size()
            && (self.st.flags[i] | NULL_SCAN_MOVED) == (NULL_SCAN_VALUE | NULL_SCAN_MOVED)
    }

    /// ## storage

    /// What a value of type `t` declares by `name`; what an extension of the
    /// nullable declares comes first, as at a use.
    priv fn _declared(self, t: *Type?, name: DeclName) -> [*Decl] {
        var out: [*Decl]
        if self.ml == &null || t == &null {
            return out
        }

        var *v? = peel_ref(t)
        if null_flow_type_is_nullable(v) {
            unwrap!(self.ml)->lookup(v, name, &out)
            if out.size() > 0 {
                return out
            }

            v = null_flow_through_nullable(v)
        }

        unwrap!(self.ml)->lookup(v, name, &out)
        return out
    }

    /// The decls the step `st`, on a value of type `t`, may name: what it is
    /// bound to, else what `t` declares by its name, since the typer binds a
    /// step off an inferred local only when it types the chain. Empty: not
    /// known.
    fn members(self, st: *ChainExpr::Step, t: *Type?) -> [*Decl] {
        var out: [*Decl]
        if st->resolved_decl != &null {
            out.push(unwrap!(st->resolved_decl))
            return out
        }

        if st->candidate_cell != &null {
            var *cell = unwrap!(st->candidate_cell)
            for var i: usize = 0; i < cell->size(); ++i {
                out.push(unwrap!(cell->get(i)))
            }

            return out
        }

        if st->name == &null || st->is_operator() || st->is_tuple_index() {
            return out
        }

        var imm = self.sc->ctx->get_ident_imm(unwrap!(st->name)->name)
        if imm == u32::MAX {
            return out
        }

        return self._declared(t, DeclName::ident(imm))
    }

    /// The place `e` names (null_place_of), its unbound steps looked up.
    priv fn _place(self, e: *Expr?) -> [*Decl] {
        var out = null_place_of(e)
        var *x? = null_flow_strip_parens(e)
        if out.size() > 0 || x == &null || !isa<ChainExpr>(x) {
            return out
        }

        var *c = cast<ChainExpr>(x)
        return self._path(c, c->steps.size())
    }

    /// The place the base of `c` and its first `n` steps name, or an empty one.
    priv fn _path(self, c: *ChainExpr, n: usize) -> [*Decl] {
        var none: [*Decl]
        var out           = self._place(c->base)
        for var i: usize = 0; i < n && out.size() > 0; ++i {
            var *st = c->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::Dot
                || st->is_operator()
                || st->is_tuple_index() {
                return none
            }

            var m = self.members(st, null_scan_decl_type(out[out.size() - 1]))
            if m.size() != 1 || !isa<FieldDecl>(m[0]) || cast<FieldDecl>(m[0])->is_static() {
                return none
            }

            out.push(m[0])
        }

        return out
    }

    /// A call takes the value at `q` as the `self` of `d`: unless that is
    /// const, it may write every path under `q`, and `q` itself when `d`
    /// extends the nullable.
    priv fn _self_written(self, q: *[*Decl], d: *Decl, at: SourceRange, kept: bool = false) {
        if !null_scan_const_method(d) {
            self._given(q, !null_self_is_nullable(d), kept, at)
        }
    }

    /// A call may write `q` (with `strict`, only under it); one that makes a
    /// generator (`kept`) may do so whenever that resumes.
    priv fn _given(self, q: *[*Decl], strict: bool, kept: bool, at: SourceRange) {
        if !kept || q->size() == 0 {
            self._lose(q, strict, at)
            return
        }

        var one: [[*Decl]]
        one.push((*q).copy())
        self._lose_sticky(&one, at, strict)
    }

    /// The operator `name` may run on `e`, where the type of `e` has one.
    priv fn _op_on(self, e: *Expr?, name: DeclName, at: SourceRange) {
        if !self._follows(e) {
            return
        }

        var q = self._place(e)
        self._op_at(&q, name, at)
    }

    /// A candidate starts at the variable `e` does (`&x`, `*x`: at `x`).
    /// Without one, nothing the scanned part does to `e` is of interest, and
    /// what its types declare need not be looked up.
    priv fn _follows(self, e: *Expr?) -> bool {
        if self.touched != &null {
            return true
        }

        var *x? = null_flow_strip_parens(e)
        while x != &null {
            if isa<NamedIdentExpr>(x) {
                var *d? = cast<NamedIdentExpr>(x)->resolved_decl
                return d != &null
                    && self._last.find(unwrap!(d) as usize as u64) != self._last.end()
            }

            if isa<ChainExpr>(x) {
                x = null_flow_strip_parens(cast<ChainExpr>(x)->base)
            } else if isa<Expressions::SubscriptExpr>(x) {
                x = null_flow_strip_parens(
                    cast<Expressions::SubscriptExpr>(x)->base,
                )
            } else if isa<Expressions::UnaryOperatorExpr>(x) {
                x = null_flow_strip_parens(
                    cast<Expressions::UnaryOperatorExpr>(x)->operand,
                )
            } else {
                return false
            }
        }

        return false
    }

    /// The type of the value `e` is, where it is a place or an element one
    /// holds (what `op []` hands out) or a field of either, or null.
    priv fn _value_type(self, e: *Expr?) -> *Type? {
        var *t? = self._type_at(e)
        var *x? = null_flow_strip_parens(e)
        if t != &null || x == &null {
            return t
        }

        if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(x)
            return self._step_type(c, c->steps.size())
        }

        var *s? = subscript_of(x)
        if s == &null {
            return &null
        }

        var ds = self._declared(
            self._value_type(s->base),
            DeclName::op_name(TokenKind::OpLSquare, TokenKind::OpRSquare),
        )

        for var i: usize = 0; i < ds.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(ds[i])
            if f == &null || f->return_type == &null {
                return &null
            }

            var *r? = peel_ref(unwrap!(f->return_type)->canonical)
            if isa_and_present<PointerType>(canon_unqual(r)) {
                r = cast<PointerType>(unwrap!(canon_unqual(r)))->pointee
            }

            if i > 0 && canon_unqual(r) != canon_unqual(t) {
                return &null // which one runs is not known yet
            }

            t = r
        }

        return t
    }

    /// _value_type, for the base of `c` and its first `n` steps.
    priv fn _step_type(self, c: *ChainExpr, n: usize) -> *Type? {
        var *t? = self._value_type(c->base)
        for var i: usize = 0; i < n && t != &null; ++i {
            var m = self.members(c->steps.get(i), t)
            if m.size() != 1
                || !isa<FieldDecl>(m[0])
                || c->steps.get(i)->access_kind != ChainExpr::AccessKind::Dot {
                return &null
            }

            t = null_scan_decl_type(m[0])
        }

        return t
    }

    /// The operator `name` may take `e` as a mutable `self`, as far as the
    /// type of `e` is known here.
    priv fn _op_writes(self, e: *Expr?, name: DeclName) -> bool {
        var *t? = self._value_type(e)
        var *v? = null_flow_through_nullable(peel_ref(t))
        if v == &null || isa<GenericParamType>(v) {
            return true
        }

        var ds = self._declared(t, name)
        for var i: usize = 0; i < ds.size(); ++i {
            if !null_scan_const_method(ds[i]) {
                return true
            }
        }

        return false
    }

    /// `e` is written, or may be: each subscript on the way to it runs its
    /// `op []=` (MemberTyping::mark_subscript_use).
    priv fn _place_form(self, e: *Expr?) {
        var *x? = place_subscript(e)
        while x != &null {
            var *s = unwrap!(subscript_of(x))
            self._op_on(s->base, DeclName::subscript_set_name(), s->range)
            x = place_subscript(s->base)
        }
    }

    /// The type of the place `e` names, or null.
    priv fn _type_at(self, e: *Expr?) -> *Type? {
        var q = self._place(e)
        return if (q.size() > 0) => (null_scan_decl_type(q[q.size() - 1])) else => &null
    }

    /// A value of the place `e` goes to one of type `to` as it is: they have
    /// one type, nullable or not, or `to` is a type parameter it decides.
    priv fn _fits(self, e: *Expr?, to: *Type?) -> bool {
        var *v? = null_flow_through_nullable(peel_ref(to))
        return v != &null
            && (isa<GenericParamType>(v)
                || v == null_flow_through_nullable(peel_ref(self._type_at(e))))
    }

    /// Every one of `ds` takes the place `a` as it is for its argument `i`.
    priv fn _all_fit(self, ds: *[*Decl], i: usize, recv: bool, a: *Expr) -> bool {
        for var k: usize = 0; k < ds->size(); ++k {
            var *f? = dyn_cast<FunctionDecl>((*ds)[k])
            var *p? = if (f != &null) => (null_param_at(unwrap!(f), i, recv)) else =>&null
            if p == &null || p->is_pack || !self._fits(a, null_scan_decl_type(p)) {
                return false
            }
        }

        return ds->size() > 0
    }

    /// Scans `e`. `as_is`: its value is used as it is, so where it is a place
    /// no `op as` runs on it.
    priv fn _scan_used(self, e: *Expr?, as_is: bool = true) {
        if as_is {
            self._as_is = null_flow_strip_parens(e)
        }

        self.scan_expr(e)
    }

    /// The place `e` is used here: an `op as` nothing in the source writes may
    /// run on it.
    priv fn _used(self, e: *Expr, q: *[*Decl], at: SourceRange) {
        if self._as_is != &null && unwrap!(self._as_is) as usize == e as usize {
            self._as_is = &null
            return
        }

        self._op_at(q, DeclName::op_name(TokenKind::KwAs), at)
    }

    /// The type of the place `e` declares the operator `name`, which then
    /// takes the place as it is.
    priv fn _declares(self, e: *Expr?, name: DeclName) -> bool {
        return self._follows(e) && self._declared(self._type_at(e), name).size() > 0
    }

    /// _declares, for the binary operator `k`; `!=` may run the `op ==`.
    priv fn _takes(self, e: *Expr?, k: TokenKind) -> bool {
        return self._declares(e, DeclName::op_name(k))
            || k == TokenKind::OpExclaimEqual
                && self._declares(e, DeclName::op_name(TokenKind::OpEqualEqual))
    }

    /// _scan_used for the operand of the operator `name`.
    priv fn _scan_operand(self, e: *Expr?, name: DeclName) {
        self._scan_used(e, self._declares(e, name))
    }

    /// _op_on, for the value at the place `q`.
    priv fn _op_at(self, place: *[*Decl], name: DeclName, at: SourceRange) {
        var q = (*place).copy()
        if q.size() == 0 || self.touched == &null && self._under(&q).size() == 0 {
            return
        }

        var *t? = null_scan_decl_type(q[q.size() - 1])
        var *v? = null_flow_through_nullable(t)
        if v == &null || isa<GenericParamType>(v) {
            self._lose(&q, true, at) // which operator runs is not known yet
            return
        }

        var ds = self._declared(t, name)
        for var i: usize = 0; i < ds.size(); ++i {
            self._self_written(&q, ds[i], at)
        }
    }

    /// The head of `for x in e`: the `op in` of `e` runs, or a C++ `begin`,
    /// which the scan does not look up.
    priv fn _iterate(self, n: *Statements::RangedForStmt) {
        var name = DeclName::op_name(TokenKind::KwIn)
        var *e?  = n->iterable
        var at   = n->range
        self._iterable = null_flow_strip_parens(e)
        self._scan_operand(e, name)
        if for_by_pointer(n) || self._op_writes(e, name) {
            self._place_form(e)
        }

        if !self._follows(e) {
            return
        }

        var q = self._place(e)
        if q.size() > 0 && self._declared(null_scan_decl_type(q[q.size() - 1]), name).size() == 0 {
            self._lose(&q, true, at)
            return
        }

        self._op_on(e, name, at)
    }

    /// The function is suspended at `at`, `value` (null: none) in its
    /// caller's hands: what the caller can reach may hold anything after it
    /// (NullnessFlow::suspended).
    priv fn _suspend(self, value: *Expr?, at: SourceRange) {
        var q = self._place(value)
        if q.size() > 0 {
            var strict = !self.yields_null
                || !null_flow_type_is_nullable(
                    null_scan_decl_type(q[q.size() - 1]),
                )

            var one: [[*Decl]]
            one.push(q)
            self._lose_sticky(&one, at, strict)
        }

        if self.touched != &null {
            self._touch(&null)
            return
        }

        for var i: usize = 0; i < self.cands.size(); ++i {
            if self.cands[i].size() > 0 && null_shared_with_caller(self.cands[i][0]) {
                self._set(i, NULL_SCAN_LOST, at)
            }
        }
    }

    /// ## expressions

    fn scan_expr(self, e: *Expr?) {
        if e != &null {
            self.dispatch_expr(e)
        }
    }

    priv fn _tainted(self, e: *Expr) {
        self.taint = self.taint + 1
        self.scan_expr(e)
        self.taint = self.taint - 1
    }

    /// Not entered: the body runs where the closure is called. What it can
    /// write through a by-pointer capture is followed at those calls (the
    /// closure's carrier); since the value may be kept past this pass, its
    /// pointer captures are lost at the head.
    fn visit_closure_expr(self, n: *Expressions::ClosureExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var empty: [NullCarrier]
        var ptrs                 = null_closure_places(n, &empty)
        self._lose_sticky(&ptrs, n->range)
        return false
    }

    /// Any use of a place may convert it, by an `op as` nothing here writes.
    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if !is_null_addr(n) && self._follows(n) {
            var q = self._place(n)
            self._used(n, &q, n->range)
        }

        return true
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var *base? = null_flow_strip_parens(n->base)
        var enter  = !(base != &null && isa<NamedIdentExpr>(base))
        if !self._follows(n) {
            return enter
        }

        var q = self._place(n)
        if q.size() > 0 {
            self._used(n, &q, n->range)
            return false
        }

        // A step its value does not declare is found on what the value
        // converts to (MemberLookup::ConversionHop); one it declares uses the
        // value as it is.
        for var i = n->steps.size(); i > 0; --i {
            var p = self._path(n, i - 1)
            if p.size() == 0 {
                continue
            }

            if self.members(
                n->steps.get(i - 1),
                null_scan_decl_type(p[p.size() - 1]),
            ).size() == 0 {
                self._op_at(&p, DeclName::op_name(TokenKind::KwAs), n->range)
            }

            break
        }

        return enter
    }

    fn visit_subscript_expr(self, n: *Expressions::SubscriptExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var at_ = DeclName::op_name(TokenKind::OpLSquare, TokenKind::OpRSquare)
        self._scan_operand(n->base, at_)
        self.scan_expr(n->index)
        self._op_on(n->base, at_, n->range)
        return false
    }

    fn visit_await_expr(self, n: *Expressions::AwaitExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        self._scan_operand(n->operand, DeclName::op_name(TokenKind::KwAwait))
        self._op_on(n->operand, DeclName::op_name(TokenKind::KwAwait), n->range)
        self._suspend(&null, n->range)
        return false
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var k = n->op_token.kind
        if k == TokenKind::OpColon {
            self.scan_expr(n->rhs)
            return false
        } // `f(x: v)`: a named argument.

        self._scan_used(
            n->rhs,
            self._follows(n->rhs) && self._fits(n->rhs, self._type_at(n->lhs)),
        )

        self._scan_used(n->lhs)
        self._place_form(n->lhs)
        var q = self._place(n->lhs)
        if k != TokenKind::OpEqual {
            // In place: a narrowed place stays what it is; a record's `op +=`
            // may be a mutable `self`; `*p += 1` writes what `p` carries.
            if q.size() > 0 {
                self._lose(&q, true, n->range)
            } else {
                var cs = self._carried(null_root_decl(n->lhs))
                self._lose_set(&cs, n->range)
            }

            return false
        }

        if q.size() == 0 {
            // A step not bound yet: the whole root may be the target; and a
            // write through a carrier (`*p = v`) lands in what it carries.
            var *d? = null_root_decl(n->lhs)
            if d != &null && (isa<VariableDecl>(d) || isa<ParamDecl>(d)) {
                var r: [*Decl]
                r.push(d)
                self._lose(&r, false, n->range)
                var cs = self._carried(d)
                self._lose_set(&cs, n->range)
            }

            return false
        }

        self._write(&q, null_scan_rhs_value(n->rhs, &self), n->range)
        if q.size() == 1 {
            self._carry_into(q[0], n->rhs)
        }

        return false
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var k = n->op_token.kind
        if n->is_prefix() && k == TokenKind::OpAmp {
            // A pointer that may be kept: lost for good, unless it is an
            // `@inout` marker or goes to a `*const T` (visit_call_expr skips
            // those).
            self._scan_used(n->operand)
            self._place_form(n->operand)
            var q = self._place(n->operand)
            if q.size() > 0 && !n->const_addr {
                var one: [[*Decl]]
                one.push(q)
                self._lose_sticky(&one, n->range)
            }

            return false
        }

        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            self._scan_used(n->operand)
            self._place_form(n->operand)
            var q = self._place(n->operand)
            self._lose(&q, true, n->range)
            if q.size() == 0 {
                var cs = self._carried(null_root_decl(n->operand))
                self._lose_set(&cs, n->range)
            }

            return false
        }

        // A null test reads no value.
        if k == TokenKind::OpQuestion
            || (k == TokenKind::OpExclaim || k == TokenKind::KwNot)
                && null_flow_type_is_nullable(self._type_at(n->operand)) {
            self._scan_used(n->operand)
        } else {
            self._scan_operand(n->operand, DeclName::op_name(k))
        }

        self._op_on(n->operand, DeclName::op_name(k), n->range)
        return false
    }

    fn visit_unwrap_expr(self, n: *Expressions::UnwrapExpr) -> bool {
        if !is_null_addr(n) {
            self._scan_used(n->operand)
        }

        return false
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        var k = n->op_token.kind
        var nulls = null_literal_of(n->lhs) != &null || null_literal_of(n->rhs) != &null
        self._scan_used(n->lhs, nulls || self._takes(n->lhs, k))
        if k == TokenKind::OpAmpAmp
            || k == TokenKind::KwAnd
            || k == TokenKind::OpPipePipe
            || k == TokenKind::KwOr
            || k == TokenKind::OpQuestionQuestion {
            self._tainted(n->rhs) // runs on one outcome only.
            return false
        }

        self._scan_used(
            n->rhs,
            nulls
                || (if (k == TokenKind::KwIn) => (self._takes(n->rhs, k))
                    else => self._follows(n->rhs) && self._fits(n->rhs, self._type_at(n->lhs))),
        )

        // A record's operator may take its left side as a mutable `self`.
        if !nulls {
            var q = self._place(n->lhs)
            if q.size() > 0 && !null_scan_is_scalar(null_scan_decl_type(q[q.size() - 1])) {
                self._lose(&q, true, n->range)
            }

            // `x in xs` runs on `xs`; an extension of `T?` on the nullable
            self._op_on(
                if (k == TokenKind::KwIn) => (n->rhs) else => n->lhs,
                DeclName::op_name(k),
                n->range,
            )
        }

        return false
    }

    fn visit_if_expr(self, n: *Expressions::IfExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        self.scan_expr(n->condition)
        self.taint = self.taint + 1
        self.scan_expr(n->then_expr)
        for var i: usize = 0; i < n->else_ifs.size(); ++i {
            self.scan_expr(n->else_ifs.get(i)->condition)
            self.scan_expr(n->else_ifs.get(i)->body)
        }

        self.scan_expr(n->else_expr)
        self.taint = self.taint - 1
        return false
    }

    fn visit_match_expr(self, n: *Expressions::MatchExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        self._scan_used(n->scrutinee)
        self.taint = self.taint + 1
        for var i: usize = 0; i < n->cases.size(); ++i {
            var *mc = n->cases.get(i)
            self.scan_expr(mc->guard)
            if mc->body != &null {
                self.dispatch_stmt(mc->body)
            }

            self.scan_expr(mc->expression)
        }

        self.taint = self.taint - 1
        return false
    }

    fn visit_try_catch_expr(self, n: *Expressions::TryCatchExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        self.taint = self.taint + 1
        self.scan_expr(n->try_expr)
        for var i: usize = 0; i < n->catch_arms.size(); ++i {
            self.scan_expr(n->catch_arms.get(i)->body)
        }

        self.taint = self.taint - 1
        return false
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        if is_null_addr(n) {
            return false
        }

        self.scan_expr(n->callee)
        var *callee? = null_flow_strip_parens(n->callee)
        var recv     = false
        var known    = self.carriers.size() > 0 || self._follows(callee)
        for var i: usize = 0; i < n->args.size() && !known; ++i {
            var *v? = named_call_arg_value(n->args[i])
            known = self._follows(if (v != &null) => (unwrap!(v)) else => n->args[i])
        }

        var ds: [*Decl]
        if known {
            ds = self._callees(callee, &recv)
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a  = n->args[i]
            var *v? = named_call_arg_value(a)
            if v != &null {
                a = v
            }

            // the parameter at `i` is not the one behind an expansion's
            var behind = past_expansion(n->args, i)
            var *mk?   = mode_marker_like(a)
            self._place_form(mk)
            if mk != &null && !behind && self._all_inout_at(&ds, i, recv) {
                // The `@inout` marker: a write at the call, no pointer kept.
                self._scan_used(mk)
                var q = self._place(mk)
                self._lose(&q, false, a->range)
                continue
            }

            if !behind && self._all_const_at(&ds, i, recv) {
                self._scan_used(if (mk != &null) => (unwrap!(mk)) else => a)
                continue // nothing is written through it.
            }

            if v == &null && !behind && self._all_fit(&ds, i, recv, a) {
                self._scan_used(a)
            } else {
                self.scan_expr(n->args[i])
            }

            // A carrier passed on may be kept: what it carries is lost.
            var cs = self._carry_of(a)
            self._lose_sticky(&cs, n->range)
        }

        // Calling a carrier writes what it carries; calling a function value
        // the scan cannot follow may write what any carrier does.
        if callee != &null && isa<NamedIdentExpr>(callee) {
            var *cd? = cast<NamedIdentExpr>(callee)->resolved_decl
            if null_carrier_find(self.carriers, cd) >= 0 {
                var cs = self._carried(cd)
                self._lose_set(&cs, n->range)
            } else if null_flow_is_local(cd) {
                var cs = self._all_carried()
                self._lose_set(&cs, n->range)
            }
        }

        if callee != &null && isa<ChainExpr>(callee) {
            var *c0 = cast<ChainExpr>(callee)
            if c0->steps.size() > 0
                && c0->steps.get(0)->access_kind == ChainExpr::AccessKind::Arrow {
                var cs = self._carried(null_root_decl(c0->base))
                self._lose_set(&cs, n->range)
            }
        }

        var kept = false
        for var i: usize = 0; i < ds.size() && !kept; ++i {
            var *f? = dyn_cast<FunctionDecl>(ds[i])
            kept = f != &null
                && f->return_type != &null
                && unwrap!(f->return_type)->is_yield()
                && !(self._iterable != &null && unwrap!(self._iterable) as usize == n as usize)
        }

        // An argument is written unless every function the call may reach only
        // reads it; one not known may write any of them.
        for var i: usize = 0; i < n->args.size(); ++i {
            var *a     = n->args[i]
            var *v?    = named_call_arg_value(a)
            var writes = ds.size() == 0
            for var k: usize = 0; k < ds.size() && !writes; ++k {
                writes = null_arg_writes(ds[k], n->args, i, v != &null, recv)
            }

            var *x = if (v != &null) => (unwrap!(v)) else => a
            if writes {
                var q = self._place(x)
                self._given(&q, false, kept, n->range)
                self._place_form(x) // moved out of its container
            }
        }

        // `b(x)`, `b` a value with an `op ()`.
        var fn_op = DeclName::op_name(TokenKind::OpLParen, TokenKind::OpRParen)
        self._op_on(callee, fn_op, n->range)
        if subscript_of(callee) != &null && self._op_writes(callee, fn_op) {
            self._place_form(callee)
        }

        // A method taking a mutable `self` may write any field of its receiver.
        if callee != &null && isa<ChainExpr>(callee) {
            var *c = cast<ChainExpr>(callee)
            var k  = c->steps.size()
            if k > 0 && c->steps.get(k - 1)->access_kind == ChainExpr::AccessKind::Dot {
                var q   = self._path(c, k - 1)
                var may = ds.size() == 0
                if may {
                    self._lose(&q, true, n->range)
                }

                for var i: usize = 0; i < ds.size(); ++i {
                    self._self_written(&q, ds[i], n->range, kept)
                    may = may || !null_scan_const_method(ds[i])
                }

                if may && member_path(c, k - 1) {
                    self._place_form(c->base)
                }
            }
        }

        return false
    }

    /// The declarations the call through `callee` may reach, as far as they
    /// are known here (empty: not known); `recv`: through a receiver, so a
    /// method's `self` is no argument.
    priv fn _callees(self, callee: *Expr?, recv: *bool) -> [*Decl] {
        var out: [*Decl]
        *recv = false
        if callee == &null {
            return out
        }

        if isa<NamedIdentExpr>(callee) {
            var *id = cast<NamedIdentExpr>(callee)
            if id->resolved_decl != &null {
                out.push(unwrap!(id->resolved_decl))
            } else if id->candidate_cell != &null {
                var *cell = unwrap!(id->candidate_cell)
                for var i: usize = 0; i < cell->size(); ++i {
                    out.push(unwrap!(cell->get(i)))
                }
            }

            return out
        }

        if !isa<ChainExpr>(callee) || cast<ChainExpr>(callee)->steps.size() == 0 {
            return out
        }

        var *c = cast<ChainExpr>(callee)
        var k  = c->steps.size() - 1
        var q  = self._path(c, k)
        var *t? = if (q.size() > 0) => (null_scan_decl_type(q[q.size() - 1]))
                  else => self._step_type(c, k)
        *recv = c->steps.get(k)->access_kind != ChainExpr::AccessKind::ColonColon
        return self.members(c->steps.get(k), t)
    }

    /// Every one of `ds` takes its argument `i` `@inout` (so a `&e` there is
    /// the marker, not a pointer).
    priv fn _all_inout_at(self, ds: *[*Decl], i: usize, recv: bool) -> bool {
        for var k: usize = 0; k < ds->size(); ++k {
            if !null_scan_inout_at((*ds)[k], i, recv) {
                return false
            }
        }

        return ds->size() > 0
    }

    /// Every one of `ds` takes its argument `i` as a `*const T`.
    priv fn _all_const_at(self, ds: *[*Decl], i: usize, recv: bool) -> bool {
        for var k: usize = 0; k < ds->size(); ++k {
            if !null_scan_const_at((*ds)[k], i, recv) {
                return false
            }
        }

        return ds->size() > 0
    }

    /// ## statements

    /// _iterate and _suspend, inside a part read in no particular order.
    fn visit_ranged_for_stmt(self, n: *Statements::RangedForStmt) -> bool {
        if !is_null_addr(n) {
            self._iterate(n)
            if !is_null_addr(n->body) {
                self.dispatch_stmt(n->body)
            }
        }

        return false
    }

    /// _scan_used, likewise, for what is walked next.
    fn visit_match_stmt(self, n: *Statements::MatchStmt) -> bool {
        self._as_is = null_flow_strip_parens(n->scrutinee)
        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if self._init_fits(n) {
            self._as_is = null_flow_strip_parens(n->init)
        }

        return true
    }

    /// `var d = init` takes the place `init` as it is.
    priv fn _init_fits(self, d: *VariableDecl) -> bool {
        return d->type_ == &null
            || self._follows(d->init) && self._fits(d->init, null_scan_decl_type(d))
    }

    fn visit_yield_stmt(self, n: *Statements::YieldStmt) -> bool {
        if !is_null_addr(n) && !is_null_addr(n->value) {
            self.scan_expr(n->value)
            self._suspend(n->value, n->range)
        }

        return false
    }

    /// The loop a `break` / `continue` with `label` (empty: none) leaves,
    /// as an index into `loops`; -1 when it leaves the scanned loop's
    /// enclosing ones.
    priv fn _target(self, has_label: bool, label: Token) -> i64 {
        if self.loops.size() == 0 {
            return -1
        }

        if !has_label {
            return (self.loops.size() - 1) as i64
        }

        var nm = self.sc->ctx->get_spelling(label)
        var i  = self.loops.size()
        while i > 0 {
            i = i - 1
            if self.loops[i].label == nm {
                return i as i64
            }
        }

        return -1
    }

    /// This path leaves the scanned part at `at`: the first exit each
    /// candidate it has lost reaches.
    priv fn _exit(self, at: SourceRange) {
        if !self.exits || self.st.dead {
            return
        }

        var keep: [usize]
        for var k: usize = 0; k < self._unnoted.size(); ++k {
            var i = self._unnoted[k]
            if i >= self.st.flags.size() || (self.st.flags[i] & NULL_SCAN_LOST) == 0 {
                keep.push(i)
            } else if self.exit_at[i].is_invalid() {
                self.exit_at[i] = at
            }
        }

        self._unnoted = keep
    }

    priv fn _take_label(self) -> string {
        var l = self.pending.copy()
        self.pending = ""
        return l
    }

    /// A loop nested in the scanned body: one pass over `body` from the
    /// state before it, its head the join of that and the back edge (one
    /// pass is enough: an effect is a constant or nothing, so a second pass
    /// adds no path), the state after it the head (`may_skip`: the
    /// condition, or an exhausted range) joined with every `break`.
    priv fn _nested(self, cond: *Expr?, body: *Stmt?, update: *Expr?, may_skip: bool) {
        var l = NullScanLoop{}
        l.label = self._take_label()
        self.loops.push(l)
        var s0 = self.st.copy()
        if cond != &null {
            self.scan_expr(cond)
        }

        if body != &null {
            self.scan_stmt(body)
        }

        var back = self.st.copy()
        var *me  = &self.loops[self.loops.size() - 1]
        for var i: usize = 0; i < me->conts.size(); ++i {
            back = null_scan_join(&back, &me->conts[i])
        }

        if update != &null {
            self.st = back
            self.scan_expr(update)
            back = self.st.copy()
        }

        var head = null_scan_join(&s0, &back)
        self.st = head
        if cond != &null {
            self.scan_expr(cond)
        }

        var done  = self.loops.remove(self.loops.size() - 1)
        var after = self.st.copy()
        if !may_skip {
            after      = NullScanState{}
            after.dead = true
            if done.breaks.size() > 0 {
                after = back
            }
        }

        for var i: usize = 0; i < done.breaks.size(); ++i {
            after = null_scan_join(&after, &done.breaks[i])
        }

        self.st = after
    }

    fn scan_stmt(self, s: *Stmt?) {
        if s == &null {
            return
        }

        match s->kind {
            case StmtKind::CompoundStmt {
                var *c = cast<Statements::CompoundStmt>(s)
                for var i: usize = 0; i < c->body.size(); ++i {
                    self.scan_stmt(c->body[i])
                }
            } case StmtKind::ExpressionStmt {
                self.scan_expr(cast<Statements::ExpressionStmt>(s)->expr)
            } case StmtKind::DeclStmt {
                var *d = cast<Statements::DeclStmt>(s)->decl
                if !is_null_addr(d) && isa<VariableDecl>(d) {
                    var *v = cast<VariableDecl>(d)
                    self._scan_used(v->init, self._init_fits(v))
                    var *sub? = subscript_of(v->init)
                    if sub != &null
                        && !v->is_const()
                        && isa_and_present<Expressions::RangeExpr>(
                            null_flow_strip_parens(sub->index),
                        ) { // `var t = b[0..2]`: a mutable view (StmtTyping::_mark_range_binding)
                        self._place_form(v->init)
                    }

                    self._declare(d, v->init, s->range)
                    if v->init != &null {
                        self._carry_into(d, v->init)
                    }
                }
            } case StmtKind::ReturnStmt {
                self.scan_expr(cast<Statements::ReturnStmt>(s)->value)
                self._exit(s->range)
                self.st.dead = true
            } case StmtKind::PanicStmt {
                self.scan_expr(cast<Statements::PanicStmt>(s)->payload)
                self._exit(s->range)
                self.st.dead = true
            } case StmtKind::StaticAssertStmt {
                if cast<Statements::StaticAssertStmt>(s)->unknown_body {
                    self.st.dead = true
                }
            } case StmtKind::BreakStmt {
                var *b = cast<Statements::BreakStmt>(s)
                var t  = self._target(b->has_label, b->label)
                if t >= 0 && !self.st.dead {
                    self.loops[t as usize].breaks.push(self.st.copy())
                }

                // loops[0] is the scanned part itself: a jump to it, or to
                // no loop the scan is in, leaves the part.
                if t <= 0 {
                    self._exit(s->range)
                }

                self.st.dead = true
            } case StmtKind::ContinueStmt {
                var *c = cast<Statements::ContinueStmt>(s)
                var t  = self._target(c->has_label, c->label)
                if t >= 0 && !self.st.dead {
                    self.loops[t as usize].conts.push(self.st.copy())
                }

                if t <= 0 {
                    self._exit(s->range)
                }

                self.st.dead = true
            } case StmtKind::ConditionalStmt {
                var *c = cast<Statements::ConditionalStmt>(s)
                self.scan_expr(c->cond)
                var s0 = self.st.copy()
                if !is_null_addr(c->then_) {
                    self.scan_stmt(c->then_)
                }

                // an early exit: only the other path goes on
                if self.st.dead && c->else_ == &null {
                    self.st = s0
                    return
                }

                var s1 = self.st.copy()
                self.st = s0
                if c->else_ != &null {
                    self.scan_stmt(c->else_)
                }

                self.st = null_scan_join(&s1, &self.st)
            } case StmtKind::WhileLoopStmt {
                var *w = cast<Statements::WhileLoopStmt>(s)
                self._nested(w->cond, w->body, &null, true)
            } case StmtKind::LoopStmt {
                self._nested(
                    &null,
                    cast<Statements::LoopStmt>(s)->body,
                    &null,
                    false,
                )
            } case StmtKind::IndexedForStmt {
                var *f  = cast<Statements::IndexedForStmt>(s)
                var lbl = self._take_label()
                if f->init != &null {
                    self.scan_stmt(f->init)
                }

                self.pending = lbl.copy()
                self._nested(f->cond, f->body, f->update, true)
            } case StmtKind::RangedForStmt {
                var *f  = cast<Statements::RangedForStmt>(s)
                var lbl = self._take_label()
                self._iterate(f)
                self.pending = lbl.copy()
                self._nested(&null, f->body, &null, true)
            } case StmtKind::MatchStmt {
                var *m = cast<Statements::MatchStmt>(s)
                self._scan_used(m->scrutinee)
                var s0  = self.st.copy()
                var acc = s0.copy()
                for var i: usize = 0; i < m->cases.size(); ++i {
                    var *mc = m->cases.get(i)
                    self.st = s0.copy()
                    if mc->guard != &null { // false, it goes on to a later arm.
                        self.scan_expr(mc->guard)
                        s0 = null_scan_join(&s0, &self.st)
                    }

                    if mc->body != &null {
                        self.scan_stmt(mc->body)
                    }

                    self.scan_expr(mc->expression)
                    acc = null_scan_join(&acc, &self.st)
                }

                self.st = acc
            } case StmtKind::LabeledStmt {
                var *l = cast<Statements::LabeledStmt>(s)
                self.pending = self.sc->ctx->get_spelling(l->label)
                self.scan_stmt(l->inner)
                self.pending = ""
            } case StmtKind::TryCatchStmt {
                // A catch arm may start after any part of the body ran: from
                // everything the body may have done along the way.
                var *t = cast<Statements::TryCatchStmt>(s)
                var s0 = self.st.copy()
                if !is_null_addr(t->try_body) {
                    self.scan_stmt(t->try_body)
                }

                var end = self.st.copy()
                self.st    = s0.copy()
                self.taint = self.taint + 1
                if !is_null_addr(t->try_body) {
                    self.dispatch_stmt(t->try_body)
                }

                self.taint = self.taint - 1
                var entry = self.st.copy()
                entry.dead = s0.dead
                var acc = end
                for var i: usize = 0; i < t->arms.size(); ++i {
                    self.st = entry.copy()
                    var *arm = t->arms.get(i)
                    if arm->body != &null {
                        self.scan_stmt(arm->body)
                    }

                    acc = null_scan_join(&acc, &self.st)
                }

                self.st = acc
            } case StmtKind::UnsafeBlockStmt {
                var *u = cast<Statements::UnsafeBlockStmt>(s)
                if !is_null_addr(u->body) {
                    self.scan_stmt(u->body)
                }
            } case StmtKind::YieldStmt {
                self.visit_yield_stmt(cast<Statements::YieldStmt>(s))
            } case StmtKind::FinallyStmt {
                // Runs when its block is left, after whatever the rest of
                // the block writes: unordered, and what it loses stays lost.
                self.taint      = self.taint + 1
                self.in_finally = self.in_finally + 1
                self.dispatch_stmt(s)
                self.in_finally = self.in_finally - 1
                self.taint      = self.taint - 1
            } default {
                // Anything else (`with`, a destructuring, an assert): its
                // effects, in no particular order.
                self.taint = self.taint + 1
                self.dispatch_stmt(s)
                self.taint = self.taint - 1
            }
        }
    }
}

/// The binders of a pattern.
class NullBinderScan derives RecursiveASTVisitor<NullBinderScan> {
    pub var found: [*VariableDecl]

    fn NullBinderScan(self) { }

    fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        var *vd? = dyn_cast_if_present<VariableDecl>(n->decl)
        if vd != &null {
            self.found.push(vd)
        }

        return true
    }

    fn scan(self, p: *AstPattern?) {
        self.dispatch_pattern(p)
    }
}

/// What read_value / read_prefix did with a read of a nullable (§4).
/// NONE: it is no recorded read of a nullable place, nothing changed.
/// NARROWED: the place is NonNull here; the read is now typed `T` and
/// marked narrowed. REFUSED: it is Maybe or Null; the §4.2 error is
/// reported (or held by a trap) and the read is poisoned.
pub
const NULL_READ_NONE: u8 = 0
pub
const NULL_READ_NARROWED: u8 = 1
pub
const NULL_READ_REFUSED: u8 = 2

pub class NullnessFlow {
    pub var sc: *SemaContext   = unset_ptr<SemaContext>()
    pub var tu: *TypeUtil?     = null
    pub var ml: *MemberLookup? = null
    /// The state here. Mixins read and replace it around branches.
    pub var env: NullEnv
    /// The element type of the generator being typed, else null.
    pub var yields: *Type? = null

    priv var _frames: [NullFrame]
    priv var _loops:  [NullLoop]
    priv var _traps:  [NullTrap]
    /// The pointers taken in this body that may still be written through.
    priv var _escapes: [NullEscape]
    /// A label waiting for the loop statement it labels (label_next).
    priv var _label: string = ""
    /// The pointers and pointer-capturing closures held by locals here (3.7).
    priv var _carriers: [NullCarrier]
    /// closure node -> index in _closure_list: what calling it may write.
    priv var _closure_sets: llvm::DenseMap<u64, u64>
    priv var _closure_list: [[[*Decl]]]
    /// expr -> index in _read_list: the fact its place had where it was written.
    priv var _reads:     llvm::DenseMap<u64, u64>
    priv var _read_list: [NullFact]
    /// `&&` / `||` node -> index in _cond_list: its sets, stored as typed.
    priv var _conds:     llvm::DenseMap<u64, u64>
    priv var _cond_list: [NullCond]
    /// The `finally` bodies typed in blocks still open, innermost last.
    priv var _finallys: [NullFinally]
    /// What the rest of each block with a `finally` may write
    /// (NullLoopScan::touched), and the blocks read; a block is read again
    /// if it is typed again.
    priv var _rest:    llvm::DenseMap<u64, u64>
    priv var _rest_of: llvm::DenseSet<u64>
    /// The binders with a fact (bind_arm), each to its index in _bound_to: the
    /// scrutinee, or the element of a tuple literal, it was matched in.
    priv var _bound:    llvm::DenseMap<u64, u64>
    priv var _bound_to: [*Expr]
    /// scrutinee -> index in _aim_list: what the pointers in it pointed at where
    /// its match began (_matched_in). A guard may move one before a later arm.
    priv var _aims:     llvm::DenseMap<u64, u64>
    priv var _aim_list: [[*Decl]]
    /// While a list's `op []` counts as run: what it hands out of the list
    /// (_handed_out).
    priv var _element: [*Decl]
    /// Likewise, for the `op []=` of an element that is assigned or updated: the
    /// write that follows says which part of the element changes.
    priv var _told: bool = false
    /// The subscript that the chain being typed starts with, until it is typed
    /// (chain_begins).
    priv var _over: *Expressions::SubscriptExpr? = null
    /// Some match has a binder's fact, or a guard's (match_enter): writes are
    /// followed for them from there on.
    priv var _matches: bool = false
    /// The reads typed as a value so far in this function, and the conversions
    /// whose `op as` took a mutable `self`: a call converts an argument once
    /// every argument is typed, but in the order written (_ordered).
    priv var _used:  [NullHeld]
    priv var _convs: [NullConv]
    /// The reads of a good binder and the changes that ended one, in this
    /// function, as typed. They are compared where code runs again or later
    /// (loop_leave, block_leave), and what a `try` changed is replayed at its
    /// `catch` arms (try_entry).
    priv var _uses:  [NullUse]
    priv var _ended: [NullFact]
    /// What match_enter() forgot of the guards before it, in this function: the
    /// guard of a match around that one still answers for it (unwipe).
    priv var _wiped: [NullFact]
    /// The writes so far that may land wherever a pointer was taken.
    priv var _blind: usize = 0
    /// How many guards are being typed, one within the other (arm_entered).
    pub var guards: usize = 0

    fn NullnessFlow(self) { }

    fn NullnessFlow(self, sc: *SemaContext, tu: *TypeUtil, ml: *MemberLookup) {
        self.sc = sc
        self.tu = tu
        self.ml = ml
    }

    /// ## frames

    /// A function or closure (`closure`) body begins: nothing is known in
    /// it. The enclosing body's state is kept for leave(). `yields`: a
    /// generator's element type.
    fn enter(self, closure: *Expressions::ClosureExpr? = null, yields: *Type? = null) {
        var fr = NullFrame{}
        fr.closure    = closure
        fr.env        = self.env
        fr.loops_base = self._loops.size()
        fr.traps_base = self._traps.size()
        fr.escapes    = self._escapes.copy()
        fr.carriers   = self._carriers.copy()
        fr.yields     = self.yields
        self.yields   = yields
        if self._frames.is_empty() {
            self._used  = []
            self._convs = []
            self._uses  = []
            self._ended = []
            self._wiped = []
            self._blind = 0
        }

        self._frames.push(fr.copy())
        self.env = NullEnv{}
        if closure != &null {
            self.env = self._closure_entry(closure, &fr.env)
        }

        self._escapes  = []
        self._carriers = []
    }

    /// A value typed here is typed once more, for another type, from the state
    /// `before` it: what it reads and writes is recorded already. trial_leave
    /// takes the state here back.
    fn trial_enter(self, before: *NullEnv) -> NullTrial {
        var t = NullTrial{}
        t.env      = null_env_copy(self.env)
        t.escapes  = self._escapes.copy()
        t.carriers = self._carriers.copy()
        t.used     = self._used.size()
        t.convs    = self._convs.size()
        t.uses     = self._uses.size()
        t.ended    = self._ended.size()
        t.wiped    = self._wiped.size()
        t.blind    = self._blind
        self.env   = null_env_copy(*before)
        return t
    }

    fn trial_leave(self, t: NullTrial) {
        self.env       = t.env
        self._escapes  = t.escapes
        self._carriers = t.carriers
        self._used.truncate(t.used)
        self._convs.truncate(t.convs)
        self._uses.truncate(t.uses)
        self._ended.truncate(t.ended)
        self._wiped.truncate(t.wiped)
        self._blind = t.blind
    }

    /// Where the body of `c` starts (3.7): a by-copy capture is the
    /// closure's own copy, made when the closure was, so it has the state
    /// it had there (`outer`), less anything the body assigns it (the copy
    /// persists from one call to the next). A by-pointer capture is the
    /// original, which anything may write while the closure waits: nothing
    /// is known about it. Globals start Maybe, as in any body.
    priv fn _closure_entry(self, c: *Expressions::ClosureExpr, outer: *NullEnv) -> NullEnv {
        var out = NullEnv{}
        if outer->dead {
            return out
        }

        var named   = false
        var all_ptr = false
        for var i: usize = 0; i < c->captures.size(); ++i {
            var *cap = c->captures.get(i)
            if cap->name == &null {
                if cap->by_ptr {
                    all_ptr = true
                }

                continue
            }

            named = true
        }

        var scan = NullLoopScan()
        self._scan_init(&scan)
        var keep: [NullFact]
        for var i: usize = 0; i < outer->facts.size(); ++i {
            var f = outer->facts[i]
            // A binder is captured as it is: one still good stays so.
            if null_fact_binds(&f) {
                if f.state == Nullness::Maybe {
                    out.facts.push(f)
                }

                continue
            }

            if f.global || f.place.size() == 0 || f.state == Nullness::Maybe {
                continue
            }

            var *d      = f.place[0]
            var by_copy = !named && !all_ptr && !c->explicit_no_capture
            for var k: usize = 0; k < c->captures.size(); ++k {
                var *cap = c->captures.get(k)
                if cap->name == &null || unwrap!(cap->name)->resolved_decl != d {
                    continue
                }

                by_copy = !cap->by_ptr
            }

            if !by_copy {
                continue
            }

            // `j` in the body may be a copy, which the pointer does not point at.
            f.to.truncate(0)
            keep.push(f)
            scan.cands.push(null_fact_place(f))
        }

        if keep.size() == 0 {
            return out
        }

        var body: *Stmt? = null
        if c->body_block != &null {
            body = c->body_block
        }

        var touched = scan.run_unordered(body, c->body_expr)
        for var i: usize = 0; i < keep.size(); ++i {
            // As at a loop's head: the next call starts from what this one left.
            if null_scan_kept(keep[i].state, touched.flags[i]) {
                out.facts.push(keep[i])
            }
        }

        return out
    }

    fn leave(self) {
        if self._frames.is_empty() {
            return
        }

        var fr = self._frames.remove(self._frames.size() - 1)
        self.env       = fr.env
        self._escapes  = fr.escapes
        self._carriers = fr.carriers
        self.yields    = fr.yields
        while self._loops.size() > fr.loops_base {
            self._loops.pop()
        }

        while self._finallys.size() > 0
            && self._finallys[self._finallys.size() - 1].frame > self._frames.size() {
            self._finallys.pop()
        }

        while self._traps.size() > fr.traps_base {
            self._traps.pop()
        }
    }

    priv fn _loops_base(self) -> usize {
        if self._frames.is_empty() {
            return 0
        }

        return self._frames[self._frames.size() - 1].loops_base
    }

    priv fn _traps_base(self) -> usize {
        if self._frames.is_empty() {
            return 0
        }

        return self._frames[self._frames.size() - 1].traps_base
    }

    /// ## the state

    /// `place` in the arena, as a fact holds it.
    priv fn _kept(self, const place: [*Decl]) -> FrozenList<*Decl> {
        var out: FrozenList<*Decl>
        out.from_vec(const &place, self.sc->ctx)
        return out
    }

    /// `place`'s fact here. An address-taken root is never narrowed, and
    /// unreachable code reads every place as NonNull (nothing runs there).
    fn get(self, place: *[*Decl]) -> NullFact {
        var f = NullFact{}
        f.place = self._kept(*place)
        if place->size() == 0 {
            return f
        }

        f.global = self._shared((*place)[0])
        if self.env.dead {
            f.state = Nullness::NonNull
            return f
        }

        if null_place_atomic(*place) {
            f.why = NullWhy::Atomic
            return f
        }

        var i = null_env_find(&self.env, place)
        if i >= 0 {
            return self.env.facts[i as usize]
        }

        return f
    }

    /// The env merged with `other` (3.1).
    fn join(self, a: *NullEnv, b: *NullEnv) -> NullEnv {
        return null_env_join(a, b)
    }

    /// An env no path reaches.
    fn dead_env(self) -> NullEnv {
        var e = NullEnv{}
        e.dead = true
        return e
    }

    /// `return`, `break`, `continue`, `panic`, a `-> !` call: nothing after
    /// it runs on this path (3.3, early exit).
    fn diverge(self) {
        self.env = self.dead_env()
    }

    /// An expression of type `!` was typed: what it wrote reaches no read after
    /// it, so the binders are good where the other paths left them so.
    fn no_return(self) {
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if null_fact_binds(f) {
                f->state = Nullness::NonNull
            }
        }
    }

    /// `place`, and every path under it, may now hold anything (3.4): it
    /// was passed `@inout`, or a pointer to it was written through. Noted
    /// `why` at `at`. A nullable place with no fact gets a Maybe one, so
    /// the access error names this write rather than the declaration.
    fn weaken(self, place: *[*Decl], why: NullWhy, at: SourceRange) {
        self._lose(place, why, at)
        self._unbind(*place, false, why, at)
    }

    /// weaken(), but for the binders.
    priv fn _lose(self, place: *[*Decl], why: NullWhy, at: SourceRange) {
        if self.env.dead || place->size() == 0 {
            return
        }

        self._repointed(*place)
        null_env_weaken_under(&self.env, place, false, why, at)
        if null_env_find(&self.env, place) < 0
            && null_flow_type_is_nullable(self._place_type(*place)) {
            var f = NullFact{}
            f.place  = self._kept(*place)
            f.why    = why
            f.at     = at
            f.global = self._shared((*place)[0])
            self.env.facts.push(f)
        }
    }

    /// Every path strictly under `place` may now hold anything, `place`
    /// itself not: a call took it as mutable `self` (3.4), which can write
    /// its fields but not make the value itself null.
    fn weaken_inside(self, place: *[*Decl], at: SourceRange, why: NullWhy = NullWhy::MutSelf) {
        if self.env.dead || place->size() == 0 {
            return
        }

        null_env_weaken_under(&self.env, place, true, why, at)
        self._unbind(*place, false, why, at)
    }

    /// The fields `fields` of one of `places` are written (`strict`: only what
    /// is under them, by a mutable `self`), through a pointer or a closure that
    /// carries them all. The null facts of each place go, and the binders
    /// matched in those fields of it.
    priv fn _land(self,
                  places:       *[[*Decl]],
                  const fields: [*Decl],
                  strict:       bool,
                  why:          NullWhy,
                  at:           SourceRange) {
        for var i: usize = 0; !self.env.dead && i < places->size(); ++i {
            var *q = &(*places)[i]
            if strict {
                null_env_weaken_under(&self.env, q, true, NullWhy::MutSelf, at)
            } else if !null_in_element(*q) {
                self._lose(q, why, at)
            }

            self._unbind(
                null_place_in(*q, fields),
                false,
                if (strict) => (NullWhy::MutSelf) else => why,
                at,
                NullBy::Maybe,
            )
        }
    }

    /// `place` (null_loose_place) is written at `at`: the binders matched in
    /// what that may change end. `assign`: it takes a new value, which leaves
    /// what a pointer in it pointed at as it was. `by`: how it is known.
    /// `flat`: _flat, for `assign`. `aim`: where the write by this name
    /// lands, when that is certain (_misses).
    priv fn _unbind(self,
                    const place: [*Decl],
                    assign:      bool,
                    why:         NullWhy,
                    at:          SourceRange,
                    by:          NullBy = NullBy::Name,
                    flat:        bool   = false,
                    const aim:   [*Decl] = []) {
        if self.env.dead || place.size() == 0 || !self._matches || self._told {
            return
        }

        var q = null_place_in(place, self._element)
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if by == NullBy::Maybe && f->via || by == NullBy::Aim && !f->via {
                continue
            }

            if !null_fact_binds(f) {
                continue
            }

            var p = null_fact_place(*f)
            if (null_binder_hit(p, q, assign, flat)
                || by == NullBy::Name && self._hit_in_element(p, q, assign))
                && !(aim.size() > 0 && self._misses(p[p.size() - 1], aim, assign, flat)) {
                self._end(f, why, at)
            }
        }
    }

    /// A write that is certain to land in `aim` leaves the binder `d` alone: each
    /// pointer that `d` was matched through was certain to point at one place, for
    /// which `d` has a fact too (NullFact::via), and none of them is hit. The name
    /// of a pointer given another value since the match leads elsewhere.
    priv fn _misses(self, d: *Decl, const aim: [*Decl], assign: bool, flat: bool) -> bool {
        var q            = null_place_in(aim, self._element)
        var named: usize = 0
        var via:   usize = 0
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if !null_fact_binds(f) || f->place[f->place.size() - 1] != d {
                continue
            }

            var p = null_fact_place(*f)
            if f->via {
                if null_binder_hit(p, q, assign, flat) {
                    return false
                }

                via += 1
            } else if null_place_hops(p, 0, p.size() - 1) {
                named += 1
            }
        }

        return via > 0 && via == named
    }

    /// null_binder_hit of the binder at `p`, which was matched through a pointer
    /// that lies in a list or a tuple, where that may point at another element
    /// of it: after `t.1 = &t.0`, `t.1->state` is `t.0.state`.
    priv fn _hit_in_element(self, const p: [*Decl], const q: [*Decl], assign: bool) -> bool {
        for var i: usize = 0; i < self._escapes.size(); ++i {
            var *e = &self._escapes[i]
            if e->yielded || e->place[0] != p[0] || !null_in_element(e->place) {
                continue
            }

            for var h: usize = 1; h + 1 < p.size(); ++h {
                if p[h] != p[0] {
                    continue
                }

                var at = e->place.copy()
                for var k = h + 1; k < p.size(); ++k {
                    at.push(p[k])
                }

                if null_binder_hit(at, q, assign) {
                    return true
                }
            }
        }

        return false
    }

    /// The binder of `f` may have changed.
    priv fn _end(self, f: *NullFact, why: NullWhy, at: SourceRange) {
        if f->state == Nullness::Maybe {
            return
        }

        f->state = Nullness::Maybe
        f->why   = why
        f->at    = at
        f->guard = false
        self._ended.push(*f)
    }

    /// The type of `x`, a list's as that of its elements.
    priv fn _innermost(self, x: *Expr?) -> *Type? {
        if x == &null {
            return &null
        }

        var *tu = unwrap!(self.tu)
        var *t? = null_flow_through_nullable(peel_ref(x->type_))
        var *e? = tu->container_elem(t)
        while e != &null {
            t = null_flow_through_nullable(e)
            e = tu->container_elem(t)
        }

        return t
    }

    /// `x`, or an element of it, is a record of nothing but pointers and
    /// numbers, which copies and dies as its bytes: a new value of it leaves
    /// what those pointed at.
    priv fn _flat(self, x: *Expr?) -> bool {
        var *tu = unwrap!(self.tu)
        var *t? = self._innermost(x)
        if t == &null || t->is_dependent() {
            return false
        }

        var *rd? = tu->pattern_of(tu->record_decl(t))
        var life = lifecycle_of(self.sc)->facts_of_type(t)
        var own = isa_and_present<StructDecl>(rd)
            || isa_and_present<ClassDecl>(rd)
                && cast<ClassDecl>(unwrap!(rd))->derives_list.size() == 0
        if !own
            || life.trivial_dtor != LifecycleTri::Yes
            || life.trivially_copyable != LifecycleTri::Yes {
            return false
        }

        var fields = PatternSpace(self.sc).instance_fields(rd)
        for var i: usize = 0; i < fields.size(); ++i {
            var *ft? = fields[i]->type_
            if ft == &null {
                return false
            }

            var *c? = canon_unqual(
                null_flow_through_nullable(
                    Substitution(self.sc).member_through(t, ft->canonical),
                ),
            )

            if !isa_and_present<PointerType>(c) && !isa_and_present<BuiltinType>(c) {
                return false
            }
        }

        return true
    }

    /// A new value of `x` changes what the old one (or an element of it) led to:
    /// a class with an `op ->`, which may own that, or hold it. One of nothing
    /// but pointers and numbers (_flat) does neither.
    priv fn _frees(self, x: *Expr?) -> bool {
        var *tu = unwrap!(self.tu)
        var *t? = self._innermost(x)
        if t == &null || t->is_dependent() || tu->record_decl(t) == &null {
            return false
        }

        var arrow: [*Decl]
        unwrap!(self.ml)->lookup(t, DeclName::op_name(TokenKind::OpArrow), &arrow)
        return arrow.size() > 0 && !self._flat(x)
    }

    /// `&e`, typed: `n`, a `*T` to `pointee`. Until a consumer accounts
    /// for the pointer (unescape), it may be kept anywhere, so any call or
    /// unplaced write may write `e`'s place through it (3.4, 3.7). A
    /// `*const T`, which `const &e` makes too, cannot write and is not followed.
    fn address_taken(self, n: *Expressions::UnaryOperatorExpr?, pointee: *Type?) {
        if n == &null || n->const_addr || pointee != &null && canon_has_const(pointee) {
            return
        }

        // `&p->f`: no place, so no fact it could change (what `p` points at is
        // already followed, by the `&` that made `p`).
        var place = null_held_place(unwrap!(self.tu), n->operand)
        if place.size() == 0 {
            return
        }

        self._repointed(place)
        var esc = NullEscape{}
        esc.node  = n
        esc.place = place
        esc.at    = n->range
        self._escapes.push(esc)
    }

    /// The pointer `node` made is accounted for: it was the `@inout`
    /// marker (whose write the call weakens itself) or went to a `*const`.
    fn unescape(self, node: *Expr) {
        var keep: [NullEscape]
        for var i: usize = 0; i < self._escapes.size(); ++i {
            if self._escapes[i].node != node {
                keep.push(self._escapes[i].copy())
            }
        }

        self._escapes = keep
    }

    /// `arg` is an argument to an `@inout` parameter, written with the
    /// marker `marker` (null: unmarked): the callee may write it (3.4).
    /// The marker's pointer goes nowhere else, so it is no escape.
    fn inout_arg(self, arg: *Expr?, marker: *Expr?) {
        if marker != &null {
            self.unescape(marker)
        }

        if arg == &null {
            return
        }

        var place = null_place_of(arg)
        // `bump(&p->n)`: the write lands wherever `p` points.
        if place.size() == 0 {
            self._write_via(arg, false, arg->range)
            return
        }

        self.weaken(&place, NullWhy::Inout, arg->range)
    }

    /// `arg` is passed to a parameter of type `pt`. A `&e` to a `*const`
    /// parameter cannot write `e`: its pointer is no escape.
    fn pass_pointer(self, arg: *Expr?, pt: *Type?) {
        if arg == &null || pt == &null {
            return
        }

        var *c? = null_flow_through_nullable(pt)
        if c == &null || !isa<PointerType>(c) {
            return
        }

        if canon_has_const(cast<PointerType>(c)->pointee) {
            self.consumed(arg)
            return
        }

        // The callee may write what the pointer points at.
        var *x? = null_flow_strip_parens(arg)
        var amp = x != &null
            && isa<Expressions::UnaryOperatorExpr>(x)
            && cast<Expressions::UnaryOperatorExpr>(x)->op_token.kind == TokenKind::OpAmp
        self._unbind(
            if (amp) => (null_loose_place(unwrap!(self.tu), cast<Expressions::UnaryOperatorExpr>(unwrap!(x))->operand))
            else => null_loose_pointee(unwrap!(self.tu), x),
            false,
            NullWhy::Passed,
            unwrap!(arg)->range,
        )

        self._unbind(self._aim(x), false, NullWhy::Passed, unwrap!(arg)->range, NullBy::Aim)
    }

    /// `arg` is given to the parameter `p` of `f` by a call, however the call
    /// is written: unless the parameter only reads it (param_may_write), the
    /// call may write it (3.4). The one answer for every call typing resolves.
    /// An explicit hand-off is a move, which MoveCheck follows.
    fn passed(self, arg: *Expr?, f: *FunctionDecl, p: *ParamDecl?, at: SourceRange) {
        if p == &null || !param_may_write(f, p) || decl_is_cxx_handoff(f) {
            return
        }

        var inside = p->is_self && !null_self_is_nullable(f)
        self.call_writes(
            arg,
            inside,
            if (inside) => (NullWhy::MutSelf) else => NullWhy::Passed,
            at,
        )
    }

    /// A call may write `arg` (`inside`: only the paths under it). A
    /// temporary and a const value hold nothing it can change, and a narrowed
    /// place is given as its value, which the call cannot make null.
    fn call_writes(self, arg: *Expr?, inside: bool, why: NullWhy, at: SourceRange) {
        var *x? = null_flow_strip_parens(arg)
        if x == &null
            || x->value_category == Expr::ValueCategory::RValue
            || x->value_category == Expr::ValueCategory::XValue
            || const_lvalue(x) {
            return
        }

        var place = null_place_of(x)
        if place.size() == 0 { // `(*p).m()`: the write lands wherever `p` points.
            self._write_via(x, inside, at)
        } else if inside || self._as_value(x, &place) {
            self.weaken_inside(&place, at, why)
        } else {
            self.weaken(&place, why, at)
        }
    }

    /// `x` names the nullable `place` and was read as its value (read_value).
    priv fn _as_value(self, x: *Expr, place: *[*Decl]) -> bool {
        return x->type_ != &null
            && !null_flow_type_is_nullable(x->type_)
            && null_flow_type_is_nullable(self._place_type(*place))
    }

    /// The receiver of the method call through `callee`, when it is a place.
    priv fn _receiver_place(self, callee: *ChainExpr) -> [*Decl] {
        var k             = callee->steps.size()
        var none: [*Decl]
        if k == 0 || callee->steps.get(k - 1)->access_kind != ChainExpr::AccessKind::Dot {
            return none
        }

        return if (k == 1) => (null_place_of(callee->base)) else => null_chain_place(callee, k - 2)
    }

    /// The call `callee` (a chain whose last step is the method `f`, taking a
    /// mutable `self`) may write any field of its receiver (3.4): every
    /// path under the receiver's place is Maybe after it, and the place
    /// itself when `f` extends the nullable. A receiver that is no place
    /// (`(*p).m()`, `p->m()`) is wherever a pointer points.
    fn mutable_self_call(self, callee: *ChainExpr?, f: *Decl?, at: SourceRange) {
        if callee == &null || callee->steps.size() == 0 {
            return
        }

        var inside = !null_self_is_nullable(f)
        var place  = self._receiver_place(callee)
        if place.size() > 0 {
            if inside {
                self.weaken_inside(&place, at)
            } else {
                self.weaken(&place, NullWhy::Passed, at)
            }

            return
        }

        var aim = self._reached_by(unwrap!(callee), callee->steps.size() - 1)
        self._unbind(
            null_loose_receiver(unwrap!(self.tu), callee),
            false,
            NullWhy::MutSelf,
            at,
            NullBy::Name,
            false,
            aim,
        )

        self._unbind(aim, false, NullWhy::MutSelf, at, NullBy::Aim)

        var k = callee->steps.size()
        // `p->m()`: the receiver is what `p` points at; `(*p).m()` likewise.
        if k == 1 && callee->steps.get(0)->access_kind == ChainExpr::AccessKind::Arrow {
            var th = self._via(callee->base)
            if !th.known {
                self.write_through(th.placed)
            }

            self._land(&th.places, [], inside, NullWhy::Through, at)
            return
        }

        if k == 1 {
            self._write_via(callee->base, inside, at)
            return
        }

        // `p->f.m()`: the field of what `p` carries, too.
        var fields = null_fields_behind(unwrap!(self.tu), callee)
        var th     = self._through(callee)
        self.write_through()
        if fields.size() == 0 { // behind a second pointer.
            return
        }

        if self._inside(null_root_decl(callee)) {
            fields = []
        }

        var places: [[*Decl]]
        for var i: usize = 0; i < th.places.size(); ++i {
            places.push(null_place_in(th.places[i], fields))
        }

        self._land(&places, [], inside, NullWhy::Through, at)
    }

    /// `callee` is a value and a member of it, not a `T::m` or a bare name.
    priv fn _on_value(self, callee: *Expr?) -> bool {
        if callee == &null || !isa<ChainExpr>(callee) {
            return false
        }

        var *c = cast<ChainExpr>(callee)
        return c->steps.size() > 0
            && c->steps.get(c->steps.size() - 1)->access_kind != ChainExpr::AccessKind::ColonColon
    }

    /// The call `n` waits for an instance to pick one of `cands` (`recv`:
    /// `self` is no argument of it): an argument is written unless each of
    /// them only reads it, and so is the receiver.
    fn deferred_call(self, n: *Expressions::CallExpr, cands: *[*Decl], recv: bool) {
        var *callee? = null_flow_strip_parens(n->callee)
        for var k: usize = 0; k < cands->size(); ++k {
            var *d = (*cands)[k]
            if !isa<FunctionDecl>(d) {
                continue
            }

            var *f = cast<FunctionDecl>(d)
            for var i: usize = 0; i < n->args.size(); ++i {
                var *a  = n->args[i]
                var *v? = named_call_arg_value(a)
                if v == &null && !past_expansion(n->args, i) {
                    self.passed(a, f, null_param_at(f, i, recv), a->range)
                } else if null_arg_writes(d, n->args, i, v != &null, recv) {
                    self.call_writes(
                        if (v != &null) => (unwrap!(v)) else => a,
                        false,
                        NullWhy::Passed,
                        a->range,
                    )
                }
            }

            if self._on_value(callee) && f->is_method() && !null_scan_const_method(d) {
                self.mutable_self_call(cast<ChainExpr>(unwrap!(callee)), d, n->range)
            }
        }
    }

    /// The call of `f` (null: none) that typing resolved at `at`, where no call
    /// is written (a cast, an implicit conversion, a subscript, an f-string's
    /// hole), ran on `operand`. The library's own operators reach no global of
    /// the program and keep no pointer.
    fn implied_call(self, f: *Decl?, operand: *Expr, at: SourceRange) {
        if f == &null {
            return
        }

        self.operator_call(f, operand, at)
        if !decl_in_library(f) {
            self.after_call(at)
        }
    }

    /// `e`, whose type a generic body does not know, is formatted by what its
    /// instance's type declares, which may take a mutable `self`.
    fn formatted_later(self, e: *Expr) {
        if null_place_of(e).size() > 0 {
            self.call_writes(e, true, NullWhy::MutSelf, e->range)
        }

        self.after_call(e->range)
    }

    /// `e` is converted by the `op as` `f`. A call does so once its arguments
    /// are typed, and in the order written.
    fn converted(self, e: *Expr, f: *Decl?) {
        self._ran_first(e, f, e->range)
    }

    /// The form of `s`, a receiver in `whole`, is settled: what it calls runs
    /// before the arguments, which are typed by then.
    fn receiver_settled(self, s: *Expressions::SubscriptExpr, whole: *Expr?) {
        self._element = self._handed_out(s, self._chain_from(whole, s))
        self._ran_first(s->base, s->resolved_op, s->range)
        self._element = []
    }

    /// The chain in `whole` that starts with `s`, or null.
    priv fn _chain_from(self, whole: *Expr?, s: *Expressions::SubscriptExpr) -> *ChainExpr? {
        var *x? = null_flow_strip_parens(whole)
        while x != &null {
            var *sub? = subscript_of(x)
            if sub != &null {
                x = null_flow_strip_parens(sub->base)
                continue
            }

            if !isa<ChainExpr>(x) {
                return &null
            }

            var *c = cast<ChainExpr>(x)
            if subscript_of(c->base) == s {
                return c
            }

            x = null_flow_strip_parens(c->base)
        }

        return &null
    }

    /// What a list's `op []` lets its caller write, for the `s` that `c` (null:
    /// no chain) starts with: the element and the fields `c` names of it. Its
    /// steps are typed. Nothing for what is no list.
    priv fn _handed_out(self, s: *Expressions::SubscriptExpr, c: *ChainExpr?) -> [*Decl] {
        var *tu          = unwrap!(self.tu)
        var *d?          = null_list_element(tu, s)
        var out: [*Decl]
        if d == &null {
            return out
        }

        out.push(unwrap!(d))
        if c == &null || s->type_ == &null || tu->is_slice(peel_ref(s->type_)) {
            return out // a range: its fields are no element's.
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *f? = null_step_field(c->steps.get(i))
            if f == &null {
                break
            }

            out.push(unwrap!(f))
        }

        return out
    }

    /// implied_call of the `op []` of `s`, which `c` starts with, or no chain.
    fn subscripted(self, s: *Expressions::SubscriptExpr, c: *ChainExpr? = null) {
        self._element = self._handed_out(s, c)
        self._told = self._element.size() > 0
            && s->place_ctx == Expressions::PlaceCtx::Write as u8
            && decl_in_library(s->resolved_op)
        self.implied_call(s->resolved_op, s->base, s->range)
        self._element = []
        self._told    = false
    }

    /// The chain `c` is about to be typed. The `op []` of a subscript it starts
    /// with waits for its steps, which say what is written (chain_typed).
    /// Returns what chain_typed takes back.
    fn chain_begins(self, c: *ChainExpr) -> *Expressions::SubscriptExpr? {
        var *was? = self._over
        var *s?   = subscript_of(c->base)
        if s != &null {
            self._over = s
        }

        return was
    }

    /// `s`, typed here, is what the chain being typed starts with.
    fn starts_chain(self, s: *Expressions::SubscriptExpr) -> bool {
        if self._over != s {
            return false
        }

        self._over = &null
        return true
    }

    /// `c` is typed; `was` is what chain_begins returned for it.
    fn chain_typed(self, c: *ChainExpr, was: *Expressions::SubscriptExpr?) {
        var *s? = subscript_of(c->base)
        if s != &null && self._over == &null {
            self.subscripted(unwrap!(s), c)
        }

        self._over = was
    }

    /// implied_call, for a call at `at` that typing resolves late: a value read
    /// after `at` in the source, but typed before this, is read once `f` ran.
    priv fn _ran_first(self, e: *Expr, f: *Decl?, at: SourceRange) {
        self.implied_call(f, e, at)
        if f == &null || self.env.dead {
            return
        }

        self._read_early(e, unwrap!(f), at)
        var c = NullConv{}
        c.shared = !decl_in_library(f)
        c.at     = at
        c.reads  = self._read_list.size() as u64
        if !null_scan_const_method(f) {
            c.place = null_place_of(e)
        }

        if c.place.size() == 0 && !c.shared {
            return
        }

        var i = self._used.size()
        while i > 0 && self._used[i - 1].range.start > at.start {
            i = i - 1
            var h = self._used[i].copy()
            if h.e != &null && !unwrap!(h.e)->is_poisoned() && self._unproven_by(&c, &h.fact, h.range) {
                self._refuse_at(unwrap!(h.e), h.range, self._as_written(h.fact, &c), &null)
            }
        }

        self._convs.push(c)
    }

    /// _ran_first, for the binders: one `f` may have changed is refused where
    /// it is read after `at`. A vector's own `op []=` only hands out an
    /// element.
    priv fn _read_early(self, e: *Expr, f: *Decl, at: SourceRange) {
        var *tu    = unwrap!(self.tu)
        var lib    = decl_in_library(f)
        var *held? = tu->as_value(null_flow_through_nullable(e->type_))
        if !self._matches || lib && tu->is_vector_like(held) {
            return
        }

        var from = self._uses.size()
        while from > 0 && at.end <= unwrap!(self._uses[from - 1].e)->range.start {
            from = from - 1
        }

        var place: [*Decl]
        if !null_scan_const_method(f) {
            place = null_loose_place(unwrap!(self.tu), e)
        }

        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *b = &self.env.facts[i]
            if b->state == Nullness::Maybe
                && null_fact_binds(b)
                && (!lib && b->global
                    || place.size() > 0 && null_binder_hit(null_fact_place(*b), place, false))
                && self._refuse_first(b, from, self._uses.size()) {
                b->state = Nullness::NonNull
            }
        }
    }

    /// The receiver of step `i` of `c`, its base and the steps before, is
    /// converted by the `op as` `f` (MemberLookup::ConversionHop).
    fn hop_converted(self, c: *ChainExpr, i: usize, f: *Decl) {
        if !isa<FunctionDecl>(f) || null_scan_const_method(f) {
            return
        }

        var place = if (i == 0) => (null_place_of(c->base)) else => null_chain_place(c, i - 1)
        if place.size() == 0 {
            self.write_through()
        } else {
            self.weaken_inside(&place, c->range)
        }

        if !decl_in_library(f) {
            self.after_call(c->range)
        }
    }

    /// The read at `r` of `f`'s place, which `f` proves, comes after the
    /// conversion `c` in the source, and no test in between proves it again.
    priv fn _unproven_by(self, c: *NullConv, f: *NullFact, r: SourceRange) -> bool {
        return c->at.end <= r.start
            && (c->shared && f->global
                || c->place.size() > 0
                    && f->place.size() > c->place.size()
                    && null_fact_under(f, &c->place))
            && !(f->at.is_valid() && c->at.end <= f->at.start && r.start > f->at.start)
    }

    priv fn _as_written(self, f_in: NullFact, c: *NullConv) -> NullFact {
        var f = f_in
        f.state = Nullness::Maybe
        f.why = if (c->place.size() > 0 && null_fact_under(&f, &c->place)) => (NullWhy::MutSelf)
                else => NullWhy::Called
        f.at = c->at
        return f
    }

    /// The value of the place of `f` is read by `x`, at `r`; `reads` reads were
    /// recorded before it. False, and reported, when a conversion written
    /// before it and typed since may have changed it (converted).
    priv fn _ordered(self, x: *Expr, r: SourceRange, f: *NullFact, reads: u64) -> bool {
        for var i: usize = 0; i < self._convs.size(); ++i {
            var *c = &self._convs[i]
            if c->reads > reads && self._unproven_by(c, f, r) {
                self._refuse_at(x, r, self._as_written(*f, c), &null)
                return false
            }
        }

        var h = NullHeld{}
        h.e     = x
        h.range = r
        h.fact  = *f
        self._used.push(h)
        return true
    }

    /// `for x in iterable` is about to run its loop: the `op in`, or the C++
    /// `begin`, `f` (null: neither) runs on the iterable. The loop's head
    /// drops what any call may write, a generator's resumption included
    /// (loop_enter). A generator the iterable makes ends with the loop, so
    /// what it keeps goes no further (generator_made).
    fn iterated(self, iterable: *Expr, f: *Decl?, at: SourceRange) {
        if f != &null && isa<FunctionDecl>(f) && cast<FunctionDecl>(f)->params.size() > 0 {
            var *fd = cast<FunctionDecl>(f)
            self.passed(iterable, fd, fd->params[0], at)
        }

        self.consumed(iterable)
    }

    /// The call `n` is typed. When it makes a generator, none of the body has
    /// run: the generator keeps a pointer to each argument it may write, and
    /// to its receiver, and runs whenever it is resumed. An escape, until a
    /// `for` over the call itself accounts for it (iterated).
    fn generator_made(self, n: *Expressions::CallExpr) {
        var *d? = callee_decl(n)
        if d == &null
            || !isa<FunctionDecl>(d)
            || !unwrap!(self.tu)->is_generator_return(cast<FunctionDecl>(d)->return_type) {
            return
        }

        var *f       = cast<FunctionDecl>(d)
        var *callee? = null_flow_strip_parens(n->callee)
        var recv     = self._on_value(callee)
        if recv && f->is_method() && !null_scan_const_method(f) {
            self._keep(n, self._receiver_place(cast<ChainExpr>(unwrap!(callee))), !null_self_is_nullable(f))
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a  = n->args[i]
            var *v? = named_call_arg_value(a)
            var *x  = if (v != &null) => (unwrap!(v)) else => a
            if !null_arg_writes(f, n->args, i, v != &null, recv) {
                continue
            }

            var *p?  = null_param_at(f, i, recv)
            var *mk? = mode_marker_like(x)
            self._keep(
                n,
                null_place_of(if (mk != &null) => (unwrap!(mk)) else => x),
                p != &null && p->is_self && !null_self_is_nullable(f),
            )
        }
    }

    /// `node` holds a pointer to `place` (`inside`: written only under it).
    priv fn _keep(self, node: *Expr, const place: [*Decl], inside: bool, yielded: bool = false) {
        if place.size() == 0 {
            return
        }

        var esc = NullEscape{}
        esc.node    = node
        esc.place   = place.copy()
        esc.at      = node->range
        esc.inside  = inside
        esc.yielded = yielded
        self._escapes.push(esc)
    }

    /// The function is suspended at `at`: by an `await`, or a `yield` that hands
    /// `value` over, by its address when it names storage. Until it resumes
    /// the caller may write what it was handed, its `self` and its `@inout`
    /// arguments, and whatever any call may. Whether it does is not known, and
    /// a binder is ended only by a write the source shows.
    fn suspended(self, value: *Expr?, at: SourceRange) {
        if self.env.dead {
            return
        }

        if value != &null && !const_lvalue(value) {
            self._keep(
                unwrap!(value),
                null_place_of(value),
                !null_flow_type_is_nullable(self.yields),
                true,
            )
        }

        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if f->place.size() > 0
                && f->state != Nullness::Maybe
                && !null_fact_binds(f)
                && (f->global || null_shared_with_caller(f->place[0])) {
                f->state = Nullness::Maybe
                f->why   = NullWhy::Suspended
                f->at    = at
            }
        }

        self.write_through(true)
    }

    /// ## match binders

    /// The places `scrutinee` is read from: the one it names, by the pointer
    /// where it names one, and for a binder of an enclosing match, what that one
    /// was matched in. None for a value the match copies (match_in_place), which
    /// nothing else can write. With `via`, instead what the pointers it goes
    /// through point at, where that was certain as its match began.
    priv fn _matched_in(self, scrutinee: *Expr?, via: bool) -> [[*Decl]] {
        var out: [[*Decl]]
        var *x?            = null_flow_strip_parens(scrutinee)
        if x == &null {
            return out
        }

        if isa<TupleLiteralExpr>(x) { // read element by element, never built.
            var *t = cast<TupleLiteralExpr>(x)
            for var i: usize = 0; i < t->elements.size(); ++i {
                var one = self._matched_in(t->elements[i], via)
                null_places_union(&out, &one)
            }

            return out
        }

        // A nullable is matched as its inner type, once `null` is answered.
        var *vt?  = null_flow_through_nullable(peel_ref(x->type_))
        var place = null_loose_place(unwrap!(self.tu), x)
        if place.size() == 0 || !match_in_place(unwrap!(x), vt) {
            return out
        }

        if self._bound.count(place[0] as usize as u64) != 0 {
            for var i: usize = 0; i < self.env.facts.size(); ++i {
                var *f = &self.env.facts[i]
                if !null_fact_binds(f)
                    || f->via != via
                    || f->place[f->place.size() - 1] != place[0] {
                    continue
                }

                var under = null_fact_place(*f)
                for var j: usize = 1; j < place.size(); ++j {
                    under.push(
                        if (place[j] == place[0]) => under[0] else => place[j],
                    )
                }

                out.push(under)
            }
        }

        if via {
            place = self._aim_of(unwrap!(x))
        }

        if place.size() > 0 && !null_fixed_place(place) {
            out.push(place)
        }

        return out
    }

    /// What the pointers in `x`, a scrutinee, point at (_certain), as it was the
    /// first time this was asked: its match begins there. Empty for a place no
    /// pointer leads to.
    priv fn _aim_of(self, x: *Expr) -> [*Decl] {
        var it = self._aims.find(x as usize as u64)
        if it != self._aims.end() {
            return self._aim_list[((it->second) as usize)].copy()
        }

        var out: [*Decl]
        if null_place_of(x).size() == 0 {
            out = self._certain(x)
        }

        self._aims[x as usize as u64] = (self._aim_list.size() as u64)
        self._aim_list.push(out.copy())
        return out
    }

    /// The facts that say whether a guard wrote what `scrutinee` names, each
    /// NonNull: one for each place it is read from and, of a record, one for
    /// each field, as a struct pattern may bind another field than the guard
    /// wrote, as deep as the patterns of `cases` go. Each is that of a binder
    /// no arm has, the place's own root.
    priv fn _marks(self,
                   scrutinee: *Expr?,
                   cases:     *FrozenList<Statements::MatchCase>) -> [NullFact] {
        var out: [NullFact]
        var *x?             = null_flow_strip_parens(scrutinee)
        if x != &null && isa<TupleLiteralExpr>(x) {
            var *t = cast<TupleLiteralExpr>(x)
            for var i: usize = 0; i < t->elements.size(); ++i {
                var one = self._marks(t->elements[i], cases)
                for var j: usize = 0; j < one.size(); ++j {
                    out.push(one[j])
                }
            }

            return out
        }

        var from = self._matched_in(scrutinee, true)
        var vias = from.size()
        var own  = self._matched_in(scrutinee, false)
        for var i: usize = 0; i < own.size(); ++i {
            from.push(own[i].copy())
        }

        if from.size() == 0 {
            return out
        }

        var deep: usize = 0
        for var i: usize = 0; i < cases->size(); ++i {
            var *mc = cases->get(i)
            for var j: usize = 0; j < mc->patterns.size(); ++j {
                var one = null_pattern_depth(mc->patterns[j])
                if one > deep {
                    deep = one
                }
            }
        }

        for var i: usize = 0; i < from.size(); ++i {
            self._mark(from[i], unwrap!(x)->type_, deep, i < vias, &out)
        }

        return out
    }

    /// _marks of the place `at`, of type `t`, and of its fields, `deep` levels.
    priv fn _mark(self, const at: [*Decl], t: *Type?, deep: usize, via: bool, out: *[NullFact]) {
        out->push(self._binding(at, at[0], Nullness::NonNull, via))
        var *rt? = null_flow_through_nullable(peel_ref(t))
        // An instance's own declaration lists no fields.
        var *rd? = unwrap!(self.tu)->pattern_of(unwrap!(self.tu)->record_decl(rt))
        if deep == 0 || !isa_and_present<StructDecl>(rd) && !isa_and_present<ClassDecl>(rd) {
            return
        }

        var fields = PatternSpace(self.sc).instance_fields(rd)
        for var i: usize = 0; i < fields.size(); ++i {
            var *ft?  = fields[i]->type_
            var under = at.copy()
            under.push(fields[i])
            self._mark(
                under,
                if (ft != &null) => (Substitution(self.sc).member_through(
                    rt,
                    ft->canonical,
                ))
                else => &null,
                deep - 1,
                via,
                out,
            )
        }
    }

    /// The state `entry` that the arms of a match on `scrutinee` start from:
    /// what was matched, in place, and no guard ran yet (_marks). What the
    /// guards of an earlier match on the same place did says nothing about
    /// this one.
    fn match_enter(self,
                   scrutinee: *Expr?,
                   cases:     *FrozenList<Statements::MatchCase>,
                   entry:     *NullEnv) {
        var guarded = false
        for var i: usize = 0; i < cases->size() && !guarded; ++i {
            guarded = cases->get(i)->guard != &null
        }

        if entry->dead || !guarded && !self._matches {
            return
        }

        // The marks lie in `entry` in this order, so each search starts after
        // the last hit.
        var marks       = self._marks(scrutinee, cases)
        var next: usize = 0
        for var i: usize = 0; i < marks.size(); ++i {
            var k = null_env_find_same(entry, &marks[i], next)
            if k < 0 {
                if guarded {
                    entry->facts.push(marks[i])
                    self._matches = true
                }

                continue
            }

            var old = entry->facts[k as usize]
            if old.state == Nullness::Maybe {
                self._wiped.push(old)
            }

            // One matched by its name as well is followed as that.
            marks[i].via             = marks[i].via && old.via
            entry->facts[k as usize] = marks[i]
            self._matches            = true
            next                     = (k as usize) + 1
        }
    }

    /// An arm's body begins. The marks (_marks) say what a guard wrote to the
    /// arms after it, which start from another state, so the body goes on without
    /// them. Those in a guard stay, as the match around it may have made them.
    fn arm_entered(self) {
        var any = false
        for var i: usize = 0; self.guards == 0 && i < self.env.facts.size() && !any; ++i {
            var *f = &self.env.facts[i]
            any = null_fact_binds(f) && null_fact_marks(f)
        }

        if !any {
            return
        }

        var keep: [NullFact]
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if !null_fact_binds(f) || !null_fact_marks(f) {
                keep.push(*f)
            }
        }

        self.env.facts = keep
    }

    /// How much match_enter() forgot so far: what unwipe() repeats starts here.
    fn wipes(self) -> usize {
        return self._wiped.size()
    }

    /// `ran` is the state a guard left, typed from `since` (wipes) on: what the
    /// matches inside it forgot was written before they ran.
    fn unwipe(self, ran: *NullEnv, since: usize) {
        for var i = since; i < self._wiped.size(); ++i {
            null_env_end(ran, &self._wiped[i])
        }
    }

    /// The marks (_marks) of what the guard that left `ran` may have written of
    /// `scrutinee`.
    fn guard_wrote(self,
                   scrutinee: *Expr?,
                   cases:     *FrozenList<Statements::MatchCase>,
                   ran:       *NullEnv) -> [NullFact] {
        var wrote: [NullFact]
        var marks             = self._marks(scrutinee, cases)
        var next:  usize      = 0
        for var i: usize = 0; i < marks.size(); ++i {
            var k = null_env_find_same(ran, &marks[i], next)
            if k < 0 {
                continue
            }

            next = (k as usize) + 1
            if ran->facts[k as usize].state == Nullness::Maybe {
                wrote.push(ran->facts[k as usize])
            }
        }

        return wrote
    }

    /// A guard may have written `wrote` (guard_wrote): the binders bound next
    /// (bind_arm) are of an arm reached after it.
    fn after_guard(self, wrote: *[NullFact]) {
        var next: usize = 0
        for var i: usize = 0; i < wrote->size(); ++i {
            next = null_env_put(&self.env, (*wrote)[i], next)
        }
    }

    /// The fact of the binder `d` in the place `from`.
    priv fn _binding(self,
                     const from: [*Decl],
                     d:          *Decl,
                     state:      Nullness,
                     via:        bool     = false) -> NullFact {
        var place = from.copy()
        place.push(d)
        var f = NullFact{}
        f.via    = via
        f.place  = self._kept(place)
        f.state  = state
        f.global = self._shared(from[0])
        return f
    }

    /// The binders of the arm `mc` are typed: each one that reads `scrutinee`
    /// in place holds what was matched, and none does once an earlier guard may
    /// have written it. A `var` one is copied after the arm's own guard, so it
    /// is read in place until that is typed (guard_left), unless its copy is
    /// taken before (BinderBorrow::binder_kept).
    fn bind_arm(self, scrutinee: *Expr?, mc: *Statements::MatchCase) {
        if self.env.dead {
            return
        }

        for var i: usize = 0; i < mc->patterns.size(); ++i {
            self._bind_pattern(mc->patterns[i], scrutinee, mc, [])
        }
    }

    /// The arm of `mc` is entered from its guard. A binder the guard may have
    /// changed is marked so, for the error to name the guard; a good one that
    /// is a copy is followed no further.
    fn guard_left(self, mc: *Statements::MatchCase) {
        var scan = NullBinderScan()
        for var i: usize = 0; i < mc->patterns.size(); ++i {
            scan.scan(mc->patterns[i])
        }

        if scan.found.size() == 0 {
            return
        }

        var keep: [NullFact]
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var f = self.env.facts[i]
            var *vd? = if (null_fact_binds(&f)) => dyn_cast<VariableDecl>(
                           f.place[f.place.size() - 1],
                       )
                       else => &null
            if vd == &null || !(unwrap!(vd) in scan.found) {
                keep.push(f)
                continue
            }

            f.guard = f.state == Nullness::Maybe
            if f.guard || binder_in_place(unwrap!(self.tu), mc, unwrap!(vd)) {
                keep.push(f)
            }
        }

        self.env.facts = keep
    }

    /// What the guards before this arm did (_marks) to the part of `from` that
    /// `path` leads to, as far as there is a mark along it.
    priv fn _left_by_guards(self, const from: [*Decl], const path: [*Decl]) -> NullFact {
        var left  = self._binding(from, from[0], Nullness::NonNull)
        var k     = null_env_find_same(&self.env, &left)
        var under = from.copy()
        for var i: usize = 0; i < path.size(); ++i {
            under.push(path[i])
            var part = self._binding(under, from[0], Nullness::NonNull)
            var own  = null_env_find_same(&self.env, &part)
            if own < 0 {
                break
            }

            k = own
        }

        return if (k >= 0) => self.env.facts[k as usize] else => left
    }

    /// `path`: the fields of `scrutinee` that the struct patterns around `p`
    /// go through, so a write to another field ends no binder of `p`.
    priv fn _bind_pattern(self,
                          p:          *AstPattern?,
                          scrutinee:  *Expr?,
                          mc:         *Statements::MatchCase,
                          const path: [*Decl]) {
        if p == &null {
            return
        }

        if isa<AlternationPattern>(p) {
            var *a = cast<AlternationPattern>(p)
            for var i: usize = 0; i < a->alternatives.size(); ++i {
                self._bind_pattern(a->alternatives[i], scrutinee, mc, path)
            }

            return
        }

        if (isa_and_present<StructDecl>(p->resolved_decl)
            || isa_and_present<ClassDecl>(p->resolved_decl))
            && isa<ConstructorPattern>(p) {
            var *c = cast<ConstructorPattern>(p)
            for var i: usize = 0; i < c->subpatterns.size(); ++i {
                var *sp = c->subpatterns[i]
                if !is_null_addr(sp) && sp->field_decl != &null {
                    var under = path.copy()
                    under.push(unwrap!(sp->field_decl))
                    self._bind_pattern(sp, scrutinee, mc, under)
                }
            }

            return
        }

        var *x? = null_flow_strip_parens(scrutinee)
        if x != &null && isa<TupleLiteralExpr>(x) && isa<TupleDestructurePattern>(p) {
            var *t  = cast<TupleLiteralExpr>(x)
            var *tp = cast<TupleDestructurePattern>(p)
            if t->elements.size() == tp->elements.size() {
                for var i: usize = 0; i < tp->elements.size(); ++i {
                    self._bind_pattern(tp->elements[i], t->elements[i], mc, [])
                }

                return
            }
        }

        if isa<TupleDestructurePattern>(p) {
            var *tp = cast<TupleDestructurePattern>(p)
            var *rd? = dyn_cast_if_present<StructDecl>(
                self.sc->tuple_pattern(tp->elements.size()),
            )

            if rd != &null {
                for var i: usize = 0; i < tp->elements.size(); ++i {
                    var under = path.copy()
                    under.push(rd->fields[i])
                    self._bind_pattern(tp->elements[i], scrutinee, mc, under)
                }

                return
            }
        }

        var scan = NullBinderScan()
        scan.scan(p)
        if x == &null || scan.found.size() == 0 {
            return
        }

        self._bind_in(scan.found, unwrap!(x), mc, path, true)
        self._bind_in(scan.found, unwrap!(x), mc, path, false)
    }

    /// The binders `found` of a pattern of `mc` get their facts in each place
    /// `x` is matched in (_matched_in, `via` and all), under `path`.
    priv fn _bind_in(self,
                     const found: [*VariableDecl],
                     x:           *Expr,
                     mc:          *Statements::MatchCase,
                     const path:  [*Decl],
                     via:         bool) {
        var from = self._matched_in(x, via)
        for var i: usize = 0; i < from.size(); ++i {
            var left = self._left_by_guards(from[i], path)
            var at   = null_place_in(from[i], path)
            // The binder holds the one value that was read, not the place.
            if null_place_atomic(at) {
                continue
            }

            for var j: usize = 0; j < found.size(); ++j {
                var *vd = found[j]
                if binder_sizeless(unwrap!(self.tu), vd)
                    || left.state == Nullness::NonNull
                        && !binder_in_place(unwrap!(self.tu), mc, vd)
                        && (mc->guard == &null || binder_kept(unwrap!(self.tu), mc, vd)) {
                    continue
                }

                var f = self._binding(at, vd, left.state, via)
                f.why   = left.why
                f.at    = left.at
                f.guard = left.state == Nullness::Maybe
                null_env_put(&self.env, f)
                self._matches = true
                if self._bound.count(vd as usize as u64) == 0 {
                    self._bound[vd as usize as u64] = self._bound_to.size() as u64
                    self._bound_to.push(x)
                }
            }
        }
    }

    /// `e` was read before what follows it was typed, and is used after it: a
    /// receiver or an operand that a later argument of the same call may have
    /// changed, what a `for` walks. A value that copies was taken when read.
    fn still_bound(self, e: *Expr?) {
        var *x? = null_flow_strip_parens(e)
        if x == &null || x->is_poisoned() || self._bound.empty() {
            return
        }

        if x->type_ != &null && binder_copies(unwrap!(self.tu), x->type_) {
            return
        }

        self._binder_read(x, null_root_decl(x))
    }

    /// `x` reads the variable `d`: when that is a binder, what it names must
    /// be what its arm matched, here and wherever this code runs again
    /// (_uses). In a closure it is the binder as the closure was made.
    priv fn _binder_read(self, x: *Expr, d: *Decl?) {
        if d == &null || self.env.dead || self._bound.count(d as usize as u64) == 0 {
            return
        }

        var stale = NullFact{}
        var known = self._note_binder(&self.env, x, unwrap!(d), &stale)
        for var k = self._frames.size(); !known && k > 0; --k {
            var *fr = &self._frames[k - 1]
            if fr->closure == &null {
                break
            }

            known = self._note_binder(&fr->env, x, unwrap!(d), &stale)
        }

        if stale.state == Nullness::Maybe && stale.place.size() > 0 {
            self._refuse_binder(x, &stale)
        }
    }

    /// The facts `env` has of the binder `d`, which `x` reads: a good one is
    /// noted, a changed one is `stale` and good again, so that one write is
    /// one error. False: it has none.
    priv fn _note_binder(self, env: *NullEnv, x: *Expr, d: *Decl, stale: *NullFact) -> bool {
        var known = false
        for var i: usize = 0; i < env->facts.size(); ++i {
            var *f = &env->facts[i]
            if !null_fact_binds(f) || f->place[f->place.size() - 1] != d {
                continue
            }

            known = true
            if f->state == Nullness::Maybe {
                *stale   = *f
                f->state = Nullness::NonNull
                continue
            }

            var u = NullUse{}
            u.e    = x
            u.fact = *f
            self._uses.push(u)
        }

        return known
    }

    /// What the binder `vd` was matched in, as written. `place` is the place
    /// of its fact, `vd` left out: rooted at another variable than the
    /// scrutinee `vd` was matched in, it is that of the outer match whose
    /// binder that scrutinee names, or what a pointer in it points at.
    priv fn _matched_name(self, vd: *VariableDecl, const place: [*Decl]) -> string {
        var *e = self._bound_to[(self._bound.lookup(vd as usize as u64)) as usize]
        var n   = null_loose_place(unwrap!(self.tu), e).size()
        var *d? = null_root_decl(e)
        while d != &null && d != place[0] && self._bound.count(d as usize as u64) != 0 {
            e = self._bound_to[(self._bound.lookup(d as usize as u64)) as usize]
            n = place.size()
            d = null_root_decl(e)
        }

        var s = unwrap!(self.tu)->spelled(e)
        if d != place[0] || "\n" in s {
            return self._loose_name(place)
        }

        for var i = n; i < place.size(); ++i { // under a record pattern.
            s += f".{self._part_name(place[i])}"
        }

        return s
    }

    /// The field `d` as a chain names it: an element of a tuple by its number.
    priv fn _part_name(self, d: *Decl) -> string {
        if null_element_arity(d) > 0 {
            return f"{cast<FieldDecl>(d)->index}"
        }

        return unwrap!(self.tu)->decl_name(d)
    }

    /// `x` reads the binder of `f` after the change `f` notes.
    priv fn _refuse_binder(self, x: *Expr, f: *NullFact) {
        var place = null_fact_place(*f)
        var *vd   = cast<VariableDecl>(place[place.size() - 1])
        place.pop()
        var pl  = self._matched_name(vd, place)
        var how = f"'{pl}' may be changed here"
        if f->why == NullWhy::Called {
            how = f"'{pl}' is global: this call may change it"
        } else if f->why == NullWhy::Escaped {
            how = f"a pointer to '{pl}' is taken here; any call after it, or a write through it, may change '{pl}'"
        } else if !f->at.is_valid() {
            how = if (f->global) => (f"'{pl}' is global: any call may change it") else => ""
        }

        refuse_changed_binder(self.sc, x, vd, pl, how, f->at, f->guard)
    }

    /// The first read from `uses` to `uses_end` of the binder that `f` says is
    /// changed runs after the change. One write is one error, so a read
    /// already refused answers for it. False: nothing reads it there.
    priv fn _refuse_first(self, f: *NullFact, uses: usize, uses_end: usize) -> bool {
        for var i = uses; i < uses_end; ++i {
            var *u = &self._uses[i]
            if !null_fact_same_place(&u->fact, f) {
                continue
            }

            var *x = unwrap!(u->e)
            if !x->is_poisoned() {
                self._refuse_binder(x, f)
            }

            return true
        }

        return false
    }

    /// `place` (null_loose_place), as written.
    priv fn _loose_name(self, const place: [*Decl]) -> string {
        var s = ""
        for var i: usize = 0; i < place.size(); ++i {
            if i > 0 && place[i] == place[0] {
                s = f"(*{s})"
                continue
            }

            if isa<StructDecl>(place[i]) { // some element (null_list_element).
                continue
            }

            if i > 0 && null_element_arity(place[i]) == TUPLE_MAX_ARITY {
                s += f"[{self._part_name(place[i])}]"
                continue
            }

            if i > 0 {
                s += "."
            }

            s += self._part_name(place[i])
        }

        return s
    }

    /// ## aliases (3.7)

    /// The carriers, as the null facts ask for them: one that carries no place
    /// but elements writes where nothing says (NullThrough).
    priv fn _null_carriers(self) -> [NullCarrier] {
        var out: [NullCarrier]
        for var i: usize = 0; i < self._carriers.size(); ++i {
            var c = self._carriers[i].copy()
            c.places = []
            for var j: usize = 0; j < self._carriers[i].places.size(); ++j {
                if !null_in_element(self._carriers[i].places[j]) {
                    c.places.push(self._carriers[i].places[j].copy())
                }
            }

            if c.places.size() > 0 {
                out.push(c)
            }
        }

        return out
    }

    /// The places the typed value `e` carries: `&place` (unless it is a
    /// `*const`), a carrier's name, a closure that captures by pointer, the
    /// arms of an if-expression, a cast's operand.
    fn carry_of(self, e: *Expr?) -> [[*Decl]] {
        var out: [[*Decl]]
        var *x?            = null_flow_strip_parens(e)
        if x == &null {
            return out
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if !u->is_prefix() || u->op_token.kind != TokenKind::OpAmp || u->is_mode_marker {
                return out
            }

            var *t? = canon_unqual(x->type_)
            if t != &null && isa<PointerType>(t) && canon_has_const(cast<PointerType>(t)->pointee) {
                return out
            }

            var q = null_held_place(unwrap!(self.tu), u->operand)
            if q.size() > 0 {
                out.push(q)
                return out
            }

            var *o? = null_flow_strip_parens(u->operand)
            if o != &null
                && isa<Expressions::UnaryOperatorExpr>(o)
                && cast<Expressions::UnaryOperatorExpr>(o)->op_token.kind == TokenKind::OpStar {
                return self.carry_of(
                    cast<Expressions::UnaryOperatorExpr>(o)->operand,
                )
            }

            return self._carried(null_root_decl(u->operand))
        }

        if isa<NamedIdentExpr>(x) {
            return self._carried(cast<NamedIdentExpr>(x)->resolved_decl)
        }

        if isa<Expressions::ClosureExpr>(x) {
            var it = self._closure_sets.find(x as usize as u64)
            if it != self._closure_sets.end() {
                return self._closure_list[((it->second) as usize)].copy()
            }

            return out
        }

        if isa<Expressions::TypeCastExpr>(x) {
            return self.carry_of(cast<Expressions::TypeCastExpr>(x)->operand)
        }

        if isa<Expressions::IfExpr>(x) {
            var *ie = cast<Expressions::IfExpr>(x)
            var a   = self.carry_of(ie->then_expr)
            null_places_union(&out, &a)
            for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                var b = self.carry_of(ie->else_ifs.get(i)->body)
                null_places_union(&out, &b)
            }

            var c = self.carry_of(ie->else_expr)
            null_places_union(&out, &c)
        }

        return out
    }

    priv fn _carried(self, d: *Decl?) -> [[*Decl]] {
        var k = null_carrier_find(self._carriers, d)
        if k < 0 {
            return []
        }

        return self._carriers[k as usize].places.copy()
    }

    priv fn _escape_set(self, node: *Expr, const set: [[*Decl]], at: SourceRange) {
        for var i: usize = 0; i < set.size(); ++i {
            self._repointed(set[i])
            var esc = NullEscape{}
            esc.node  = node
            esc.place = (set)[i].copy()
            esc.at    = at
            self._escapes.push(esc)
        }
    }

    /// `n` names `d`. A carrier's value may go anywhere from here, as a
    /// fresh `&` may (address_taken): until a consumer accounts for it (a
    /// dereference, `->`, a call of it, a copy into a local, a `*const`
    /// parameter), what it carries has escaped.
    fn note_use(self, n: *Expr, d: *Decl?) {
        self._binder_read(n, d)
        var k = null_carrier_find(self._carriers, d)
        if k < 0 {
            return
        }

        var set = self._carriers[k as usize].places.copy()
        self._escape_set(n, set, n->range)
    }

    /// The value `e` (a `&`, a carrier's name, a closure, or an
    /// if-expression of them) went somewhere the analysis follows.
    fn consumed(self, e: *Expr?) {
        var *x? = null_flow_strip_parens(e)
        if x == &null {
            return
        }

        self.unescape(x)
        if isa<Expressions::TypeCastExpr>(x) {
            self.consumed(cast<Expressions::TypeCastExpr>(x)->operand)
            return
        }

        if isa<Expressions::IfExpr>(x) {
            var *ie = cast<Expressions::IfExpr>(x)
            self.consumed(ie->then_expr)
            for var i: usize = 0; i < ie->else_ifs.size(); ++i {
                self.consumed(ie->else_ifs.get(i)->body)
            }

            self.consumed(ie->else_expr)
        }
    }

    /// The closure `c` is made here: calling it may write what it captures
    /// by pointer and what the carriers it copies carry. Like a `&`, the
    /// value has escaped until a consumer accounts for it.
    fn closure_made(self, c: *Expressions::ClosureExpr?) {
        if c == &null {
            return
        }

        var set = null_closure_places(c, &self._carriers)
        self._closure_sets[c as usize as u64] = (self._closure_list.size() as u64)
        self._closure_list.push(set.copy())
        self._escape_set(c, set, c->range)
    }

    /// The local `d` is given `value` (of type `t`): it now also holds
    /// what `value` carries, and the value went no further. A `*const`
    /// local carries nothing.
    priv fn _carry_into(self, d: *Decl, value: *Expr?, t: *Type?) {
        if !null_flow_is_local(d) || value == &null {
            return
        }

        var set = self.carry_of(value)
        if set.size() == 0 {
            self._repointed([d])
            return
        }

        self.consumed(value)
        var *c? = null_flow_through_nullable(t)
        if c != &null && isa<PointerType>(c) && canon_has_const(cast<PointerType>(c)->pointee) {
            return
        }

        var k = null_carrier_find(self._carriers, d)
        if k < 0 {
            var nc = NullCarrier{}
            nc.decl = d
            self._carriers.push(nc)
            k = ((self._carriers.size() - 1) as i64)
        }

        null_places_union(&self._carriers[k as usize].places, &set)
        if !self._points_at_all(value) {
            self._repointed([d])
        }
    }

    /// The pointer `value` points at all of each place carry_of() gives for
    /// it: `&place`, or a carrier that does.
    priv fn _points_at_all(self, value: *Expr?) -> bool {
        var *x? = null_flow_strip_parens(value)
        if isa_and_present<NamedIdentExpr>(x) {
            return !self._inside(cast<NamedIdentExpr>(unwrap!(x))->resolved_decl)
        }

        return isa_and_present<Expressions::UnaryOperatorExpr>(x)
            && null_held_place(
                unwrap!(self.tu),
                cast<Expressions::UnaryOperatorExpr>(unwrap!(x))->operand,
            ).size() > 0
    }

    /// The local at `place` may be given any pointer: a carrier there may
    /// point at a part of what it carries from here on.
    priv fn _repointed(self, const place: [*Decl]) {
        if place.size() != 1 {
            return
        }

        var k = null_carrier_find(self._carriers, place[0])
        if k >= 0 {
            self._carriers[k as usize].inside = true
        }
    }

    /// The carrier `d` may point at a part of what it carries.
    priv fn _inside(self, d: *Decl?) -> bool {
        var k = null_carrier_find(self._carriers, d)
        return k >= 0 && self._carriers[k as usize].inside
    }

    /// The place the pointer `p` points at all of here, where that is certain
    /// (NullFact::to), or an empty one.
    priv fn _aim(self, p: *Expr?) -> [*Decl] {
        var *x? = null_flow_strip_parens(p)
        if isa_and_present<Expressions::UnwrapExpr>(x) {
            return self._aim(cast<Expressions::UnwrapExpr>(unwrap!(x))->operand)
        }

        if isa_and_present<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(unwrap!(x))
            if u->is_prefix() && u->op_token.kind == TokenKind::OpAmp && u->resolved_op == &null {
                return self._certain(u->operand)
            }
        }

        return self._aim_at(self._certain(x))
    }

    /// _aim() of the pointer at `place`.
    priv fn _aim_at(self, const place: [*Decl]) -> [*Decl] {
        if self.env.dead || place.size() == 0 {
            return []
        }

        var at = place.copy()
        var i  = null_env_find(&self.env, &at)
        if i < 0 || self.env.facts[i as usize].state != Nullness::NonNull {
            return []
        }

        return null_unkept(const &self.env.facts[i as usize].to)
    }

    /// The place `e` names, as null_place_of, but through each pointer it is
    /// certain where that points (_aim), and in an element with a literal to say
    /// which. Empty where a pointer or an element is not certain.
    priv fn _certain(self, e: *Expr?) -> [*Decl] {
        var out = null_place_of(e)
        var *x? = null_flow_strip_parens(e)
        if out.size() > 0 || x == &null {
            return out
        }

        if isa<Expressions::UnwrapExpr>(x) {
            return self._certain(cast<Expressions::UnwrapExpr>(x)->operand)
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->is_prefix() && u->op_token.kind == TokenKind::OpStar && u->resolved_op == &null {
                return self._aim(u->operand)
            }
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *s  = cast<Expressions::SubscriptExpr>(x)
            var *d? = null_list_element(unwrap!(self.tu), s)
            out = self._certain(s->base)
            if !isa_and_present<FieldDecl>(d) || out.size() == 0 {
                return []
            }

            out.push(unwrap!(d))
            return out
        }

        if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(x)
            return self._reached_by(c, c->steps.size())
        }

        return out
    }

    /// _certain() of what step `n` of `c` is taken on, or of all of `c` when
    /// `n` is past its last step.
    priv fn _reached_by(self, c: *ChainExpr, n: usize) -> [*Decl] {
        var out: [*Decl]
        for var i: usize = 0; i <= n; ++i {
            if i == n && n == c->steps.size() {
                break
            }

            var *st = c->steps.get(i)
            if st->access_kind == ChainExpr::AccessKind::Arrow {
                out = if (i == 0) => (self._aim(c->base)) else => self._aim_at(out)
            } else if st->access_kind != ChainExpr::AccessKind::Dot {
                return []
            } else if i == 0 {
                out = self._certain(c->base)
            }

            if i == n || out.size() == 0 {
                return out
            }

            var *d? = st->resolved_decl
            if st->is_operator()
                || d == &null
                || !isa<FieldDecl>(d)
                || cast<FieldDecl>(d)->is_static() {
                return []
            }

            out.push(unwrap!(d))
        }

        return out
    }

    /// What the pointer at `place` points at once it is given `value` (_aim).
    /// Not followed for one that code out of sight may give another value: a
    /// global's, a captured one's, one in the caller's reach.
    priv fn _given_aim(self, const place: [*Decl], value: *Expr?) -> [*Decl] {
        var *t? = null_flow_through_nullable(self._place_type(place))
        if t == &null
            || !isa<PointerType>(t)
            || self._shared(place[0])
            || null_shared_with_caller(place[0]) {
            return []
        }

        for var i: usize = 0; i < place.size(); ++i {
            if null_union_member(place[i]) { // a write to another member is one to it.
                return []
            }
        }

        return self._aim(value)
    }

    /// Where a write to `target` lands, when `target` is no place.
    priv fn _through(self, target: *Expr?) -> NullThrough {
        var out = NullThrough{}
        var *x? = null_flow_strip_parens(target)
        while x != &null {
            if isa<NamedIdentExpr>(x) {
                out.known = true
                return out
            } // the local's own storage.

            if isa<Expressions::UnaryOperatorExpr>(x) {
                var *u = cast<Expressions::UnaryOperatorExpr>(x)
                if u->op_token.kind != TokenKind::OpStar {
                    return out
                }

                return self._via(u->operand)
            }

            if isa<ChainExpr>(x) {
                var *c = cast<ChainExpr>(x)
                for var i: usize = 0; i < c->steps.size(); ++i {
                    if c->steps.get(i)->access_kind == ChainExpr::AccessKind::Arrow {
                        if i == 0 {
                            return self._via(c->base)
                        }

                        return out
                    }
                }

                x = null_flow_strip_parens(c->base)
                continue
            }

            if isa<Expressions::SubscriptExpr>(x) {
                var *b = cast<Expressions::SubscriptExpr>(x)->base
                var *bt? = if (!is_null_addr(b)) => (canon_unqual(b->type_)) else => &null
                if bt != &null && isa<PointerType>(bt) {
                    return self._via(b)
                }

                x = null_flow_strip_parens(b)
                continue
            }

            return out
        }

        return out
    }

    /// A write through the pointer value `p`.
    priv fn _via(self, p: *Expr?) -> NullThrough {
        var out = NullThrough{}
        out.places = self.carry_of(p)
        if out.places.size() > 0 {
            self.consumed(p)
        }

        for var i: usize = 0; i < out.places.size() && !out.known; ++i {
            out.known = !null_in_element(out.places[i])
        }

        // one given a pointer that is not followed may point anywhere.
        out.placed = out.places.size() > 0 && self._points_at_all(p)
        return out
    }

    /// `target`, no place, is written (`strict`: only its fields, by a
    /// mutable `self`): what it is reached through may be changed.
    priv fn _write_via(self, target: *Expr?, strict: bool, at: SourceRange, assign: bool = false) {
        var loose  = null_loose_place(unwrap!(self.tu), target)
        var leaves = assign && !self._frees(target)
        var flat   = leaves && self._matches && self._flat(target)
        var aim    = self._certain(target)
        self._unbind(
            loose,
            leaves,
            NullWhy::Passed,
            at,
            NullBy::Name,
            flat,
            aim,
        )

        self._unbind(aim, leaves, NullWhy::Passed, at, NullBy::Aim, flat)

        var th = self._through(target)
        if !th.known {
            self.write_through(th.placed)
        }

        var fields = null_fields_behind(unwrap!(self.tu), target)
        if fields.size() > 0 && self._inside(loose[0]) {
            fields = []
        }

        self._land(&th.places, fields, strict, NullWhy::Through, at)
    }

    /// The call through `callee`, a function value, ran: a closure that
    /// carries places may have written them. The call is no escape.
    fn call_value(self, callee: *Expr, at: SourceRange) {
        var *x? = null_flow_strip_parens(callee)
        if x == &null || !isa<NamedIdentExpr>(x) {
            return
        }

        var set = self._carried(cast<NamedIdentExpr>(x)->resolved_decl)
        if set.size() == 0 {
            return
        }

        self.unescape(x)
        self._land(&set, [], false, NullWhy::Aliased, at)
    }

    /// `lhs` is written in place (`a += b`, `++a`): a place keeps what it
    /// holds (a narrowed one is written through its value), but a pointer
    /// moves; anything else is a write the analysis cannot place.
    fn modified(self, lhs: *Expr?) {
        if lhs == &null {
            return
        }

        var place = null_place_of(lhs)
        if place.size() == 0 {
            self._write_via(lhs, false, lhs->range)
        } else {
            self._unbind(place, false, NullWhy::Assigned, lhs->range)
            var i = null_env_find(&self.env, &place)
            if i >= 0 {
                self.env.facts[i as usize].to.truncate(0)
            }
        }
    }

    /// The user operator `fd` ran with `operand` as its receiver: a method
    /// taking a mutable `self` may write any field of it. A free operator's
    /// operands are its arguments, which the call's own checks report
    /// (CallTyping::finish_call_args).
    fn operator_call(self, fd: *Decl?, operand: *Expr, at: SourceRange) {
        if fd == &null || !isa<FunctionDecl>(fd) {
            return
        }

        var *f = cast<FunctionDecl>(fd)
        if f->is_method() {
            self.passed(operand, f, f->params[0], at)
        }
    }

    /// A write the analysis cannot place (`*p = v`, `p->f = v`, `xs[i] += 1`):
    /// it may land in any place a pointer was taken to. `placed`: no binder ends
    /// here. A suspended function's caller did it, or it lands in elements that
    /// are known, whose binders end there (NullThrough::placed).
    fn write_through(self, placed: bool = false) {
        if self.env.dead {
            return
        }

        if !placed {
            self._blind = self._blind + 1
        }

        for var i: usize = 0; i < self._escapes.size(); ++i {
            var *e = &self._escapes[i]
            null_env_weaken_under(
                &self.env,
                &e->place,
                e->inside,
                NullWhy::Escaped,
                e->at,
            )

            if !placed && !e->yielded {
                self._unbind(
                    e->place,
                    false,
                    NullWhy::Escaped,
                    e->at,
                    NullBy::Maybe,
                )
            }
        }

        // A copy of a pointer capture (`var p = x; *p = v`) is no carrier, so
        // the write may land in `*x`.
        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if f->place.size() == 0 || f->state == Nullness::Maybe {
                continue
            }

            if !self._ptr_captured(f->place[0]) {
                continue
            }

            if null_fact_binds(f) {
                if !placed && !f->via {
                    self._end(f, NullWhy::None, SourceRange())
                }

                continue
            }

            f->state = Nullness::Maybe
            f->why   = NullWhy::None   // no site to name: the note says what the place is.
        }
    }

    /// A call ran: it may have written any global (3.8), and any place a
    /// pointer was taken to (3.7). Their facts become Maybe, a global's
    /// noted at `at`, an escaped place's at its `&`.
    fn after_call(self, at: SourceRange) {
        if self.env.dead {
            return
        }

        for var i: usize = 0; i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if !f->global {
                continue
            }

            if null_fact_binds(f) {
                if !f->via {
                    self._end(f, NullWhy::Called, at)
                }

                continue
            }

            f->state = Nullness::Maybe
            f->why   = NullWhy::Called
            f->at    = at
        }

        self.write_through()
    }

    /// ## definitions and assignments (3.2)

    /// The state a nullable takes from the value `rhs` it is given: `null`
    /// is Null; any non-nullable value (a `T` converted, `&e`, a narrowed
    /// read) is NonNull; a nullable place passes its own state on; anything
    /// else (a call returning `T?`) is Maybe.
    fn value_state(self, rhs: *Expr?, at: SourceRange) -> NullFact {
        var f = NullFact{}
        f.why = NullWhy::Assigned
        f.at  = at
        var *x? = null_flow_strip_parens(rhs)
        if x == &null {
            return f
        }

        if isa<NullLiteralExpr>(x) {
            f.state = Nullness::Null
            return f
        }

        if x->type_ == &null {
            return f
        }

        if !null_flow_type_is_nullable(x->type_) {
            f.state = Nullness::NonNull
            return f
        }

        var it = self._reads.find(x as usize as u64)
        if it != self._reads.end() {
            f.state = self._read_list[((it->second) as usize)].state
        }

        return f
    }

    /// `var v ... = init` (or none: a `T?` defaults to null) for a local
    /// whose type is nullable. Globals and statics are never defined here:
    /// each function sees them Maybe (3.8).
    fn define(self, v: *VariableDecl?) {
        if v == &null || v->is_poisoned() || v->type_ == &null {
            return
        }

        // `var p = &x`, `var clear = fn ()|*x| { ... }`: a carrier (3.7).
        self._carry_into(v, v->init, unwrap!(v->type_)->canonical)

        if null_flow_is_global(v) {
            return
        }

        var place: [*Decl]
        place.push(v)
        if v->init != &null {
            self._give(
                &place,
                unwrap!(v->init),
                null_flow_type_is_nullable(unwrap!(v->type_)->canonical),
                v->range,
            )
        } else if null_flow_type_is_nullable(unwrap!(v->type_)->canonical) {
            var f = NullFact{}
            f.state = Nullness::Null
            f.why   = NullWhy::Assigned
            f.at    = v->range
            f.place = self._kept(place)
            self._set(f, &place)
        }
    }

    /// `place` holds the value `rhs` from here (`nullable`: it is a `T?`).
    priv fn _give(self, place: *[*Decl], rhs: *Expr, nullable: bool, at: SourceRange) {
        var f = NullFact{}
        if nullable {
            f = self.value_state(rhs, at)
        }

        // A pointer that may be null stays so, wherever it points.
        var to = self._given_aim(*place, rhs)
        if to.size() > 0 && (!nullable || f.state == Nullness::NonNull) {
            f.state = Nullness::NonNull
            f.why   = NullWhy::Assigned
            f.at    = at
            f.to    = self._kept(to)
        } else if !nullable {
            if !self.env.dead {
                null_env_kill_under(&self.env, place)
            }

            return
        }

        f.place = self._kept(*place)
        self._set(f, place)
    }

    /// `lhs = rhs`, typed. A nullable place takes `rhs`'s state; any place
    /// loses the facts under it (`o = make()` forgets `o.cache`).
    fn assign(self, lhs: *Expr, rhs: *Expr, at: SourceRange) {
        var place = null_place_of(lhs)
        if place.size() == 0 {
            self._write_via(lhs, false, at, true)
            return
        }

        if self._matches {
            self._unbind(
                place,
                !self._frees(lhs),
                NullWhy::Assigned,
                at,
                NullBy::Name,
                self._flat(lhs),
            )
        }

        // `q = p`: a local now also carries what the value does (3.7).
        if place.size() == 1 {
            self._carry_into(place[0], rhs, null_scan_decl_type(place[0]))
        }

        var *x? = null_flow_strip_parens(lhs)
        self._give(
            &place,
            rhs,
            x != &null && null_flow_type_is_nullable(x->type_),
            at,
        )
    }

    /// `f_in` is the fact of `place` from here.
    priv fn _set(self, const f_in: NullFact, place: *[*Decl]) {
        if self.env.dead {
            return
        }

        var f = f_in
        f.global = self._shared((*place)[0])
        null_env_kill_under(&self.env, place)
        if f.state == Nullness::Maybe && f.why == NullWhy::None || null_place_atomic(*place) {
            return
        }

        self.env.facts.push(f)
    }

    /// ## conditions (3.3)

    /// `e`'s true and false sets, `e` typed. A null test on a place
    /// narrows it each way; `!` swaps; `&&` / `||` answer what they stored
    /// while typed; `true` / `false` make one side unreachable; anything
    /// else refines nothing.
    fn cond_of(self, e: *Expr) -> NullCond {
        var c = NullCond{}
        c.t = self.env.copy()
        c.f = self.env.copy()
        var *x? = null_flow_strip_parens(e)
        if x == &null {
            return c
        }

        var it = self._conds.find(x as usize as u64)
        if it != self._conds.end() {
            return self._cond_list[((it->second) as usize)].copy()
        }

        var nt = null_test_of(x)
        if nt.operand != &null {
            var place = null_place_of(nt.operand)
            if place.size() == 0 || self.env.dead {
                return c
            }

            var yes = self._tested(&place, Nullness::NonNull, x->range)
            var no  = self._tested(&place, Nullness::Null, x->range)
            if nt.present {
                null_env_put(&c.t, yes)
                null_env_put(&c.f, no)
            } else {
                null_env_put(&c.t, no)
                null_env_put(&c.f, yes)
            }

            return c
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            var k  = u->op_token.kind
            if u->resolved_op == &null
                && u->is_prefix()
                && (k == TokenKind::OpExclaim || k == TokenKind::KwNot) {
                var inner = self.cond_of(u->operand)
                var sw    = NullCond{}
                sw.t = inner.f
                sw.f = inner.t
                return sw
            }

            return c
        }

        if isa<BooleanLiteralExpr>(x) {
            if cast<BooleanLiteralExpr>(x)->value {
                c.f = self.dead_env()
            } else {
                c.t = self.dead_env()
            }

            return c
        }

        // `a === b` is `(a? && b?) && a == b` (Compiler/Spec/Nullables.md#identity): true, each
        // nullable place in it holds a value; false says nothing.
        if isa<Expressions::BinaryOperatorExpr>(x) {
            var *b = cast<Expressions::BinaryOperatorExpr>(x)
            if b->op_token.kind != TokenKind::OpEqualEqualEqual
                || b->is_poisoned()
                || self.env.dead {
                return c
            }

            self.put_state(&c.t, b->lhs, Nullness::NonNull, x->range)
            self.put_state(&c.t, b->rhs, Nullness::NonNull, x->range)
            return c
        }

        return c
    }

    /// `e`, when it is a nullable place, `state` in `env`, decided by the
    /// test at `at` (`===`'s true set; a `match` arm, Compiler/Spec/Nullables.md#match).
    fn put_state(self, env: *NullEnv, e: *Expr, state: Nullness, at: SourceRange) {
        if env->dead || !null_flow_is_nullable(e) {
            return
        }

        var place = null_place_of(e)
        if place.size() == 0 {
            return
        }

        null_env_put(env, self._tested(&place, state, at))
    }

    /// The fact the test at `at` decided: `place` (not empty) holds `state`.
    priv fn _tested(self, place: *[*Decl], state: Nullness, at: SourceRange) -> NullFact {
        var f = NullFact{}
        f.place  = self._kept(*place)
        f.state  = state
        f.why    = NullWhy::Tested
        f.at     = at
        f.global = self._shared((*place)[0])
        return f
    }

    /// After a match on `e` that does not answer null first (SC254E): its
    /// arms were typed as if the place held a value, which proves nothing,
    /// so the place takes back the fact it had in `entry`, before the
    /// match, or none (Maybe). A later match or read of it is judged on
    /// what the program checked.
    fn restore_place(self, entry: *NullEnv, e: *Expr?) {
        if self.env.dead {
            return
        }

        var place = null_place_of(e)
        if place.size() == 0 {
            return
        }

        var *from = entry
        var i     = null_env_find(from, &place)
        if i >= 0 {
            null_env_put(&self.env, from->facts[i as usize])
            return
        }

        var keep: [NullFact]
        for var k: usize = 0; k < self.env.facts.size(); ++k {
            if !null_fact_of(&self.env.facts[k], &place) {
                keep.push(self.env.facts[k])
            }
        }

        self.env.facts = keep
    }

    /// `unwrap!(e)` was just typed: past it, a place `e` names holds a
    /// value, since on null the program ended there (Compiler/Spec/Nullables.md#unwrap), as
    /// after `if !e? { abort }`.
    fn unwrapped(self, e: *Expr, at: SourceRange) {
        var place = null_place_of(e)
        if place.size() == 0 || self.env.dead {
            return
        }

        null_env_put(&self.env, self._tested(&place, Nullness::NonNull, at))
    }

    /// `c` is a safe call's callee, just typed (`x?.f(args)`): the call,
    /// arguments included, runs only when every `?.` / `?->` prefix holds a
    /// value (Compiler/Spec/Nullables.md#safe-access), so each prefix that
    /// is a place is NonNull while the arguments are typed. A prefix that
    /// is no place (`make()?.f(..)`, `xs[i]?.f(..)`) proves nothing: it is
    /// not read again. An argument's own write (`@inout`, a call weakening
    /// a global) lands on top of this, as anywhere. Returns the env before,
    /// for safe_call_leave.
    fn safe_call_enter(self, c: *ChainExpr) -> NullEnv {
        var before = self.env.copy()
        if self.env.dead {
            return before
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::QuestionDot
                && st->access_kind != ChainExpr::AccessKind::QuestionArrow {
                continue
            }

            var place: [*Decl]
            if i == 0 {
                place = null_place_of(c->base)
            } else {
                place = null_chain_place(c, i - 1, true)
            }

            if place.size() > 0 {
                null_env_put(
                    &self.env,
                    self._tested(&place, Nullness::NonNull, st->range),
                )
            }
        }

        return before
    }

    /// The safe call whose callee safe_call_enter saw `before` at is typed:
    /// past it, the call ran or (a prefix null) nothing did, so the state is
    /// the join of both. The receiver is not proven after it.
    fn safe_call_leave(self, before: *NullEnv) {
        var ran = self.env.copy()
        self.env = self.join(&ran, before)
    }

    /// Record `e`'s sets (an `&&` / `||`, computed while it was typed).
    fn store_cond(self, e: *Expr, const c: NullCond) {
        self._conds[e as usize as u64] = (self._cond_list.size() as u64)
        self._cond_list.push(c.copy())
    }

    /// ## loops (3.5, conservatively)

    /// The next loop statement is labeled `name` (`outer: while ...`).
    fn label_next(self, const name: string) {
        self._label = name.copy()
    }

    /// The head of a loop over `body`, with `update` (a `for`'s) run on
    /// the back edge after it (3.5). The body is typed once, from here, so
    /// the state here must hold on every back edge too: a place proven here
    /// stays proven only when no path through the body (and the update)
    /// may bring it back holding anything else (NullLoopScan), and a
    /// global or an escaped place never does, since any call may write it.
    /// The condition is typed after this, at the head, so `while x?`
    /// proves `x` at the top of the body whatever the body does to it.
    fn loop_enter(self, body: *Stmt, update: *Expr) {
        var l = NullLoop{}
        l.label  = self._label.copy()
        l.update = self.dead_env()
        l.uses   = self._uses.size()
        l.blind  = self._blind
        l.body = if (is_null_addr(body)) => (SourceRange()) else => body->range
        self._label = ""
        for var i: usize = 0; !self.env.dead && i < self.env.facts.size(); ++i {
            var *f = &self.env.facts[i]
            if f->state == Nullness::NonNull && null_fact_binds(f) {
                l.bound.push(*f)
            }
        }

        for var k = self._loops_base(); l.bound.size() > 0 && k < self._loops.size(); ++k {
            l.marks.push(self._loops[k].breaks.size())
            l.marks.push(self._loops[k].conts.size())
        }

        if !self.env.dead {
            var scan = NullLoopScan()
            var rows = self._scan_for(&scan, &self.env, body, update, 0)
            if rows.size() > 0 { // else there is nothing to lose
                var back = scan.run(body, update, l.label)
                if !back.dead {
                    self._scan_weaken(
                        &self.env,
                        &rows,
                        &back,
                        NullWhy::Looped,
                        body->range,
                    )
                }
            }

            self._drop_shared(&self.env)
        }

        self._loops.push(l)
    }

    /// What `scan` reads of the body being typed.
    priv fn _scan_init(self, scan: *NullLoopScan) {
        scan->sc          = self.sc
        scan->ml          = self.ml
        scan->yields_null = null_flow_type_is_nullable(self.yields)
    }

    /// `scan` set up to follow what comes after `env`, `body` (from its
    /// statement `skip` on) and `value`: its candidates are the places
    /// `env` proves, globals aside (any call ends those anyway) and what is
    /// const (nothing writes it), and of many only those the part may write.
    /// A binder is no candidate: its state changes no type, so what the part
    /// does to it is settled once the part is typed. Returns the index of each
    /// one's fact.
    priv fn _scan_for(self,
                      scan:  *NullLoopScan,
                      env:   *NullEnv,
                      body:  *Stmt?,
                      value: *Expr?,
                      skip:  usize) -> [usize] {
        self._scan_init(scan)
        scan->carriers = self._null_carriers()
        var rows: [usize]
        for var i: usize = 0; i < env->facts.size(); ++i {
            var *f = &env->facts[i]
            if f->global
                || f->state == Nullness::Maybe
                || null_fact_binds(f)
                || null_fixed_place(null_fact_place(*f)) && !null_shared_with_caller(f->place[0]) {
                continue
            }

            rows.push(i)
        }

        if rows.size() > NULL_WRITTEN_MIN {
            rows = self._written(env, rows, body, value, skip)
        }

        for var j: usize = 0; j < rows.size(); ++j {
            scan->cands.push(null_fact_place(env->facts[rows[j]]))
        }

        return rows
    }

    /// Of the facts `rows` of `env`, those whose root `body` (from its
    /// statement `skip` on) or `value` may write, by the same scan run with
    /// no candidates. The rest of a block is read once for all its
    /// `finally`s (_rest): what a later one sees is part of what the first
    /// saw, but for the carriers made since, so every place one carries stays.
    priv fn _written(self,
                     env:        *NullEnv,
                     const rows: [usize],
                     body:       *Stmt?,
                     value:      *Expr?,
                     skip:       usize) -> [usize] {
        var own       = llvm::DenseMap<u64, u64>()
        var *to       = &own
        var part: u64 = 0
        var known     = false
        if skip > 0 && body != &null {
            var block = unwrap!(body) as usize as u64
            to    = &self._rest
            part  = block << 17
            known = !self._rest_of.insert(block).second
        }

        if !known {
            var ask = NullLoopScan()
            self._scan_init(&ask)
            ask.carriers = self._null_carriers()
            ask.touched  = to
            ask.part     = part
            ask.run_unordered(body, value, skip)
        }

        var kept = llvm::DenseSet<u64>()
        for var i: usize = 0; skip > 0 && i < self._carriers.size(); ++i {
            var *places = &self._carriers[i].places
            for var j: usize = 0; j < places->size(); ++j {
                if (*places)[j].size() > 0 {
                    kept.insert((*places)[j][0] as usize as u64)
                }
            }
        }

        var any = to->find(null_touch_key(part, &null))
        if any != to->end() && any->second >= skip as u64 {
            return rows.copy()
        }

        var out: [usize]
        for var j: usize = 0; j < rows.size(); ++j {
            var *f = &env->facts[rows[j]]
            if f->place.size() == 0 {
                continue
            }

            var *root = f->place[0]
            var it    = to->find(null_touch_key(part, root))
            if it != to->end() && it->second >= skip as u64
                || kept.count(root as usize as u64) != 0 {
                out.push(rows[j])
            }
        }

        return out
    }

    /// Each fact of `env` that `scan` followed (`rows`, from _scan_for) and
    /// that `r` says may not hold any more (null_scan_kept) becomes Maybe,
    /// noted `why` where it was lost, else at `fallback` (invalid: its own
    /// note's place). Returns, per candidate, the index of its fact when it
    /// was lost, else -1.
    priv fn _scan_weaken(self,
                         env:      *NullEnv,
                         rows:     *[usize],
                         r:        *NullScanState,
                         why:      NullWhy,
                         fallback: SourceRange) -> [i64] {
        var lost: [i64]
        for var j: usize = 0; j < rows->size(); ++j {
            var i  = (*rows)[j]
            var *f = &env->facts[i]
            var fl = r->flags[j]
            if fl != NULL_SCAN_KEPT {
                f->to.truncate(0)
            }

            if null_scan_kept(f->state, fl) {
                lost.push(-1)
                continue
            }

            lost.push(i as i64)
            f->state = Nullness::Maybe
            f->why   = why
            if (fl & NULL_SCAN_LOST) != 0 {
                f->at = r->at[j]
            } else if fallback.is_valid() {
                f->at = fallback
            }
        }

        return lost
    }

    /// Facts any call may end are dropped from `env`: every global, and
    /// every place a pointer escaped to (noted at its `&`). What a loop's
    /// head and a `catch` arm start from, where a call may come first. A
    /// binder's fact stays as it is (_scan_for).
    priv fn _drop_shared(self, env: *NullEnv) {
        var any = false
        for var i: usize = 0; i < env->facts.size(); ++i {
            any = any || env->facts[i].global && !null_fact_binds(&env->facts[i])
        }

        if any {
            var keep: [NullFact]
            for var i: usize = 0; i < env->facts.size(); ++i {
                if !env->facts[i].global || null_fact_binds(&env->facts[i]) {
                    keep.push(env->facts[i])
                }
            }

            env->facts = keep
        }

        for var i: usize = 0; i < self._escapes.size(); ++i {
            null_env_weaken_under(
                env,
                &self._escapes[i].place,
                self._escapes[i].inside,
                NullWhy::Escaped,
                self._escapes[i].at,
            )
        }
    }

    /// The `for`'s update is typed, from the loop's head: the state here is
    /// what it brings back there.
    fn loop_updated(self) {
        if self._loops.size() > self._loops_base() {
            self._loops[self._loops.size() - 1].update = self.env.copy()
        }
    }

    /// The loop is done, its body's end the state here: what follows starts
    /// from `exit`, the state its head leaves it with, joined with the ones
    /// its `break`s left.
    fn loop_leave(self, exit: *NullEnv) -> NullEnv {
        var out = (*exit).copy()
        if self._loops.size() <= self._loops_base() {
            return out
        }

        var l = self._loops.remove(self._loops.size() - 1)
        for var i: usize = 0; i < l.breaks.size(); ++i {
            out = null_env_join(&out, &l.breaks[i])
        }

        for var i: usize = 0; i < l.bound.size(); ++i {
            var f = l.bound[i]
            if !self._comes_back(&l, &f) || self._refuse_first(&f, l.uses, self._uses.size()) {
                continue
            }

            // Not read in the loop: what it leaves to has it changed.
            null_env_end(&out, &f)
            var base = self._loops_base()
            for var k = base; k < self._loops.size(); ++k {
                var *at = &self._loops[k]
                for var j = l.marks[(k - base) * 2]; j < at->breaks.size(); ++j {
                    null_env_end(&at->breaks[j], &f)
                }

                for var j = l.marks[(k - base) * 2 + 1]; j < at->conts.size(); ++j {
                    null_env_end(&at->conts[j], &f)
                }
            }
        }

        return out
    }

    /// The binder of `f`, good at the head of the loop `l`, may be changed
    /// when a pass gets back there: `f` is then that change.
    priv fn _comes_back(self, l: *NullLoop, f: *NullFact) -> bool {
        var live = !self.env.dead || l->conts.size() > 0
        if null_env_ended(&self.env, f) || live && null_env_ended(&l->update, f) {
            return true
        }

        for var i: usize = 0; i < l->conts.size(); ++i {
            if null_env_ended(&l->conts[i], f) {
                return true
            }
        }

        if !live || f->via || self._blind == l->blind {
            return false
        }

        // A pointer the body took: a call before it, on the next pass, may
        // write through it.
        for var i: usize = 0; i < self._escapes.size(); ++i {
            var *e = &self._escapes[i]
            if !e->yielded
                && l->body.contains(e->at.start)
                && null_binder_hit(null_fact_place(*f), e->place, false) {
                f->state = Nullness::Maybe
                f->why   = NullWhy::Escaped
                f->at    = e->at
                return true
            }
        }

        return false
    }

    /// `break` (`break label` when `label` is not empty): this state
    /// reaches the end of the loop it leaves. A label naming no loop here
    /// gives it to each (a join only weakens).
    fn on_break(self, const label: string) {
        self._jump(label, false)
    }

    /// `continue`, likewise: this state reaches the loop's head, or its update.
    /// The scan has told the head of every place it may change (loop_enter), so
    /// only the binders ask for it.
    fn on_continue(self, const label: string) {
        self._jump(label, true)
    }

    priv fn _jump(self, const label: string, again: bool) {
        var base  = self._loops_base()
        var found = false
        var i     = self._loops.size()
        while i > base && !found {
            i     = i - 1
            found = label.size() == 0 || self._loops[i].label == label
            if found {
                self._arrive(i, again)
            }
        }

        for var k = base; !found && k < self._loops.size(); ++k {
            self._arrive(k, again)
        }

        self.diverge()
    }

    /// The state here goes to the loop `k` (an index into _loops).
    priv fn _arrive(self, k: usize, again: bool) {
        if !again {
            self._loops[k].breaks.push(self._exit_env(k))
        } else if self._loops[k].bound.size() > 0 && !self.env.dead {
            self._loops[k].conts.push(self._exit_env(k))
        }
    }

    /// The changes to binders typed so far: what _replay() repeats starts here.
    fn mark(self) -> usize {
        return self._ended.size()
    }

    /// Where a `catch` arm starts: after any part of the `try` body (or
    /// value) ran. It is typed, from `entry`, and `since` is the mark() taken
    /// before it was.
    fn try_entry(self, entry: *NullEnv, body: *Stmt, value: *Expr, since: usize) -> NullEnv {
        var out = self._after_any(
            entry,
            body,
            value,
            0,
            NullWhy::Caught,
            SourceRange(),
        )

        self._replay(&out, since, self.mark())
        return out
    }

    /// The binders the changes from `since` to `until` ended are changed in
    /// `env` too.
    priv fn _replay(self, env: *NullEnv, since: usize, until: usize) {
        for var i = since; i < until; ++i {
            null_env_end(env, &self._ended[i])
        }
    }

    /// What holds where code starts that may run after any part of `body`
    /// (from statement `skip` on, for a block) or `value` ran, from
    /// `entry`: a place the part may change anywhere in it (in any order,
    /// NullLoopScan::run_unordered) is Maybe, noted `why`, and so is every
    /// global and escaped place, since any call in it may write one. With
    /// `end` valid (a `finally` body, run where `body` is left), each such
    /// fact also notes the exit it runs at: the first one a path reaches
    /// with the place changed, else `end`.
    priv fn _after_any(self,
                       entry: *NullEnv,
                       body:  *Stmt?,
                       value: *Expr?,
                       skip:  usize,
                       why:   NullWhy,
                       end:   SourceRange) -> NullEnv {
        var out = (*entry).copy()
        if out.dead {
            return out
        }

        var scan = NullLoopScan()
        var rows = self._scan_for(&scan, &out, body, value, skip)
        if rows.size() == 0 {
            self._drop_shared(&out)
            return out
        }

        scan.exits = end.is_valid()
        var all  = scan.run_unordered(body, value, skip)
        var lost = self._scan_weaken(&out, &rows, &all, why, SourceRange())
        if end.is_valid() {
            for var j: usize = 0; j < lost.size(); ++j {
                if lost[j] < 0 {
                    continue
                }

                var *f = &out.facts[lost[j] as usize]
                f->runs = if (scan.exit_at[j].is_valid()) => (scan.exit_at[j]) else => end
            }
        }

        self._drop_shared(&out)
        return out
    }

    /// ## `finally` (a scope exit)

    /// The `finally` that is statement `skip - 1` of `block` is about to
    /// have its body typed. The body runs at every exit of the block, after
    /// any part of the rest of it ran (a panic may leave between any two
    /// statements), so it starts from the state here less every place the
    /// rest may change (_after_any), each noted with the exit it runs at.
    /// Returns the record of the body, with the state here: the code after the
    /// `finally` runs before the body and continues from it (finally_leave).
    fn finally_enter(self, block: *Stmt, skip: usize) -> NullFinally {
        var rec = NullFinally{}
        rec.block = block
        rec.here  = self.env.copy()
        rec.uses  = self._uses.size()
        rec.ended = self._ended.size()
        var end = block->range
        if end.end.is_valid() {
            end = SourceRange(end.end.retreat(1), end.end) // the closing `}`.
        }

        self.env = self._after_any(
            &rec.here,
            block,
            &null,
            skip,
            NullWhy::Finally,
            end,
        )

        return rec
    }

    /// The `finally` body `body` is typed; `open` is what finally_enter
    /// returned. The code after it continues from the state where the `finally`
    /// is written: the body's writes land only at the block's exits
    /// (block_leave, on_break), where the body runs.
    fn finally_leave(self, body: *Stmt, const open: NullFinally) {
        var rec = open.copy()
        rec.body      = body
        rec.loops     = self._loops.size()
        rec.frame     = self._frames.size()
        rec.uses_end  = self._uses.size()
        rec.ended_end = self._ended.size()
        if !self.env.dead {
            for var i: usize = 0; i < self.env.facts.size(); ++i {
                var *f = &self.env.facts[i]
                // set by the body, on a place that outlives it.
                if f->why != NullWhy::Assigned
                    || f->place.size() == 0
                    || !body->range.contains(f->at.start)
                    || body->range.contains(f->place[0]->range.start) {
                    continue
                }

                rec.ran.push(*f)
            }
        }

        self.env = rec.here.copy()
        self._finallys.push(rec)
    }

    /// `block` ends here: the `finally` bodies typed in it run, the last
    /// one written first.
    fn block_leave(self, block: *Stmt) {
        self._rest_of.erase(block as usize as u64)
        while self._finallys.size() > 0 {
            var k = self._finallys.size() - 1
            if self._finallys[k].block != block {
                break
            }

            // The body reads a binder after whatever changed it in the rest of
            // the block.
            var rec = self._finallys.remove(k)
            for var i = rec.ended_end; i < self._ended.size(); ++i {
                self._refuse_first(&self._ended[i], rec.uses, rec.uses_end)
            }

            self.env = self._ran(&self.env, &rec)
        }
    }

    /// `env` after the `finally` body of `rec` ran from it: a place the
    /// body may change is Maybe (_after_any), unless the body itself left
    /// it proven. The body was typed from a state no stronger than `env`,
    /// so what it proved holds here too.
    priv fn _ran(self, env: *NullEnv, rec: *NullFinally) -> NullEnv {
        var out = self._after_any(
            env,
            rec->body,
            &null,
            0,
            NullWhy::Ran,
            SourceRange(),
        )

        if out.dead {
            return out
        }

        self._replay(&out, rec->ended, rec->ended_end)
        for var i: usize = 0; i < rec->ran.size(); ++i {
            if rec->ran[i].state == Nullness::Maybe || null_fact_binds(&rec->ran[i]) {
                continue
            }

            var place = null_fact_place(rec->ran[i])
            null_env_kill_under(&out, &place)
            out.facts.push(rec->ran[i])
        }

        return out
    }

    /// The state a `break` to the loop `k` (an index into _loops) brings
    /// there: the `finally` bodies of every block it leaves ran on the way.
    priv fn _exit_env(self, k: usize) -> NullEnv {
        var out = self.env.copy()
        var i   = self._finallys.size()
        while i > 0 {
            i = i - 1
            var *rec = &self._finallys[i]
            if rec->frame != self._frames.size() || rec->loops <= k {
                break
            }

            out = self._ran(&out, rec)
        }

        return out
    }

    /// Where a `finally` body of a block still open sets `place` to a
    /// value, which a read after that `finally` would have needed: the
    /// body runs only when its block is left. Invalid when none does.
    priv fn _finally_write(self, place: *[*Decl]) -> SourceRange {
        var i = self._finallys.size()
        while i > 0 {
            i = i - 1
            var *rec = &self._finallys[i]
            if rec->frame != self._frames.size() {
                break
            }

            for var k: usize = 0; k < rec->ran.size(); ++k {
                var *f = &rec->ran[k]
                if f->state == Nullness::NonNull && null_fact_of(f, place) {
                    return f->at
                }
            }
        }

        return SourceRange()
    }

    /// The declared type of `place`'s last decl, or null.
    priv fn _place_type(self, const place: [*Decl]) -> *Type? {
        if place.size() == 0 {
            return &null
        }

        return null_scan_decl_type((place)[place.size() - 1])
    }

    /// ## uses (§4)

    /// `e`, a use of the nullable `place`, was just typed: remember the
    /// state the place has HERE, for the consumer that may read its value.
    fn note_read(self, e: *Expr?, place: *[*Decl]) {
        if e == &null || place->size() == 0 {
            return
        }

        self._reads[e as usize as u64] = (self._read_list.size() as u64)
        self._read_list.push(self.get(place))
    }

    /// `T?` -> `T` with the nullable's cv (a `const` binding reads `const T`).
    fn narrowed_type(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *x? = peel_ref(t)
        var *c? = canon_unqual(x)
        if c == &null || !isa<NullableType>(c) {
            return &null
        }

        var *inner = cast<NullableType>(c)->inner
        var q      = canon_quals(x)
        if q != 0 {
            return self.sc->types->qualified(inner, q)
        }

        return inner
    }

    /// The consumer of `e` needs its VALUE (§4): a NULL_READ_* state.
    /// NARROWED leaves `e` (through its parentheses) typed `T`; REFUSED
    /// poisons it, and is the answer only when `must`, else NONE.
    /// `only_null`: a place that is not known null is left alone (NONE).
    fn read_value(self, e: *Expr?, must: bool, only_null: bool = false) -> u8 {
        if e == &null || e->is_poisoned() {
            return NULL_READ_NONE
        }

        var *x? = null_flow_strip_parens(e)
        if x == &null || x->type_ == &null {
            return NULL_READ_NONE
        }

        if null_is_coalesce(x) {
            // never known null, so `only_null` leaves it alone.
            return self._read_coalesce(e, x, must && !only_null)
        }

        var it = self._reads.find(x as usize as u64)
        if it == self._reads.end() {
            // `xs[i]` of a `[T?]` and `*p` of a `*(T?)` are no places: say why
            // no check narrows them, as `xs[i].cache` does (refuse_unplaced).
            var what = null_unplaced_step(x)
            if !must || what.size() == 0 || self.narrowed_type(x->type_) == &null {
                return NULL_READ_NONE
            }

            self._refuse_through(x->range, what)
            x->poison()
            self._poison_parens(e, x)
            return NULL_READ_REFUSED
        }

        var f    = self._read_list[((it->second) as usize)]
        var *nt? = self.narrowed_type(x->type_)
        if nt == &null || only_null && f.state != Nullness::Null {
            return NULL_READ_NONE
        }

        if f.state == Nullness::NonNull {
            if !self._ordered(x, x->range, &f, it->second) {
                self._poison_parens(e, x)
                return NULL_READ_REFUSED
            }

            if isa<NamedIdentExpr>(x) {
                cast<NamedIdentExpr>(x)->narrowed_from = x->type_
            } else if isa<Expressions::UnaryOperatorExpr>(x) {
                // `*x` through a pointer capture (note_read only records it).
                cast<Expressions::UnaryOperatorExpr>(x)->narrowed_from = x->type_
            } else if isa<ChainExpr>(x) {
                var *c  = cast<ChainExpr>(x)
                var *st = c->steps.get(c->steps.size() - 1)
                st->narrowed_from = x->type_
                st->resolved_type = nt
            } else {
                return NULL_READ_NONE
            }

            x->type_ = nt
            var *p? = e
            while p != &null && p != x && isa<Expressions::ParenExpr>(p) {
                p->type_ = nt
                p        = cast<Expressions::ParenExpr>(p)->inner
            }

            return NULL_READ_NARROWED
        }

        if !must {
            return NULL_READ_NONE
        }

        self._refuse(x, f)
        self._poison_parens(e, x)
        return NULL_READ_REFUSED
    }

    /// `y ?? z` is non-null where `z` is known to be
    /// (Compiler/Spec/Nullables.md#coalesce): a consumer that needs the value
    /// reads it, and `z`, as `T`. It stays the `T?` for one that takes a
    /// `T?` too (`must` false), so no such use changes type.
    priv fn _read_coalesce(self, e: *Expr, x: *Expr, must: bool) -> u8 {
        var *nt? = self.narrowed_type(x->type_)
        if !must || nt == &null || !self._holds_value(x) {
            return NULL_READ_NONE
        }

        self.read_value(cast<Expressions::BinaryOperatorExpr>(x)->rhs, true)
        x->type_ = nt
        var *p? = e
        while p != &null && p != x && isa<Expressions::ParenExpr>(p) {
            p->type_ = nt
            p        = cast<Expressions::ParenExpr>(p)->inner
        }

        return NULL_READ_NARROWED
    }

    /// Whether the value of `e`, an operand of `??` or the `??` itself, is
    /// known to be there, and is no nullable.
    priv fn _holds_value(self, e: *Expr?) -> bool {
        var *x? = null_flow_strip_parens(e)
        if x == &null || x->type_ == &null || x->is_poisoned() {
            return false
        }

        var *t? = self.narrowed_type(x->type_)
        if t == &null {
            return true
        }

        if null_flow_type_is_nullable(t) {
            return false
        }

        if null_is_coalesce(x) {
            // the left operand's own value is the other result.
            var *b  = cast<Expressions::BinaryOperatorExpr>(x)
            var *l? = null_flow_strip_parens(b->lhs)
            if l == &null {
                return false
            }

            var *lt? = self.narrowed_type(l->type_)
            return lt != &null && !null_flow_type_is_nullable(lt) && self._holds_value(b->rhs)
        }

        var it = self._reads.find(x as usize as u64)
        return it != self._reads.end()
            && self._read_list[((it->second) as usize)].state == Nullness::NonNull
    }

    /// The parentheses of `e` down to `x` are poisoned with it.
    priv fn _poison_parens(self, e: *Expr?, x: *Expr) {
        var *p? = e
        while p != &null && p != x && isa<Expressions::ParenExpr>(p) {
            p->poison()
            p = cast<Expressions::ParenExpr>(p)->inner
        }
    }

    /// A `.` / `->` step `i` of `c` reads the value before it, which is
    /// nullable: the base (i == 0) or the field path through step i-1.
    /// Answers as read_value does; NARROWED leaves the narrowed type on the
    /// base node or on step i-1's resolved_type.
    fn read_prefix(self, c: *ChainExpr, i: usize) -> u8 {
        if i == 0 {
            return self.read_value(c->base, true)
        }

        var place = null_chain_place(c, i - 1)
        if place.size() == 0 {
            return NULL_READ_NONE
        }

        var *st  = c->steps.get(i - 1)
        var *nt? = self.narrowed_type(st->resolved_type)
        if nt == &null {
            return NULL_READ_NONE
        }

        var f = self.get(&place)
        if f.state == Nullness::NonNull {
            self._ordered(
                c,
                SourceRange(c->range.start, st->range.end),
                &f,
                self._read_list.size() as u64,
            )

            st->narrowed_from = st->resolved_type
            st->resolved_type = nt
            return NULL_READ_NARROWED
        }

        self._refuse_at(c, SourceRange(c->range.start, st->range.end), f, nt)
        return NULL_READ_REFUSED
    }

    /// A `.` / `->` step `i` of `c` reads a nullable that is no place,
    /// and read_prefix left it alone. When the prefix looks like one but
    /// goes through a subscript or a `->` (`xs[i].cache.v`, `p->cache.v`),
    /// say why no check narrows it and what to write instead (true:
    /// reported, `c` poisoned). A call's result (`mk().v`) keeps the plain
    /// "no member" answer: nothing about it suggests a check would hold.
    fn refuse_unplaced(self, c: *ChainExpr?, i: usize) -> bool {
        if c == &null || c->base == &null {
            return false
        }

        var what = ""
        for var k: usize = 0; k < i; ++k {
            if c->steps.get(k)->access_kind == ChainExpr::AccessKind::Arrow {
                what = "'->'"
            }
        }

        var *x? = null_flow_strip_parens(c->base)
        while x != &null && what.size() == 0 {
            what = null_unplaced_step(x)
            if what.size() > 0 {
                break
            }

            if isa<ChainExpr>(x) {
                var *cc = cast<ChainExpr>(x)
                for var k: usize = 0; k < cc->steps.size(); ++k {
                    if cc->steps.get(k)->access_kind == ChainExpr::AccessKind::Arrow {
                        what = "'->'"
                    }
                }

                x = null_flow_strip_parens(cc->base)
                continue
            }

            break
        }

        if what.size() == 0 {
            return false
        }

        var end = if (i == 0) => (unwrap!(c->base)->range.end) else => c->steps.get(i - 1)->range.end
        self._refuse_through(SourceRange(c->range.start, end), what)
        c->poison()
        return true
    }

    /// SC265E for `e`, which is still nullable after `read_value`: no rule
    /// after this one reports it. `checked`: a check held and was read, and
    /// the value under it is a nullable too. Else no check follows `e`, and
    /// the step that stops one is named. `e` is poisoned
    fn refuse_still_nullable(self, e: *Expr, checked: bool) {
        var *x? = null_flow_strip_parens(e)
        if x == &null {
            return
        }

        if checked {
            var text = unwrap!(self.tu)->spelled(x->range)
            var b = self.sc->diag->report(
                DiagID::SC265E,
                x->range.start,
                f"'{text}' is still nullable: its value is a nullable too, and one check proves one of them; copy it to a local ('var c = {text}') and check that",
            )

            b.first(x->range)
            b.emit()
            x->poison()
            self._poison_parens(e, x)
            return
        }

        var what = "an expression that names no variable or field"
        if isa<Expressions::CallExpr>(x) {
            what = "a call"
        } else if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(x)
            if self.refuse_unplaced(c, c->steps.size()) {
                self._poison_parens(e, x)
                return
            }

            for var k: usize = 0; k < c->steps.size(); ++k {
                var a = c->steps.get(k)->access_kind
                if a == ChainExpr::AccessKind::ColonColon {
                    what = "'::'"
                } else if a == ChainExpr::AccessKind::QuestionDot
                    || a == ChainExpr::AccessKind::QuestionArrow {
                    what = "'?.'"
                }
            }

            var *base? = null_flow_strip_parens(c->base)
            if base != &null && isa<Expressions::CallExpr>(base) {
                what = "a call"
            }

            if c->steps.get(c->steps.size() - 1)->is_tuple_index() {
                what = "a tuple element"
            }
        }

        self._refuse_through(x->range, what)
        x->poison()
        self._poison_parens(e, x)
    }

    /// The nullable iterable `e` of a `for`, read as its value
    /// before the loop, is read again on every round, so each nullable its
    /// place goes through, itself included, must be proven at the loop's head,
    /// as for a use written in the body (loop_enter). Asked at the head
    fn read_at_head(self, e: *Expr) {
        var *x? = null_flow_strip_parens(e)
        if x == &null || x->is_poisoned() {
            return
        }

        var place         = null_place_of(x)
        var part: [*Decl]
        for var i: usize = 0; i < place.size(); ++i {
            part.push(place[i])
            if !null_flow_type_is_nullable(null_scan_decl_type(place[i])) {
                continue
            }

            var f = self.get(&part)
            if f.state != Nullness::NonNull {
                self._refuse_at_head(x, f)
                self._poison_parens(e, x)
                return
            }
        }

        // A pointer that holds the place may write it on any round
        var held               = self._null_carriers()
        var pointed: [[*Decl]]
        for var i: usize = 0; i < self._escapes.size(); ++i {
            pointed.push(self._escapes[i].place.copy())
        }

        for var i: usize = 0; i < held.size(); ++i {
            null_places_union(&pointed, &held[i].places)
        }

        for var i: usize = 0; i < pointed.size(); ++i {
            var *q = &pointed[i]
            if q->size() > 0 && (null_place_under(place, *q) || null_place_under(*q, place)) {
                self._refuse_at_head(x, self.get(&place), true)
                self._poison_parens(e, x)
                return
            }
        }
    }

    /// The body is typed: what its end and each 'continue' bring back to the
    /// head is what the next round reads, and a pointer the body took counts
    fn read_again(self, e: *Expr) {
        if self._loops.size() <= self._loops_base() {
            return
        }

        var here = self.env.copy()
        var *l   = &self._loops[self._loops.size() - 1]
        for var i: usize = 0; i < l->conts.size(); ++i {
            self.env = null_env_join(&self.env, &l->conts[i])
        }

        if !self.env.dead {
            self.read_at_head(e)
        }

        self.env = here
    }

    /// The check on `x` held before the loop, so the SC265E names what the loop
    /// reads and a local the body cannot reach. `pointed`: a pointer is why
    priv fn _refuse_at_head(self, x: *Expr, f: NullFact, pointed: bool = false) {
        var text = unwrap!(self.tu)->spelled(x->range)
        // a move would empty what the loop reads
        var again = if moves_on_pass(self.sc, x->type_) => ("?.copy()") else => ("")
        var nm = self.place_name(null_fact_place(f))
        var b = self.sc->diag->report(
            DiagID::SC265E,
            x->range.start,
            f"the loop reads '{text}' on every round, and '{nm}' may be null at the top of it; loop over a local copy that the body cannot reach ('var c = {text}{again}')",
        )

        b.first(x->range)
        if pointed {
            b.note(
                x->range.start,
                f"a pointer reaches '{nm}', and a round may write through it",
            )->child_first(x->range)
        } else if f.why != NullWhy::None { // none: a global, dropped at every head
            var wn = self._why_note(f, nm)
            if wn.at.is_valid() && wn.msg.size() > 0 {
                b.note(wn.at, wn.msg)->child_first(wn.range)
            }
        }

        b.emit()
        x->poison()
    }

    /// The SC265E for the nullable written at `r`, which goes through `what`.
    priv fn _refuse_through(self, r: SourceRange, what: string) {
        var text = unwrap!(self.tu)->spelled(r)
        var b = self.sc->diag->report(
            DiagID::SC265E,
            r.start,
            f"'{text}' is nullable and no check narrows it: it goes through {what}, which a null check does not follow; copy it to a local ('var c = {text}') and check that",
        )

        b.first(r)
        b.emit()
    }

    /// ## the access errors (4.2)

    /// `a`, `o.cache`, `(*x).cache`: how a place is written. A place rooted
    /// at a pointer capture is the dereference, parenthesized so the
    /// suggested `if (*x)?` tests the value and not the pointer.
    fn place_name(self, const place: [*Decl]) -> string {
        var s = ""
        for var i: usize = 0; i < place.size(); ++i {
            if i > 0 {
                s = s + "."
            }

            if i == 0 && self._ptr_captured((place)[0]) {
                s = s + "(*" + unwrap!(self.tu)->decl_name((place)[0]) + ")"
                continue
            }

            s = s + unwrap!(self.tu)->decl_name((place)[i])
        }

        return s
    }

    priv fn _refuse(self, x: *Expr, const f: NullFact) {
        self._refuse_at(x, x->range, f, self.narrowed_type(x->type_))
    }

    /// Report (or hold, inside a trap) the read of `f.place` at `r`, and
    /// poison `x`.
    priv fn _refuse_at(self, x: *Expr, r: SourceRange, f: NullFact, inner: *Type?) {
        x->poison()
        var tb = self._traps_base()
        if self._traps.size() > tb {
            var *t = &self._traps[self._traps.size() - 1]
            var h  = NullHeld{}
            h.e     = x
            h.range = r
            h.fact  = f
            h.on_trap = f.state == Nullness::Maybe && null_fact_of(&f, &t->place)
            t->held.push(h)
            return
        }

        self._emit(x, r, f, &null)
    }

    /// The SC001E itself. `trap`, when set, adds the 4.1 fix-it.
    priv fn _emit(self, x: *Expr?, r: SourceRange, const f: NullFact, trap: *NullTrap?) {
        var pl  = null_fact_place(f)
        var nm  = self.place_name(pl)
        var msg = f"'{nm}' may be null here; check it with 'if {nm}?' first"
        if f.state == Nullness::Null {
            msg = f"'{nm}' is always null here"
        } else if f.why == NullWhy::Atomic {
            msg = f"'{nm}' may be null here"
        }

        var b = self.sc->diag->report(DiagID::SC265E, r.start, msg.copy())
        b.first(r)
        if trap != &null {
            b.insert(trap->open_at, "(", "put the use on the checked path")
            b.insert(trap->close_at, ")", "put the use on the checked path")
        }

        var wn = self._why_note(f, nm)
        if wn.msg.size() > 0 {
            if wn.at.is_valid() {
                b.note(wn.at, wn.msg)->child_first(wn.range)
            } else {
                b.note(wn.msg)
            }
        }

        // the change came after the `finally`: say where its body runs.
        if f.why == NullWhy::Finally && f.runs.is_valid() {
            b.note(
                f.runs.start,
                "the 'finally' body runs here, when its block is left",
            )->child_first(f.runs)
        }

        // a `finally` body before this read sets it, but runs only later.
        var fw = self._finally_write(&pl)
        if fw.is_valid() {
            b.note(
                fw.start,
                f"this sets '{nm}' in a 'finally' body, which runs only when its block is left; it does not reach this read",
            )->child_first(fw)
        }

        if trap != &null {
            b.note(
                f"'&&' binds tighter than '||': the right of '||' runs when '{nm}?' may have failed; parenthesize, or force it with 'unwrap!({nm})'",
            )
        }

        b.emit()
    }

    /// The note saying what made the place what it is: where, and what.
    priv fn _why_note(self, const f: NullFact, const nm: string) -> NullNote {
        var n = NullNote{}
        n.at = f.at.start
        match f.why {
            case NullWhy::Assigned {
                n.msg = if (f.state == Nullness::Null) => (f"'{nm}' is set to null here")
                        else => f"'{nm}' is given a value that may be null here"
                return n
            } case NullWhy::Tested {
                n.msg = f"on this path, the test here found '{nm}' null"
                return n
            } case NullWhy::Called {
                n.msg = f"'{nm}' is global: this call may change it, which ends the check before it"
                if f.place.size() > 0 && self._ptr_captured(f.place[0]) {
                    n.msg = f"'{nm}' is reached through a pointer the closure captured: this call may change it, which ends the check before it"
                }

                return n
            } case NullWhy::Looped {
                n.msg = f"'{nm}' may be changed in the loop here, so it may be null at the top of the loop"
                return n
            } case NullWhy::Inout {
                n.msg = f"this {LangAttrs::quoted(LangAttrs::param_inout())} argument lets the call change '{nm}'"
                return n
            } case NullWhy::MutSelf {
                n.msg = f"this call takes what holds '{nm}' as a mutable 'self', so it may change '{nm}'"
                return n
            } case NullWhy::Passed {
                n.msg = f"this call may write what it is given here, so it may change '{nm}'"
                return n
            } case NullWhy::Suspended {
                n.msg = f"the function is suspended here, and its caller may change '{nm}' before it resumes"
                return n
            } case NullWhy::Caught {
                n.msg = f"'{nm}' may be changed in the 'try' here, before what it catches was thrown"
                return n
            } case NullWhy::Finally {
                n.msg = f"'{nm}' may be changed here, after the 'finally' and before its body runs"
                n.range = f.at
                return n
            } case NullWhy::Ran {
                n.msg = f"'{nm}' may be changed here, by a 'finally' body that ran when its block was left"
                n.range = f.at
                return n
            } case NullWhy::Through {
                n.msg = f"'{nm}' may be changed here, through a pointer to it"
                return n
            } case NullWhy::Aliased {
                n.msg = f"this call runs a closure that holds a pointer to '{nm}', so it may change '{nm}'"
                return n
            } case NullWhy::Atomic {
                n.at = SourceRange().start
                n.msg = f"an atomic is read again at every use; copy it first ('var q = {nm}') and check that"
                return n
            } case NullWhy::Escaped {
                n.msg = f"a pointer to '{nm}' escapes here; any call after it, or a write through it, may change '{nm}'"
                return n
            } default {
                0
            }
        }

        if f.place.size() == 0 {
            return n
        }

        var *root = f.place[0]
        if f.place.size() > 1 {
            var *last = f.place[f.place.size() - 1]
            n.at  = last->range.start
            n.msg = f"'{unwrap!(self.tu)->decl_name(last)}' is declared nullable here"
            return n
        }

        n.at = root->range.start
        if self._ptr_captured(root) {
            n.msg = f"'{nm}' is reached through a pointer the closure captured: anything holding that pointer may change it, so it may be null on entry"
            return n
        }

        if self._captured(root) {
            n.msg = f"'{nm}' is captured by the closure: inside it, '{nm}' is as it was where the closure was made, less what the closure assigns it"
            return n
        }

        if isa<ParamDecl>(root) {
            n.msg = f"'{nm}' is a nullable parameter; it may be null on entry"
            return n
        }

        if f.global {
            n.msg = f"'{nm}' is global; it may be null on entry to any function"
            return n
        }

        n.msg = f"'{nm}' is declared nullable here"
        return n
    }

    /// The current body is a closure's and `d` is declared outside it: a
    /// capture (closure_declares; a decl from another file is outside too).
    priv fn _captured(self, d: *Decl?) -> bool {
        if self._frames.is_empty() {
            return false
        }

        var *c? = self._frames[self._frames.size() - 1].closure
        if c == &null || d == &null {
            return false
        }

        return !closure_declares(c, d)
    }

    /// `d` is a variable a closure around this body captures by pointer,
    /// so the place rooted at it is `*x` (null_place_of). The walk is
    /// ExprTyper::_capture_view's: an inner closure that copies an outer
    /// one's pointer capture holds the pointer too.
    priv fn _ptr_captured(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var i = self._frames.size()
        while i > 0 {
            i = i - 1
            var *c? = self._frames[i].closure
            if c == &null {
                return false
            }

            if closure_declares(c, d) {
                return false
            }

            for var k: usize = 0; k < c->captures.size(); ++k {
                var *cap = c->captures.get(k)
                if !cap->by_ptr {
                    continue
                }

                if cap->name != &null {
                    if unwrap!(cap->name)->resolved_decl == d {
                        return true
                    }

                    continue
                }

                if null_flow_is_global(d) || isa<ParamDecl>(d) && cast<ParamDecl>(d)->is_self {
                    continue
                }

                return true
            }
        }

        return false
    }

    /// A place rooted at `d` may be written by code the analysis does not
    /// see, at any call: a global or static (3.8), or `*x` through a pointer
    /// capture, whose variable anything holding a pointer to it may write
    /// while the closure runs (3.7). Such a fact is `global`: every call
    /// makes it Maybe, and a loop or a `try` drops it at its head.
    priv fn _shared(self, d: *Decl) -> bool {
        return null_flow_is_global(d) || self._ptr_captured(d)
    }

    /// ## the 4.1 trap

    /// The `||` `n` is about to type its right side. When its left side is
    /// an unparenthesized `t && y` whose `t` tests a place present, start
    /// holding the access errors of the right side. True when a trap was
    /// pushed (trap_end() must follow).
    fn trap_begin(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        var *l = n->lhs
        if is_null_addr(l) || !isa<Expressions::BinaryOperatorExpr>(l) {
            return false
        }

        var *a = cast<Expressions::BinaryOperatorExpr>(l)
        var k  = a->op_token.kind
        if a->resolved_op != &null || k != TokenKind::OpAmpAmp && k != TokenKind::KwAnd {
            return false
        }

        if is_null_addr(a->rhs) || is_null_addr(n->rhs) {
            return false
        }

        var t = null_test_of(a->lhs)
        if t.operand == &null || !t.present {
            return false
        }

        var place = null_place_of(t.operand)
        if place.size() == 0 {
            return false
        }

        // y must not itself decide the place, or the parenthesized form
        // would not leave it NonNull on z's path.
        var yt = null_test_of(a->rhs)
        if yt.operand != &null {
            var yp = null_place_of(yt.operand)
            if null_place_eq(&yp, &place) {
                return false
            }
        }

        var tr = NullTrap{}
        tr.place    = place
        tr.open_at  = a->rhs->range.start
        tr.close_at = n->rhs->range.end
        self._traps.push(tr)
        return true
    }

    /// The trap's right side is typed. Its held errors are reported now:
    /// with the fix-it when every one of them reads the tested place (then
    /// the parentheses make every use legal), plainly otherwise.
    fn trap_end(self) {
        if self._traps.size() <= self._traps_base() {
            return
        }

        var tr  = self._traps.remove(self._traps.size() - 1)
        var all = tr.held.size() > 0
        for var i: usize = 0; i < tr.held.size(); ++i {
            if !tr.held[i].on_trap {
                all = false
            }
        }

        for var i: usize = 0; i < tr.held.size(); ++i {
            var h               = tr.held[i].copy()
            var fix: *NullTrap? = &null
            if all && i == 0 {
                fix = &tr
            }

            // An enclosing trap may hold it again; it was already decided
            // here, so it is emitted.
            self._emit(h.e, h.range, h.fact, fix)
        }
    }
}
