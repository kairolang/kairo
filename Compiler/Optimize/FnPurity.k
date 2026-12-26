/// --- The Kairo Project -------------------------- Optimize/FnPurity.k --- ///
///
/// Enforces `const fn` and `@pure`: what a function that promises to
/// be a function of its inputs may touch. With -finfer-purity (on
/// unless -fno-infer-purity), also finds the functions that keep
/// the promise without saying so.
///
///   \detail
///     Both promises become C++ attributes, and clang optimizes on them
///     without looking (measured with the bundled clang, declaration only):
///
///       `[[gnu::const]]`  memory(none) nounwind willreturn nofree nosync:
///                         an unused call is deleted, repeated calls are
///                         merged even across a store.
///       `[[gnu::pure]]`   memory(read) nounwind willreturn nofree: an
///                         unused call is deleted, repeats are merged unless
///                         a store intervenes.
///
///     A body that breaks the promise therefore miscompiles silently, so the
///     promise is checked here, in the Kairo body, where the user can be
///     pointed at the offending line. Every rule is SC200E. The rules are
///     the attributes' contract, one by one (Compiler/Spec/SemanticChecks.md
///     "FnPurityCheck" has the list with the reasons):
///
///       the function   returns a value (on a `void` result clang ignores
///                      both attributes), returns at all (`-> !`), does not
///                      unwind (`@unwind`), is not virtual or a requirement
///                      (a call through the base would carry the promise to
///                      an override that never made it), is not a generator
///                      or `async` (the frame is allocated), and its result
///                      type owns nothing (making one allocates), and it
///                      takes no relocatable value with a destructor by
///                      value (the callee destroys that parameter; under
///                      the Microsoft C++ ABI, any value with one).
///       const fn       reads strictly its inputs: no global or static (a
///                      record's `static` field included; an `eval`
///                      constant is a value, not memory), no dereference,
///                      no field read through a pointer or of a field that
///                      is a C++ reference, no read of a parameter passed
///                      by reference (`@inout`, `@move`, `const p: Record`,
///                      a fixed array, `self`), no `static` local:
///                      memory(none) lets clang
///                      move the call across a store to it. A type pack's
///                      elements are inputs that arrive as references, so
///                      Speller::fn_attrs spells such a function pure.
///       @pure          may read memory, never write it: no write to a
///                      global or static, no assignment through a pointer
///                      or to a place a call or a user operator gives.
///       both           call only const fns, @pure fns, eval fns and the
///                      side-effect-free intrinsics (a user operator, a
///                      conversion operator and a constructor are calls,
///                      and so are two that no node shows: an implicit
///                      conversion's `@implicit op as`, judged at the
///                      converted expression from SemaContext::
///                      implicit_convs, and a `match` pattern's test of a
///                      record against a constant, its `op ==`, judged at
///                      the pattern);
///                      no default that breaks a rule: a value built from
///                      nothing, or by braces that leave a field out, runs
///                      field initializers and constructors no node shows
///                      (Substitution::add_default_runs lists them). An
///                      initializer is judged at the construction, as the
///                      expression it is or, after FieldInitLowering, as the
///                      method it became, which has a verdict of its own;
///                      no variable whose initializer runs at its first use
///                      (a `static` local, a `thread` variable), unless it
///                      is a constant;
///                      no function value and no interface requirement; no
///                      value that owns memory (a local, a temporary, a
///                      literal or a by-value argument copy of a type whose
///                      copy or destructor is not trivial: a string, a
///                      vector, an f-string); no `for ... in` over
///                      anything but a range, a fixed array or a pack (the
///                      iterator calls are not lowered yet); no `assert`, `unwrap!`,
///                      asserting downcast, `delete`, inline C++, `spawn`,
///                      `thread` or `await`; const also no checked downcast
///                      (it reads the object's vtable) and no volatile read.
///
///     `panic` is a return (a tagged result value, no unwinding), so a
///     `panic` statement is allowed; what it builds follows the rules above.
///
///   \par Inference
///     It runs unless -fno-infer-purity. Without -finfer-purity a verdict
///     only answers the check of a written promise, and no function of a
///     user file is spelled with an attribute or the speculatable mark,
///     written or inferred (Speller::may_mark).
///     settle() runs this same rule set, silent, over every eligible function
///     of the TU that made no promise, as a greatest fixpoint over the call
///     graph: every candidate starts at const, and each round lowers one
///     that breaks the rules to pure, then to none, until nothing changes.
///     The result is FunctionDecl::inferred_purity on every link of the
///     chain, which Speller::fn_attrs spells on declarations and
///     definitions alike. It runs on the LOWERED tree, right before
///     ParamPassInference (which then leaves an inferred-const function's
///     parameters by value, as for a written one), so it sees every call a
///     lowering minted; a node kind it does not know makes the function
///     impure. A callee's verdicts (level, proof, speculation) count only
///     when it is in this TU or in a file that does not import this TU
///     (_settled): those are done before this TU's Sema runs in every
///     graph. A callee in this TU's import cycle counts as impure,
///     whichever of the two ran first: that order follows the entry, and
///     the verdict is spelled in every TU that declares the callee, so it
///     must be the same in every graph that holds them.
///
///   \par What is known (settle)
///     The silent walks start from "has an effect". This is the whole list
///     of what they take as known, per kind, with every part of it that is
///     asked. A new node kind is added here and to the function named, and
///     a function that answers "known" at its end is wrong. An effect that
///     is certain breaks the promise. What no line names may have one
///     (_unknown): the promise, written or inferred, is kept, and neither
///     the function nor a caller of it gets a mark (purity_withheld).
///     A method of a class with a vptr gets none either: a C++ base's virtual
///     is overridden without a word (_in_polymorphic).
///
///     A callee counts as read only when it is certain that its body runs.
///     So a generic function and a member of a generic type get no mark,
///     whatever the body says (_certain): C++ resolves its operations again
///     for each instance, and a specialization, which may stand in any file,
///     runs another body under the pattern's mark. A call of one is known
///     only when its arguments name a specialization (_served).
///
///     A node that names no function is no proof that none runs when an
///     operand's type comes from C++, whether it is written by its own name
///     or an alias's: overload resolution may choose a template the tree does
///     not show. So a copy, a move, an assignment and an end of a C++ class,
///     alone or inside a Kairo type, are known only when clang's lookup found
///     the trivial member (_owns), the operators of a C++ enum are not known
///     without the function called (_builtin), and neither is `&` of either
///     (_own_address). A call, and an operator of a C++ class, name the
///     function overload resolution chose, templates among the candidates.
///
///       every expression   its kind (_known_expr); its type holds no
///                          volatile memory at any depth (_holds_volatile).
///       literals           nothing more; an f-string is refused
///                          (visit_string_literal_expr). A braced list is
///                          of a type C++ does not declare; the fields and
///                          bases braces leave out are "a value built".
///       a name             what it names: a global by its storage, type
///                          and first-use initializer, a variable, a
///                          parameter, a function, a variant, a static or
///                          eval field (_known_name). A type is a name only
///                          before `::`.
///       a path (`a.b->c`)  the base as an expression; then every step: its
///                          field or method, how it is written, the pointer
///                          it goes through, what that points at, and that
///                          no conversion is left on it (_known_step); the
///                          type it gives; each field's type
///                          (_volatile_what).
///       `a[i]`             the operator called, else the base is a pointer,
///                          a fixed array or a lane vector; both operands;
///                          the pointee; the element's type.
///       a unary operator   the function called, else the operand is
///                          _builtin; `*` a pointer; `&` an operand with no
///                          `operator&` of its own or of a base
///                          (_own_address); `++`, `--` a write.
///       a binary operator  the function called, else both operands
///                          _builtin; a divisor by its value in its own type.
///       an assignment      the function called, else for `=` that the value
///                          is only its bytes (_owns) and a C++ class takes
///                          its own type, for the others both sides _builtin;
///                          the target (_write).
///       a cast             the function or constructor called, else that it
///                          is the operand itself, a nullable around it or
///                          between two _simple types; that it marks no
///                          moved-from local.
///       a call             that it is certain which body runs (_served): a
///                          function that is not generic, or the
///                          specialization its arguments name, but none a
///                          class may override, no C/C++ function, which
///                          another header may overload or specialize, unless
///                          it is clang's builtin or the C library's
///                          (_c_library_call), and none of a file whose C++
///                          namespace a header opens (_rivalled); that
///                          function's own verdict, or
///                          clang's; every parameter has its argument
///                          (_placed_copies); every argument's copy, unless the parameter is passed by
///                          reference (_arg_copy); the value and the place it
///                          gives (_made, _through).
///       a value built      its type is known; every constructor, base and
///                          field initializer that runs, each by its own
///                          verdict or its constant (_run_defaults,
///                          _default); a constructor with a parameter is
///                          not known.
///       `if` as a value    every condition _simple; the arms; that the value
///                          is only its bytes.
///       a block as a value its statements; that the value is only its bytes.
///       a statement        its kind, a condition _simple, and that a
///                          value it discards is only its bytes
///                          (_known_stmt).
///       a declaration      a local: its type, its initializer, else a value
///                          built. A local type or function runs nothing.
///       a `thread` or      its initializer is a constant. A C++ one's is
///       `static` variable  not in the tree: clang gave its value, or it may
///                          run code, and does when clang found it is no
///                          constant (ffi_first_use).
///
///     A type parameter's value is more than its bytes (_owns), so none is
///     copied, compared or dropped under a mark, and what an instance binds
///     (a volatile type among them) changes no verdict.
///
///   \par Termination (settle)
///     `willreturn` is a promise the rules above do not check: a body that
///     loops forever or recurses without end keeps every one of them, and
///     clang deletes an unused call to it, or folds the loop away. So every
///     function with a level, written or inferred, also needs a proof that
///     it returns (FunctionDecl::purity_proof), and the C++ attribute is
///     spelled only on a proven one. A body is proven when it has no
///     `while`, `loop`, C-style `for` or label/jump (a `for` over a range, a
///     fixed array or a slice is bounded: WhileLoopStmt::bounded), and
///     every callee is proven, an eval fn, a side-effect-free intrinsic or
///     a C/C++ function clang itself calls const or pure. The proof is a
///     least fixpoint over the TU's call graph, so a function on a call
///     cycle (direct recursion included) is never proven. An inferred
///     function that is not proven loses its level; a written one keeps
///     its Kairo promise and its checks, and only the attribute is left
///     out.
///
///   \par Crashes (settle)
///     A crash is a way not to return: under either attribute clang deletes
///     it with an unused call, or moves it past a print. So a function whose
///     body can crash, or calls one that can, is PurityProof::Crashes and
///     gets no attribute (_crashes has the callers):
///
///       an integer `/` or `%`   unless the divisor is a constant other
///                               than zero (_nonzero). `MIN / -1` wraps.
///       a checked index         into a fixed array, a runtime array or a
///                               lane vector, where no pass proved it in
///                               range (checked_array_index).
///       a runtime array         the length check of a parameter, the size
///                               check of a local and of `sizeof [T; n]`.
///
///     Every other crash is a call of a `-> !` function on the lowered tree,
///     so its caller is unproven already. What the program must not do
///     (index a pointer past its object, a false `@assume`) is no crash.
///     An eval fn runs only at compile time. The level stays, inferred ones
///     too: the result is still a function of the inputs, and a `const` or
///     `@pure` function in another file may call this one.
///
///   \par Speculation (settle)
///     A proven function is also `speculatable` (FunctionDecl::speculatable)
///     when a call of it may be evaluated on arguments the program never
///     passed it, provided every pointer reachable from those arguments is
///     valid: a block scan tests a predicate on elements past the one that
///     ends the scan (Lib/std/iter.k). The promise and the proof leave open
///     three things such a call must not do, so the Prove walk records each:
///
///       stop the program   every crash above, an integer `/` or `%` whose
///                          divisor is not a nonzero literal, an index that
///                          is no operator's call (a fixed array, a
///                          pointer), an `unsafe` block or expression, a
///                          call of anything but a speculatable function, an
///                          eval fn or an intrinsic that holds for every
///                          argument (not `assume`, `unreachable`,
///                          `assume_aligned`, nor a C/C++ function).
///       read through a     every dereference (`*e`, `e->x`) is of a path
///       pointer its        from a parameter: the parameter, what a path
///       arguments do not   points at, a field of one, the address of one
///       reach              or of a number. A call, a method and a user
///                          operator are handed only such paths and numbers
///                          (`bool` and `char` count as numbers here).
///                          Nothing but a number is assigned or stepped, and
///                          no global or static but a number is read. So
///                          pointer arithmetic, which safe code may write
///                          unchecked (`*(*p + 1)`), a local that holds a
///                          pointer (unset, or stepped past the argument)
///                          and a pointer a callee returns are never read
///                          through.
///       run for long       no loop. With the proof's "no call cycle" the
///                          work of one call is bounded by the program's
///                          text, whatever its arguments hold. A loop
///                          bounded by a value proves that the call returns
///                          and nothing about its cost, which a scan would
///                          pay for elements the program never tests.
///
///   Phase: CHECK (after ExprTyper: reads resolved declarations and types;
///          before every lowering, so it sees only what the user wrote and
///          its diagnostics name the user's own constructs; the two calls a
///          lowering or EmitIR makes from them are modelled above).
///          settle(): LOWER, after StringLowering, before ParamPassInference.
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
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_bases,
    decl_extension_of,
    decl_fields,
    decl_generic_params,
    decl_in_generic_scope,
    decl_is_ctor,
    decl_is_file_main,
    decl_is_imported,
    decl_is_requirement,
    decl_spec_kind,
    field_has_init,
    fn_keeps_value_params,
    is_field_init_thunk,
    is_global_storage,
    names_global_storage,
    param_is_plain_value,
    peel_ref,
    plain_enum_of,
    tu_of,
    type_may_be_destructive,
    value_param_rule,
}
import AST::ExprFacts::{
    callee_decl,
    checked_array_index,
    checked_lane_index,
    runtime_array_of,
    runtime_param_extent,
}
import AST::Kind::ExprKind::ExprKind
import AST::Kind::PatternKind::PatternKind
import AST::Kind::StmtKind::StmtKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::{
    LangAttrs,
    WellKnownType,
    is_atomic_helper,
}
import AST::Mixin::FFILinkage::LinkageKind
import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    RecordType,
    canon_has_atomic,
    canon_has_volatile,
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
    AbiKind,
    AdtRole,
    ClassDecl,
    EnumDecl,
    EnumVariantDecl,
    FieldDecl,
    FieldFold,
    FnBodyKind,
    FunctionDecl,
    GenericParamDecl,
    ModuleDecl,
    ParamDecl,
    ParamOwner,
    PurityLevel,
    PurityProof,
    SpecKind,
    TransferKind,
    VariableDecl,
    adt_role_only_reads,
}
import AST::Node::Expressions
import AST::Node::Patterns::{
    ConstructorPattern,
    LiteralPattern,
    UnresolvedConstructorPattern,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    IntegerLiteralExpr,
    NamedIdentExpr,
    StringLiteralExpr,
}
import AST::Node::Statements::{
    Binding,
    ConditionalStmt,
    DeclStmt,
    DestructuringDeclStmt,
    ExpressionStmt,
    IndexedForStmt,
    IterKind,
    RangedForStmt,
    ReturnStmt,
    RuntimeAssertStmt,
    WhileLoopStmt,
}
import AST::Node::Types::{
    NullableType,
    TypeOfType,
}
import AST::OperatorFacts::OperatorFacts
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types::ParamPass
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Native::ClangPurity::{
    clang_builtin_purity,
    clang_decl_purity,
}
import Sema::Check::ClassLifecycle::{
    LifecycleTri,
    lifecycle_of,
}
import Sema::Check::ConstEval::ConstEval
import Sema::Check::FfiRefReturn::is_cxx_ref_canonical
import Sema::Foreign::ForeignInstantiate::ForeignInstantiate
import Sema::Lower::LowerSynth::LowerSynth
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::LaneRules::as_lane
import Sema::Type::Substitution::{
    DefaultRuns,
    Substitution,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// What one walk over the items does. run() is one Check. settle() is one
/// Collect, then (-finfer-purity) Infer rounds to a fixpoint, then one
/// Prove walk per function with a level, then back to Check.
pub enum PurityWalk derives u8 {
    Check = 0, ///< report every broken promise.
    Collect,   ///< visit_function_decl only gathers candidates.
    Infer,     ///< a silent walk: a broken rule, or a node kind the rules do not know, sets _fail.
    Prove,     ///< a silent walk that records the body's unbounded loops and its callees (settle).
}

/// Which rule of a written promise a body breaks (rule_code).
pub enum PurityRule derives u8 {
    Always = 0, ///< a rule with no row of its own.
    Construct, ///< a constructor that no call shows: a local's, a field's, an element's, a base's.
    FieldDefault,   ///< the initializer of a field that a construction leaves out.
    Specialization, ///< a specialization that answers the call and promises nothing.
    CxxDefault,     ///< the default of a C++ parameter.
    ThreadUse,      ///< a `thread` variable whose initializer runs at its first use.
    StaticLocal,    ///< a `static` or `thread` local whose initializer is no constant.
    Volatile,       ///< a part of a volatile object, a volatile parameter, `->` to a volatile.
    Assign,         ///< the assignment of a value of an owning type.
    GivenRead,      ///< in a const fn, a read of the place a call or a user `op []` gives.
    Operand,        ///< the copy of an operand of a user operator or a conversion.
    Copy,           ///< the copy of an argument that is a place, and no name, path or element.
    GivenWrite,     ///< a write to the place a call or a user `op []` gives.
}

/// The table of the rules: breaking any of them is an error. A function that
/// promised nothing is inferred by the same table.
priv fn rule_code(r: PurityRule) -> DiagID {
    match r {
        case PurityRule::Always {
            return DiagID::SC200E
        } case PurityRule::Construct {
            return DiagID::SC200E
        } case PurityRule::FieldDefault {
            return DiagID::SC200E
        } case PurityRule::Specialization {
            return DiagID::SC200E
        } case PurityRule::CxxDefault {
            return DiagID::SC200E
        } case PurityRule::ThreadUse {
            return DiagID::SC200E
        } case PurityRule::StaticLocal {
            return DiagID::SC200E
        } case PurityRule::Volatile {
            return DiagID::SC200E
        } case PurityRule::Assign {
            return DiagID::SC200E
        } case PurityRule::GivenRead {
            return DiagID::SC200E
        } case PurityRule::Operand {
            return DiagID::SC200E
        } case PurityRule::Copy {
            return DiagID::SC200E
        } case PurityRule::GivenWrite {
            return DiagID::SC200E
        }
    }
}

priv fn rule_refuses(r: PurityRule) -> bool {
    return rule_code(r) == DiagID::SC200E
}

pub class FnPurityCheck derives RecursiveASTVisitor<FnPurityCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil
    priv var _ml: MemberLookup
    /// The function whose body is being walked and the promise it made. A
    /// nested function swaps both for its own for the length of its body
    /// (visit_function_decl).
    priv var _f:     *FunctionDecl? = null
    priv var _level: PurityLevel    = PurityLevel::None
    /// Which walk this is (see PurityWalk). Under Infer, rules break
    /// silently into _fail instead of reporting.
    priv var _walk:  PurityWalk      = PurityWalk::Check
    priv var _fail:  bool            = false
    priv var _cands: [*FunctionDecl]
    /// The Prove walk's findings for the function being walked: a loop
    /// whose end is not proven, a callee that is not proven, and the
    /// callees whose proof is still Pending (appended to _deps).
    priv var _unbounded: bool = false
    priv var _bad_call:  bool = false
    /// The Prove walk met something whose effects are not certain (_unknown):
    /// the function keeps its level and gets no mark.
    priv var _withheld: bool            = false
    priv var _deps:     [*FunctionDecl]
    /// The entries of _deps, by index, that decide the mark alone (_spare).
    priv var _spared:  llvm::DenseMap<u64, u8>
    priv var _sparing: bool                    = false
    /// The fixpoints' rows by the first link of each function's chain, and
    /// per row the rows that read its verdict (_readers).
    priv var _row_of:  llvm::DenseMap<u64, u64>
    priv var _read_by: [[usize]]
    /// The Prove walk met something a call on values the program never
    /// passed must not do: stop the program, read through a pointer the
    /// arguments do not reach, or loop. The function is not speculatable
    /// (header, "Speculation").
    priv var _traps: bool = false
    /// The Prove walk met something that can crash on the arguments the
    /// function was given (header, "Crashes"). Set through _crashes alone.
    priv var _crash: bool = false
    /// Inferred levels kept, and the inferred levels the termination proof
    /// took away, by the reason it failed first: a loop in the function's
    /// own body, or a call (a callee not proven, or a call cycle).
    /// n_crash: the kept ones that get no attribute, as the function can crash.
    pub var n_const:     usize = 0
    pub var n_pure:      usize = 0
    pub var n_lost_loop: usize = 0
    pub var n_lost_call: usize = 0
    pub var n_crash:     usize = 0
    /// _settled's answer per callee file: 1 settled, 2 not.
    priv var _settled_fid: llvm::DenseMap<u64, u8>
    /// Per type whether it holds volatile memory: 1 yes, 2 no.
    priv var _vol_known: llvm::DenseMap<u64, u8>
    /// Errors the Check walk has reported. _target_quiet: the assignment or
    /// step just visited had its target's write reported, so _dispatch_target
    /// walks that target with _quiet set: a write is not also a read, a
    /// dereference or an index of the same place.
    priv var _n_reported:   usize = 0
    priv var _target_quiet: bool  = false
    priv var _quiet:        bool  = false
    /// The Check walk is inside these fields' initializers, outermost first,
    /// for the construction at _built_at: what breaks a rule there is
    /// reported at the construction, with a note at the initializer.
    priv var _defaults: [*FieldDecl]
    priv var _built_at: SourceRange
    /// _constant is inside a field's own initializer, where `self` is the
    /// object being built (_reads_beside).
    priv var _in_field: bool = false
    /// The name about to be walked stands for a type or a scope (a literal's
    /// type, the head of a `::` path), so it reads nothing.
    priv var _type_name: *Expr? = null

    pub fn FnPurityCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
        self._ml = MemberLookup(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        self._walk_items()
    }

    priv fn _walk_items(self) {
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # entry points

    /// The body is walked here rather than left to the default traversal so
    /// the promise in force can be restored afterwards: a local function
    /// inside a `const fn` makes its own promise (or none), not its parent's.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if is_null_addr(n) {
            return true
        }

        if self._walk == PurityWalk::Collect {
            // A local function is never a candidate (nothing outside its
            // parent names it), so bodies are not entered.
            if !n->is_poisoned() {
                self._cands.push(n)
            }

            return false
        }

        // Inference and the proof: a nested function is its own question,
        // never asked.
        if self._silent() {
            return false
        }

        if n->is_poisoned() {
            return true
        }

        var *saved_f? = self._f
        var saved_m   = self._level
        self._f     = n
        self._level = PurityLevel::None
        if n->is_const_fn {
            self._level = PurityLevel::Const
        } else if n->is_pure {
            self._level = PurityLevel::Pure
        }

        if self._level != PurityLevel::None {
            self._check_head(n)
        }

        self._walk_body(n)

        self._f     = saved_f
        self._level = saved_m
        return false
    }

    /// The one silent walk of a function, for Infer and Prove alike: what its
    /// head gives or takes is asked with the body.
    priv fn _walk_fn(self, f: *FunctionDecl) {
        self._check_head(f)
        if !self._fail {
            self._walk_body(f)
        }
    }

    priv fn _walk_body(self, n: *FunctionDecl) {
        if n->body_block != &null {
            self.dyn()->traverse_block(unwrap!(n->body_block))
        } else if n->body_expr != &null {
            self.dyn()->dispatch_expr(n->body_expr)
        }
    }

    /// Every purity verdict of the TU: -finfer-purity's inference when
    /// `infer`, then the termination proof of every function with a level,
    /// written or inferred. PRE: every lowering ran, ParamPassInference has
    /// not.
    pub fn settle(self, infer: bool) {
        self._walk = PurityWalk::Collect
        self._walk_items()
        self._walk = PurityWalk::Check

        var live: [*FunctionDecl]
        if infer {
            self._infer(&live)
        }

        self._prove()

        for var i: usize = 0; i < live.size(); ++i {
            var p = (live[i]->inferred_purity as PurityLevel)
            if p == PurityLevel::Const {
                self.n_const += 1
            }

            if p == PurityLevel::Pure {
                self.n_pure += 1
            }
        }
    }

    /// -finfer-purity over the collected candidates; `live` receives the
    /// ones inference asked about.
    priv fn _infer(self, live: *[*FunctionDecl]) {
        // The candidates, all optimistic: const until shown otherwise.
        for var i: usize = 0; i < self._cands.size(); ++i {
            var *f = self._cands[i]
            if !self._inferable(f) {
                continue
            }

            live->push(f)
            self._stamp(f, PurityLevel::Const)
        }

        // Greatest fixpoint: a level only ever falls, so this ends after at
        // most two falls per candidate. A body is walked again only once a
        // callee it read has fallen: nothing else the walk reads changes.
        self._walk = PurityWalk::Infer
        self._file_rows(live)
        var due: [bool]
        due.resize(live->size(), true)
        var changed = true
        while changed {
            changed = false
            for var i: usize = 0; i < live->size(); ++i {
                var *f  = (*live)[i]
                var cur = (f->inferred_purity as PurityLevel)
                if !due[i] || cur == PurityLevel::None {
                    continue
                }

                due[i] = false
                self._deps.clear()

                var lvl = PurityLevel::None
                if cur == PurityLevel::Const && self._passes(f, PurityLevel::Const) {
                    lvl = PurityLevel::Const
                } else if self._passes(f, PurityLevel::Pure) {
                    lvl = PurityLevel::Pure
                }

                if lvl != PurityLevel::None {
                    self._reads(i, 0, self._deps.size())
                }

                if lvl != cur {
                    self._stamp(f, lvl)
                    self._wake(f, &due)
                    changed = true
                }
            }
        }

        self._deps.clear()
        self._walk = PurityWalk::Check
    }

    /// `fns` are the rows of the fixpoint about to run, with no reader yet.
    priv fn _file_rows(self, fns: *[*FunctionDecl]) {
        self._row_of.clear()
        self._read_by.clear()
        for var i: usize = 0; i < fns->size(); ++i {
            self._row_of[(*fns)[i]->first_decl() as usize as u64] = i as u64
            self._read_by.push([])
        }
    }

    /// The row of `f`, through whichever link of its chain; usize::MAX when
    /// it has none.
    priv fn _row(self, f: *FunctionDecl) -> usize {
        var it = self._row_of.find(f->first_decl() as usize as u64)
        return if (it != self._row_of.end()) => (it->second as usize) else => usize::MAX
    }

    /// Row `i` read the verdicts of _deps[lo..hi).
    priv fn _reads(self, i: usize, lo: usize, hi: usize) {
        for var k = lo; k < hi; ++k {
            var r = self._row(self._deps[k])
            if r == usize::MAX {
                continue
            }

            var n = self._read_by[r].size()
            if n == 0 || self._read_by[r][n - 1] != i {
                self._read_by[r].push(i)
            }
        }
    }

    /// The verdict of `f` changed: every row that read it is due again.
    priv fn _wake(self, f: *FunctionDecl, due: *[bool]) {
        var r = self._row(f)
        if r == usize::MAX {
            return
        }

        for var k: usize = 0; k < self._read_by[r].size(); ++k {
            (*due)[self._read_by[r][k]] = true
        }
    }

    /// The termination proof (header, "Termination"). One Prove walk per
    /// function with a level records whether its own body is bounded and
    /// which callees it waits on; then a least fixpoint: a function is
    /// proven once every callee it waits on is, or Crashes when it or one of
    /// them can crash. Whatever is still Pending sits on a call cycle or
    /// waits on one, and is not proven.
    priv fn _prove(self) {
        var fns:    [*FunctionDecl]
        var levels: [PurityLevel]
        // The nodes are this TU's bodies. A link without one (a forward
        // declaration, an import) proves nothing: its proof is the
        // definition's, read through _proof_of.
        for var i: usize = 0; i < self._cands.size(); ++i {
            var *f  = self._cands[i]
            var lvl = self._level_of(f)
            if lvl == PurityLevel::None || f->is_poisoned() {
                continue
            }

            if f->body_block == &null && f->body_expr == &null {
                continue
            }

            if f->is_imported() || f->ffi_linkage != LinkageKind::None {
                continue
            }

            fns.push(f)
            levels.push(lvl)
            self._mark(f, PurityProof::Pending)
            self._speculate(f, false)
        }

        if fns.is_empty() {
            return
        }

        // Per function: 0 its body is bounded and every callee is proven
        // or Pending, 1 a loop, 2 a call; and its Pending callees, as the
        // range [dep_lo[i], dep_lo[i + 1]) of _deps.
        var why:    [u8]
        var dep_lo: [usize]
        // Per function: its own body can stop the program on some values
        // (header, "Speculation"), and on the ones it is given ("Crashes").
        var traps:   [bool]
        var crashes: [bool]
        var held:    [bool]
        self._deps.clear()
        self._spared.clear()
        self._walk = PurityWalk::Prove
        for var i: usize = 0; i < fns.size(); ++i {
            var *f = fns[i]
            dep_lo.push(self._deps.size())
            self._f         = f
            self._level     = levels[i]
            self._fail      = false
            self._unbounded = false
            self._bad_call  = false
            self._traps     = f->is_unsafe()
            self._crash     = false
            // An operator of a class that names no function runs none only
            // while no header overloads it. A specialization of a pattern, in
            // whatever file, takes the pattern's mark in C++. A class may
            // override a method with no word at either when the virtual is a
            // C++ base's.
            self._withheld = !f->emits_purity()
                || self._rivalled(f)
                || !self._certain(f)
                || self._in_polymorphic(f)
                || self._addresses_self(f)
            for var j: usize = 0; j < f->params.size(); ++j {
                if runtime_param_extent(f->params[j]) != &null {
                    self._crashes()
                }
            }

            self._walk_fn(f)
            traps.push(self._traps)
            crashes.push(self._crash)
            held.push(self._withheld)
            var w: u8 = 0
            if self._unbounded {
                w = 1
            } else if self._bad_call || self._fail {
                w = 2
            }

            why.push(w)
        }

        dep_lo.push(self._deps.size())
        self._f     = &null
        self._level = PurityLevel::None
        self._walk  = PurityWalk::Check

        // A function is asked again only once a callee it waits on is proven.
        self._file_rows(&fns)
        for var i: usize = 0; i < fns.size(); ++i {
            self._reads(i, dep_lo[i], dep_lo[i + 1])
        }

        var due: [bool]
        due.resize(fns.size(), true)
        var changed = true
        // Once nothing else is proven, a callee that decides the mark alone
        // is waited on no more: the caller is proven without one.
        var last = false
        while changed || !last {
            if !changed {
                last = true
                for var i: usize = 0; i < fns.size(); ++i {
                    due[i] = true
                }
            }

            changed = false
            for var i: usize = 0; i < fns.size(); ++i {
                var *f = fns[i]
                if !due[i] || why[i] != 0 || f->purity_proof != (PurityProof::Pending as u8) {
                    continue
                }

                due[i] = false

                var all = true
                // Every callee it waited on is decided by now: speculatable
                // or not for good.
                var spec  = !traps[i]
                var crash = crashes[i]
                var hold  = held[i]
                for var k = dep_lo[i]; k < dep_lo[i + 1]; ++k {
                    var p = self._proof_of(self._deps[k])
                    if p == PurityProof::Crashes {
                        crash = true
                    } else if p != PurityProof::Proven && last && self._is_spared(k) {
                        hold = true
                    } else if p != PurityProof::Proven {
                        all = false
                        break
                    }

                    if !self._speculatable(self._deps[k]) {
                        spec = false
                    }

                    hold = hold || !self._deps[k]->emits_purity()
                }

                if all {
                    self._mark(
                        f,
                        if (crash) => (PurityProof::Crashes) else => PurityProof::Proven,
                    )

                    self._speculate(f, spec)
                    self._withhold(f, hold)
                    self._wake(f, &due)
                    changed = true
                }
            }
        }

        for var i: usize = 0; i < fns.size(); ++i {
            var *f = fns[i]
            if f->purity_proof == (PurityProof::Proven as u8) {
                continue
            }

            if f->purity_proof == (PurityProof::Crashes as u8) {
                if !self._written(f) {
                    self.n_crash += 1
                }

                continue
            }

            self._mark(f, PurityProof::Unproven)
            if self._written(f) {
                continue
            }

            self._stamp(f, PurityLevel::None)
            if why[i] == 1 {
                self.n_lost_loop += 1
            } else {
                self.n_lost_call += 1
            }
        }

        self._deps.clear()
    }

    /// One silent walk of `f`'s head and body under promise `mode`.
    priv fn _passes(self, f: *FunctionDecl, level: PurityLevel) -> bool {
        self._f     = f
        self._level = level
        self._fail  = false
        self._walk_fn(f)
        self._f     = &null
        self._level = PurityLevel::None
        return !self._fail
    }

    /// Write `lvl` on every link of `f`'s chain: an importer's preamble
    /// spells the declaration from its own link, and the definition from
    /// this one, and both must carry the same attribute.
    priv fn _stamp(self, f: *FunctionDecl, level: PurityLevel) {
        var links = self._links(f)
        for var i: usize = 0; i < links.size(); ++i {
            links[i]->inferred_purity = level as u8
        }
    }

    /// Write `proof` on every link of `f`'s chain, for the same reason as
    /// _stamp.
    priv fn _mark(self, f: *FunctionDecl, proof: PurityProof) {
        var links = self._links(f)
        for var i: usize = 0; i < links.size(); ++i {
            links[i]->purity_proof = proof as u8
        }
    }

    /// Write the speculation verdict on every link of `f`'s chain, for the
    /// same reason as _stamp.
    priv fn _speculate(self, f: *FunctionDecl, yes: bool) {
        var links = self._links(f)
        for var i: usize = 0; i < links.size(); ++i {
            links[i]->speculatable = yes
        }
    }

    /// Write whether `f`'s marks are withheld on every link of its chain, for
    /// the same reason as _stamp.
    priv fn _withhold(self, f: *FunctionDecl, yes: bool) {
        var links = self._links(f)
        for var i: usize = 0; i < links.size(); ++i {
            links[i]->purity_withheld = yes
        }
    }

    /// `f`'s speculation verdict, from whichever link carries it.
    priv fn _speculatable(self, f: *FunctionDecl) -> bool {
        var unsafe *c = f->canonical_decl()
        return f->speculatable && self._settled(f->lexical_dc)
            || c != &null && c->speculatable && self._settled(c->lexical_dc)
    }

    /// The verdicts of a function written in `dc` are final and the same in
    /// every graph: it is in this TU (its fixpoint is this one), or in a file
    /// that does not import this
    /// one, transitively (an import of this TU, the builtin root's implicit
    /// one included, is done before this TU's Sema begins). A file that
    /// imports this one back shares its import cycle, and which of the two
    /// settled first follows the entry. A C or C++ declaration has no
    /// verdict to read and counts as settled.
    priv fn _settled(self, dc: *DeclContext?) -> bool {
        var *own? = self.sc->tu
        var *ft?  = tu_of(dc)
        if own == &null || ft == &null || ft == own {
            return true
        }

        var key = ft->fid as u64
        var it  = self._settled_fid.find(key)
        if it != self._settled_fid.end() {
            return it->second == (1 as u8)
        }

        var yes = !self.sc->imports_reach(ft->fid, own->fid, false)
        self._settled_fid[key] = if (yes) => (1) else => 2
        return yes
    }

    /// Inferred level `p` of a function written in `dc`, as this TU may read
    /// it (_settled); None otherwise.
    priv fn _inferred(self, p: u8, dc: *DeclContext?) -> u8 {
        if !self._settled(dc) {
            return PurityLevel::None as u8
        }

        return p
    }

    /// Every link of `f`'s redeclaration chain, `f` included.
    priv fn _links(self, f: *FunctionDecl) -> [*FunctionDecl] {
        var        out:   [*FunctionDecl]
        var unsafe *head                  = f->first_decl()
        var unsafe *cur                   = head
        var        guard: usize           = 0
        while cur != &null && guard < 64 {
            if (cur as usize) != (f as usize) {
                out.push(unsafe (cur as *FunctionDecl))
            }

            cur = cur->next_in_chain()
            guard += 1
            if cur == head {
                break
            }
        }

        out.push(f)
        return out
    }

    /// The promise `f` made in writing, on either link.
    priv fn _written(self, f: *FunctionDecl) -> bool {
        var unsafe *c = f->canonical_decl()
        return f->is_const_fn || f->is_pure || c != &null && (c->is_const_fn || c->is_pure)
    }

    /// The level `f` is held to: its written promise, else inference's
    /// verdict, on either link.
    priv fn _level_of(self, f: *FunctionDecl) -> PurityLevel {
        var unsafe *c = f->canonical_decl()
        if f->is_const_fn || c != &null && c->is_const_fn {
            return PurityLevel::Const
        }

        if f->is_pure || c != &null && c->is_pure {
            return PurityLevel::Pure
        }

        var p = self._inferred(f->inferred_purity, f->lexical_dc)
        if p == (PurityLevel::None as u8) && c != &null {
            p = self._inferred(c->inferred_purity, c->lexical_dc)
        }

        return p as PurityLevel
    }

    /// `f`'s termination proof, from whichever link carries it.
    priv fn _proof_of(self, f: *FunctionDecl) -> PurityProof {
        var unsafe *c = f->canonical_decl()
        var p = if (self._settled(f->lexical_dc)) => (f->purity_proof)
                else => (PurityProof::Unproven as u8)
        if p == (PurityProof::Unproven as u8) && c != &null && self._settled(c->lexical_dc) {
            p = c->purity_proof
        }

        return p as PurityProof
    }

    /// The Prove walk reached a call of `f`: an eval fn, a side-effect-free
    /// intrinsic, a proven function and a C/C++ function clang calls const
    /// or pure return; one that can crash makes the caller one; a Pending one
    /// is waited on; anything else leaves the caller unproven.
    priv fn _edge(self, f: *FunctionDecl, n: *Expressions::CallExpr? = null) {
        var unsafe *c = f->canonical_decl()
        if f->is_eval() || c != &null && c->is_eval() {
            return
        }

        if self._is_intrinsic(f) {
            if !self._assumes_nothing(f) {
                self._traps = true
            }

            return
        }

        var p = self._proof_of(f)
        if p == PurityProof::Proven {
            self._withheld = self._withheld || !f->emits_purity()
            if !self._speculatable(f) {
                self._traps = true
            }

            return
        }

        if p == PurityProof::Crashes {
            self._crashes()
            return
        }

        if p == PurityProof::Pending {
            if self._sparing {
                self._spared[self._deps.size() as u64] = 1
            }

            self._deps.push(f)
            return
        }

        if self._level_of(f) == PurityLevel::None && self._foreign_purity(f, n) != 0 {
            // A C/C++ function's promise says nothing of the arguments it
            // may be handed (`strlen` of a pointer the program never passed).
            self._traps = true
            return
        }

        self._bad_call = true
    }

    /// As _edge, for a call by a rule that only warns: the caller keeps its
    /// level and its proof, and gets no mark unless `f` keeps the promise too.
    priv fn _spare(self, f: *FunctionDecl, n: *Expressions::CallExpr?) {
        if self._walk != PurityWalk::Prove {
            return
        }

        var bad = self._bad_call
        self._bad_call = !self._callable(f, n)
        if !self._bad_call {
            self._sparing = true
            self._edge(f, n)
            self._sparing = false
        }

        if self._bad_call {
            self._unknown()
            self._traps = true
        }

        self._bad_call = bad
    }

    priv fn _is_spared(self, k: usize) -> bool {
        return self._spared.find(k as u64) != self._spared.end()
    }

    /// The intrinsics of _is_intrinsic that hold for every argument: the
    /// hints and the bit operations. `assume`, `assume_aligned` and `unreachable`
    /// are undefined when what they state is false, and `compare_mem` and
    /// `prefetch` take addresses nothing vouches for.
    priv fn _assumes_nothing(self, f: *FunctionDecl) -> bool {
        var nm = self._tu.decl_name(f)
        return nm == "__builtin_expect"
            || nm == "__builtin_expect_prob"
            || nm == "__builtin_unpredictable"
            || nm == "__builtin_is_constant_evaluated"
            || nm == "__builtin_target_info"
            || nm == "__builtin_ctz"
            || nm == "__builtin_clz"
            || nm == "__builtin_popcount"
            || nm == "__builtin_bswap"
            || nm == "__builtin_rotl"
            || nm == "__builtin_rotr"
    }

    /// The Prove walk reached a use of `d`. A global or static that may
    /// hold a pointer (anything but a builtin scalar) hands the function a
    /// pointer its arguments do not reach, so the function is not
    /// speculatable (header, "Speculation").
    priv fn _reads(self, d: *Decl?) {
        if self._walk != PurityWalk::Prove || !names_global_storage(d) {
            return
        }

        var *vd? = dyn_cast_if_present<VariableDecl>(d)
        var *t?  = if (vd != &null) => (vd->type_) else => &null
        var *fd? = dyn_cast_if_present<FieldDecl>(d)
        if fd != &null {
            t = fd->type_
        }

        if t == &null
            || t->canonical == &null
            || self._tu.kind_of(t->canonical) == BuiltinKind::COUNT {
            self._traps = true
        }
    }

    /// The Prove walk reached something that can crash on the arguments the
    /// function was given (header, "Crashes"), so on others too.
    priv fn _crashes(self) {
        self._crash = true
        self._traps = true
    }

    /// The Prove walk reached `a / b` or `a % b` (or the assigning form)
    /// with no user operator: a zero divisor crashes. Nothing does on
    /// floats, the only lanes that divide included. The function is
    /// speculatable only when `b` is a literal other than zero.
    priv fn _divides(self, lhs: *Expr, rhs: *Expr) {
        var *t? = self._expr_type(lhs)
        if t != &null && (self._tu.is_float(t) || as_lane(t) != &null) {
            return
        }

        var *r? = self._tu.strip_parens(rhs)
        if r != &null && isa<IntegerLiteralExpr>(r) {
            var *lit = cast<IntegerLiteralExpr>(r)
            if lit->imm != &null
                && (lit->imm->value_lo != 0 || lit->imm->value_hi != 0 || lit->imm->big != &null) {
                return
            }
        }

        if self._nonzero(r) {
            self._traps = true
        } else {
            self._crashes()
        }
    }

    /// The divisor `e` is known not to be zero at compile time: a constant
    /// ConstEval folds in the types the run time computes in, or `sizeof` / `alignof` of a type, whose zero is
    /// SC470E in every instance (ArrayIndexCheck). A runtime array's size is
    /// read when the program runs.
    priv fn _nonzero(self, e: *Expr?) -> bool {
        if e == &null {
            return false
        }

        if isa<Expressions::AlignOfExpr>(e) {
            return true
        }

        if isa<Expressions::SizeOfExpr>(e) {
            return runtime_array_of(cast<Expressions::SizeOfExpr>(e)->type_arg) == &null
        }

        var c = ConstEval(self.sc).value_of(e)
        return c.ok && !c.overflow && c.mag != 0
    }

    /// A number, a `bool` or a `char`: a value that holds no pointer.
    priv fn _plain(self, t: *Type?) -> bool {
        if t == &null || t->canonical == &null {
            return false
        }

        var k = self._tu.kind_of(t->canonical)
        return k != BuiltinKind::COUNT && k != BuiltinKind::Void
    }

    /// `e` is a path from a parameter of the function being walked: the
    /// parameter, what a path points at, a field of a path, or the address
    /// of a path or of a plain value. A pointer such a path gives is one
    /// the arguments reach (header, "Speculation"); a local, an arithmetic
    /// result and a call's result are not paths.
    priv fn _path(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<NamedIdentExpr>(x) {
            var *p? = dyn_cast_if_present<ParamDecl>(
                cast<NamedIdentExpr>(x)->resolved_decl,
            )

            if p == &null || self._f == &null {
                return false
            }

            for var i: usize = 0; i < self._f->params.size(); ++i {
                if self._f->params[i] == p {
                    return true
                }
            }

            return false
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->resolved_op != &null || u->fix != Expressions::UnaryOperatorExpr::Fix::Prefix {
                return false
            }

            if u->op_token.kind == TokenKind::OpStar {
                return self._path(u->operand)
            }

            return u->op_token.kind == TokenKind::OpAmp && self._sound(u->operand)
        }

        if isa<ChainExpr>(x) {
            var *c = cast<ChainExpr>(x)
            return self._chain_path(c, c->steps.size())
        }

        return false
    }

    /// The first `upto` steps of `c` read fields of a path.
    priv fn _chain_path(self, c: *ChainExpr, upto: usize) -> bool {
        if c->base == &null || !self._path(c->base) {
            return false
        }

        for var i: usize = 0; i < upto; ++i {
            var *st = c->steps.get(i)
            if st->access_kind == ChainExpr::AccessKind::ColonColon {
                return false
            }

            if st->target != ChainExpr::StepTarget::TupleIndex
                && (st->resolved_decl == &null || !isa_and_present<FieldDecl>(st->resolved_decl)) {
                return false
            }
        }

        return true
    }

    /// `e` may be handed to code that reads through what it is given: a
    /// plain value, or a path.
    priv fn _sound(self, e: *Expr?) -> bool {
        return self._plain(self._expr_type(e)) || self._path(e)
    }

    /// The Prove walk reached a dereference of `e`.
    priv fn _follows(self, e: *Expr) {
        if self._walk == PurityWalk::Prove && !self._path(e) {
            self._traps = true
        }
    }

    /// The Prove walk reached `e` handed to a callee: an argument, a
    /// receiver, a user operator's operand.
    priv fn _hands(self, e: *Expr?) {
        if self._walk == PurityWalk::Prove && !self._sound(e) {
            self._traps = true
        }
    }

    /// The Prove walk reached an assignment to `e`, or a `++` or `--` of
    /// it, with no user operator. A parameter that holds a pointer is a
    /// path only while it keeps the value it was passed, so nothing but a
    /// plain value is written.
    priv fn _rebinds(self, e: *Expr) {
        if self._walk == PurityWalk::Prove && !self._plain(self._expr_type(e)) {
            self._traps = true
        }
    }

    /// The Prove walk reached the call `n`: every argument and the receiver
    /// of a method are handed to the callee.
    priv fn _hands_call(self, n: *Expressions::CallExpr) {
        if self._walk != PurityWalk::Prove {
            return
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var *a? = self._tu.strip_parens(*n->args.get(i))
            if a != &null && isa<Expressions::NamedArgExpr>(a) {
                a = cast<Expressions::NamedArgExpr>(a)->value
            }

            self._hands(a)
        }

        var *c? = dyn_cast_if_present<ChainExpr>(
            self._tu.strip_parens(n->callee),
        )

        if c == &null || c->steps.size() == 0 {
            return
        }

        var last = c->steps.size() - 1
        if c->steps.get(last)->access_kind == ChainExpr::AccessKind::ColonColon {
            return
        }

        var *rt? = if last == 0 => self._expr_type(c->base)
                   else => c->steps.get(last - 1)->resolved_type
        if !self._plain(rt) && !self._chain_path(c, last) {
            self._traps = true
        }
    }

    /// The walk reports nothing: a broken rule sets _fail instead.
    priv fn _silent(self) -> bool {
        return self._walk == PurityWalk::Infer || self._walk == PurityWalk::Prove
    }

    /// A statement that ends when the ones inside it do. Not `while` and
    /// `loop` as written, a C-style `for`, a label (a jump's target) or a
    /// jump, nor a `for ... in` that is not a bounded loop by now; an
    /// `eval for` and a loop over a pack unroll at compile time.
    priv fn _bounded_stmt(self, n: *Stmt) -> bool {
        match n->kind {
            case StmtKind::CompoundStmt,     StmtKind::ExpressionStmt,  StmtKind::DeclStmt,
                 StmtKind::ReturnStmt,       StmtKind::BreakStmt,       StmtKind::ContinueStmt,
                 StmtKind::StaticAssertStmt, StmtKind::ConditionalStmt, StmtKind::LabeledStmt,
                 StmtKind::UnsafeBlockStmt,  StmtKind::EvalBlockStmt {
                return true
            } case StmtKind::WhileLoopStmt {
                return cast<WhileLoopStmt>(n)->bounded
            } case StmtKind::IndexedForStmt {
                return cast<IndexedForStmt>(n)->is_eval
            } case StmtKind::RangedForStmt {
                var *r = cast<RangedForStmt>(n)
                return r->is_eval || r->iter_kind == IterKind::Pack
            } default {
                return false
            }
        }
    }

    /// May inference ask about `f` at all? A function no promise could
    /// stand on, or whose C++ signature or call path is not its own body's
    /// (virtual, a requirement, FFI, a generic pattern whose instances C++
    /// re-checks, a lowering's thunk), is left alone.
    priv fn _inferable(self, f: *FunctionDecl) -> bool {
        if f->is_const_fn || f->is_pure {
            return false
        }

        var unsafe *c = f->canonical_decl()
        if c != &null && (c->is_const_fn || c->is_pure) {
            return false
        }

        // A ZstParamLowering twin and a field initializer's method hold the
        // user's code: judged as written.
        if (f->is_implicit && f->erased_pair == &null && !is_field_init_thunk(f))
            || f->is_poisoned() {
            return false
        }

        if f->body_kind != FnBodyKind::Block || f->body_block == &null {
            return false
        }

        if f->is_imported() || f->ffi_linkage != LinkageKind::None {
            return false
        }

        if f->abi == AbiKind::Virtual || f->abi == AbiKind::Override {
            return false
        }

        if f->call_conv != 0 || f->is_noreturn {
            return false
        }

        if f->is_generator || f->has_yield || f->is_async() || f->is_eval() {
            return false
        }

        if f->transfer != TransferKind::NotTransfer {
            return false
        }

        if f->ci_split != 0 || f->class_alloc_op != 0 || f->dynamic_layout != 0 {
            return false
        }

        if f->adt_role != AdtRole::None {
            return false
        }

        if f->has_where() || f->where_lead != &null || f->where_group.size() > 0 {
            return false
        }

        if f->generic_params.size() > 0 {
            return false
        }

        // A `panic` function: written with the specifier (its set may be
        // inferred and still empty here) or with a set.
        if f->panic_set.size() > 0 || f->panic_range.is_valid() {
            return false
        }

        if decl_is_requirement(f) {
            return false
        }

        if decl_in_generic_scope(f) {
            return false
        }

        if self._in_polymorphic(f) {
            return false
        }

        if self._returns_nothing(f) {
            return false
        }

        // `main`'s signature is the C runtime's: the global entry calls it with those arguments.
        if decl_is_file_main(f, self.sc->ctx) {
            return false
        }

        return true
    }

    /// A method of a class with a vptr: C++ may take it as an override of a
    /// base virtual (a C++ base's included), and a call through the derived
    /// type would carry this method's attribute to a further override.
    priv fn _in_polymorphic(self, f: *FunctionDecl) -> bool {
        var *dc? = f->semantic_dc
        if dc == &null {
            return false
        }

        var *o? = dc->owner_decl()
        if o == &null || !isa<ClassDecl>(o) {
            return false
        }

        var *facts = lifecycle_of(self.sc)->facts_of(o)
        return is_null_addr(facts) || facts->polymorphic != LifecycleTri::No
    }

    /// An operator of an extension gets its operand by reference and takes
    /// its address before the body runs, which no node shows: the operand's
    /// class may have an `operator&` of its own.
    priv fn _addresses_self(self, f: *FunctionDecl) -> bool {
        var *x? = decl_extension_of(f)
        return f->is_operator
            && x != &null
            && self._tu.record_decl(self._tu.object_of(x->target)) != &null
            && !self._own_address(x->target)
    }

    /// # the function itself

    /// No result: clang ignores both attributes on a `void` function
    /// (-Wignored-attributes), so the promise would be checked and then
    /// thrown away. An expression body with no written type has its type.
    priv fn _returns_nothing(self, f: *FunctionDecl) -> bool {
        var *rt? = f->return_type
        if rt == &null && f->body_expr != &null {
            rt = self._expr_type(f->body_expr)
        }

        if rt == &null {
            return true
        }

        // A written `void` is sugar over the builtin until canonicalized.
        if rt->canonical != &null {
            rt = rt->canonical
        }

        return self._tu.is_void(rt)
    }

    /// What the attribute promises about the function as a whole, before
    /// its body is read.
    priv fn _check_head(self, f: *FunctionDecl) {
        if f->is_noreturn {
            self._report_head(
                f,
                "never returns; the promise says every call returns",
                true,
            )

            return
        }

        if self._returns_nothing(f) {
            if self._silent() {
                self._fail = true
                return
            }

            self._report_head(
                f,
                "returns no value; the promise describes a result, and C++ ignores it on a function without one",
                true,
            )

            return
        }

        if !f->no_unwind
            && !is_field_init_thunk(f)
            && !self.sc->unwind_all_on()
            && f->has_body()
            && !decl_is_imported(unsafe (f->first_decl() as *FunctionDecl?)) {
            // X stamps no_unwind on every typed function but one marked
            // `@unwind` (a field initializer's method is made after X, and
            // its callees answer for it); under -funwind none is stamped, and
            // the attribute itself then supplies the nounwind every callee
            // also keeps. A definition of a header's function has the
            // header's spec.
            self._report_head(
                f,
                "is marked " + LangAttrs::quoted(
                    LangAttrs::unwind(),
                ) + "; the promise says no call unwinds",
                false,
            )
        }

        if f->abi == AbiKind::Virtual || f->abi == AbiKind::Override || decl_is_requirement(f) {
            self._report_head(
                f,
                "is virtual or an interface requirement; an override or a conformer does not make the promise, yet a call through this declaration is optimized as if it had",
                true,
            )
        }

        if f->is_generator || f->is_async() {
            self._report_head(
                f,
                "is a generator or async; its frame is allocated and outlives the call",
                true,
            )
        }

        var *rt? = f->return_type
        if rt != &null && self._owns(rt) {
            var at = if (rt->range.is_valid()) => (rt->range) else => f->name.range
            self._report(
                at,
                "return a '" + self._tu.str(
                    rt,
                ) + "': making one allocates, and its destructor frees",
            )
        }

        self._params_destroyed(f)
    }

    /// A by-value parameter of a relocatable type with a destructor is
    /// destroyed by the function that receives it (`trivial_abi`: the callee
    /// destroys), so its destructor is code this function runs, which no
    /// node of the body shows. Under the Itanium C++ ABI any other by-value
    /// parameter is destroyed by the caller; under the Microsoft one the
    /// callee destroys every parameter.
    priv fn _params_destroyed(self, f: *FunctionDecl) {
        var *lc    = lifecycle_of(self.sc)
        var ms_abi = self.sc->ms_abi()
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            // A by-value parameter the body ends (ParamOwner) is the
            // caller's object, moved out of or destroyed here: a write to
            // the caller's memory, which a call that is dropped or merged
            // would not make.
            if !is_null_addr(p) && p->owner != ParamOwner::Caller {
                var pat = if (p->range.is_valid()) => (p->range) else => f->name.range
                self._report(
                    pat,
                    "take '" + self._tu.decl_name(
                        p,
                    ) + "' by value and move it on: the caller's object is left moved-from",
                )

                continue
            }

            if is_null_addr(p) || p->type_ == &null || self._by_reference(p) {
                continue
            }

            var *c? = unwrap!(p->type_)->canonical
            if c == &null || c->is_dependent() || c->is_instantiation_dependent() {
                continue
            }

            var pf = lc->facts_of_type(c)
            if pf.trivial_dtor == LifecycleTri::Yes {
                continue
            }

            if pf.relocatable != LifecycleTri::Yes && !ms_abi {
                continue
            }

            var at = if (p->range.is_valid()) => (p->range) else => f->name.range
            self._report(
                at,
                "take a '" + self._tu.str(
                    c,
                ) + "' by value: this function destroys the value it receives, so its destructor runs here",
            )
        }
    }

    /// # the rules

    /// The walk reached something that may have an effect, and does not know
    /// whether it has. The promise is kept, written or inferred, as SC200E
    /// names only an effect that is certain; the function and everything that
    /// calls it get no mark (FunctionDecl::purity_withheld).
    priv fn _unknown(self) {
        self._withheld = self._withheld || self._walk == PurityWalk::Prove
    }

    /// The walked body is a pattern: a generic function's, or one in a generic
    /// scope.
    priv fn _in_instance(self) -> bool {
        return self._f != &null && !self._certain(unwrap!(self._f))
    }

    /// The walked body is a pattern, and `t` mentions a parameter of it or a
    /// record that does.
    priv fn _varies_type(self, t: *Type?) -> bool {
        if !self._in_instance() {
            return false
        }

        var *c? = if t != &null => unwrap!(t)->canonical else => &null
        return c == &null || c->is_open_arg() || c->is_instantiation_dependent()
    }

    /// A silent walk found rule `r` broken. One that only warns costs the mark
    /// and leaves the verdict.
    priv fn _breaks(self, r: PurityRule) {
        if rule_refuses(r) {
            self._fail = true
            return
        }

        self._unknown()
        self._traps = self._traps || self._walk == PurityWalk::Prove
    }

    /// Both silent walks start from "has an effect": an expression of a form
    /// _known_expr has no case for gets no mark, and one of a kind it does
    /// not name is not inferred to have a level either (_strange).
    fn visit_expr(self, n: *Expr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        // An implicit conversion is a call of the source's `@implicit op
        // as` that no node shows, on either tree (SemaContext::
        // implicit_convs); it is judged at the converted expression.
        var conv: *FunctionDecl? = self.sc->implicit_conv_of(n)
        if conv != &null {
            self._callee(n->range, conv)
            self._hands(n)
        }

        if self._silent() && (!self._known_expr(n) || self._holds_volatile(n->type_)) {
            self._unknown()
        }

        if self._walk == PurityWalk::Prove && !self._safe_expr(n) {
            self._traps = true
        }

        return true
    }

    /// What `n` does is what its operands do and what the visit of its own
    /// kind judges: a call, a write, a read, a value made. The header's list
    /// says which parts of each kind are asked.
    priv fn _known_expr(self, n: *Expr) -> bool {
        match n->kind {
            case ExprKind::IntegerLiteralExpr,   ExprKind::FloatingLiteralExpr,
                 ExprKind::CharacterLiteralExpr, ExprKind::BooleanLiteralExpr,
                 ExprKind::NullLiteralExpr,      ExprKind::StringLiteralExpr,
                 ExprKind::TupleLiteralExpr,     ExprKind::NamedInitializerExpr,
                 ExprKind::AnonInitializerExpr,  ExprKind::ChainExpr,
                 ExprKind::CallExpr,             ExprKind::SubscriptExpr,
                 ExprKind::NamedIdentExpr,       ExprKind::SizeOfExpr,
                 ExprKind::AlignOfExpr,          ExprKind::OffsetOfExpr,
                 ExprKind::TypeTraitExpr,        ExprKind::UnsafeExpr,
                 ExprKind::PackExpansionExpr,    ExprKind::ParenExpr,
                 ExprKind::NamedArgExpr {
                return true
            } case ExprKind::StmtExpr {
                return !self._owns(n->type_)
            } case ExprKind::VariantInitExpr {
                // what builds a variant is not asked: a level and no mark
                return false
            } case ExprKind::InitListExpr {
                return n->type_ != &null && !self._cxx_record(n->type_)
            } case ExprKind::ImplicitBoundaryCastExpr {
                // an array seen as a slice of itself
                var *from? = self._tu.object_of(
                    cast<Expressions::ImplicitBoundaryCastExpr>(n)->source_type,
                )

                return from != &null && unwrap!(from)->kind == TypeKind::FixedArrayType
            } case ExprKind::UnaryOperatorExpr {
                return self._known_unary(
                    cast<Expressions::UnaryOperatorExpr>(n),
                )
            } case ExprKind::BinaryOperatorExpr {
                return self._known_binary(
                    cast<Expressions::BinaryOperatorExpr>(n),
                )
            } case ExprKind::AssignOperatorExpr {
                return self._known_assign(
                    cast<Expressions::AssignOperatorExpr>(n),
                )
            } case ExprKind::TypeCastExpr {
                return self._known_cast(cast<Expressions::TypeCastExpr>(n))
            } case ExprKind::IfExpr {
                var *c = cast<Expressions::IfExpr>(n)
                for var i: usize = 0; i < c->else_ifs.size(); ++i {
                    if !self._simple(
                        self._expr_type(c->else_ifs.get(i)->condition),
                    ) {
                        return false
                    }
                }

                return self._simple(self._expr_type(c->condition)) && !self._owns(n->type_)
            } default {
                self._strange()
                return false
            }
        }
    }

    /// The walk met a node of a kind the rules do not name. A function that
    /// holds one is given no level. One in a field's initializer costs the mark
    /// alone, as where the initializer is not lowered yet: the builder of the
    /// record cannot be refused for it in one file and accepted in another.
    priv fn _strange(self) {
        self._fail = self._fail || self._walk == PurityWalk::Infer && self._defaults.is_empty()
    }

    /// An expression that cannot stop the program or read what the arguments
    /// do not reach, on any argument, beyond what the visit of its own kind
    /// records in _traps.
    priv fn _safe_expr(self, n: *Expr) -> bool {
        if n->kind == ExprKind::TypeCastExpr {
            return !cast<Expressions::TypeCastExpr>(n)->checked_downcast
        }

        return n->kind != ExprKind::UnsafeExpr
            && n->kind != ExprKind::ImplicitBoundaryCastExpr
            && n->kind != ExprKind::PackExpansionExpr
            && self._known_expr(n)
    }

    /// A value of a type no class is part of: a number, a `bool`, a `char`,
    /// a plain enum, a lane vector or a pointer. A condition on one, and a
    /// conversion between two, are built in: C++ lets nobody overload either.
    priv fn _simple(self, t: *Type?) -> bool {
        var *v? = self._tu.object_of(t)
        return v != &null
            && (self._tu.kind_of(v) != BuiltinKind::COUNT
                || self._tu.pointee(v) != &null
                || self._tu.is_nullptr_t(v)
                || as_lane(v) != &null
                || plain_enum_of(v) != &null)
    }

    /// A value whose operators are the built-in ones: _simple, and no enum C
    /// or C++ declares. C++ code may overload the operators of such an enum,
    /// by a template too, and the node names none.
    priv fn _builtin(self, t: *Type?) -> bool {
        var *en? = plain_enum_of(self._tu.object_of(t))
        return self._simple(t) && (en == &null || !decl_is_imported(en))
    }

    priv fn _known_unary(self, u: *Expressions::UnaryOperatorExpr) -> bool {
        if u->resolved_op != &null || u->is_mode_marker || u->deferred {
            return true
        }

        var *t? = self._expr_type(u->operand)
        match u->op_token.kind {
            case TokenKind::OpAmp {
                return self._own_address(t)
            } case TokenKind::OpStar {
                return self._tu.pointee(self._tu.object_of(t)) != &null
            } case TokenKind::OpPlusPlus, TokenKind::OpMinusMinus, TokenKind::OpPlus,
                   TokenKind::OpMinus,    TokenKind::OpTilde,      TokenKind::KwCompl,
                   TokenKind::OpExclaim,  TokenKind::KwNot,        TokenKind::OpQuestion {
                return self._builtin(t)
            } default {
                return false
            }
        }
    }

    /// `&` of a value of type `t` gives its address and runs nothing: `t` is
    /// no C++ class or enum, and derives from none, whose own `operator&` the
    /// `&` would call.
    priv fn _own_address(self, t: *Type?, depth: u32 = 0) -> bool {
        var *v? = self._tu.object_of(t)
        if v == &null || depth > 16 {
            return false
        }

        if plain_enum_of(v) != &null {
            return self._builtin(v)
        }

        var *d? = self._tu.record_decl(v)
        if d == &null {
            var k = unwrap!(v)->kind
            return self._simple(v)
                || k == TypeKind::FixedArrayType
                || k == TypeKind::NullableType
                || k == TypeKind::FunctionPointerType
        }

        if self._cxx_record(v) {
            return false
        }

        var bases = decl_bases(self.sc->body_of(d))
        for var i: usize = 0; i < bases.size(); ++i {
            if !self._own_address(
                Substitution(self.sc).base_through(v, bases.get(i)),
                depth + 1,
            ) {
                return false
            }
        }

        return true
    }

    /// `t` is a class, struct, union or enum C or C++ declares.
    priv fn _cxx_record(self, t: *Type?) -> bool {
        var *d? = self._tu.record_decl(self._tu.object_of(t))
        return d != &null && (decl_is_imported(d) || decl_is_imported(self.sc->body_of(d)))
    }

    priv fn _known_binary(self, b: *Expressions::BinaryOperatorExpr) -> bool {
        // an enum value's tag against a variant's, and two types: no value's
        // own code runs
        if b->resolved_op != &null || b->tag_eq || b->type_cmp_lhs != &null {
            return true
        }

        match b->op_token.kind {
            case TokenKind::OpEqualEqual,   TokenKind::OpExclaimEqual,     TokenKind::KwNotEq,
                 TokenKind::OpLess,         TokenKind::OpLessEqual,        TokenKind::OpGreater,
                 TokenKind::OpGreaterEqual, TokenKind::OpLessEqualGreater, TokenKind::OpAmpAmp,
                 TokenKind::KwAnd,          TokenKind::OpPipePipe,         TokenKind::KwOr {
                return self._builtin(self._expr_type(b->lhs))
                    && self._builtin(self._expr_type(b->rhs))
            } default {
                return self._arithmetic(b->op_token.kind)
                    && self._builtin(self._expr_type(b->lhs))
                    && self._builtin(self._expr_type(b->rhs))
            }
        }
    }

    /// `k` computes on two values and has an assigning form.
    priv fn _arithmetic(self, k: TokenKind) -> bool {
        match k {
            case TokenKind::OpPlus,           TokenKind::OpMinus,   TokenKind::OpStar,
                 TokenKind::OpSlash,          TokenKind::OpPercent, TokenKind::OpAmp,
                 TokenKind::KwBitand,         TokenKind::OpPipe,    TokenKind::KwBitor,
                 TokenKind::OpCaret,          TokenKind::KwXor,     TokenKind::OpLessLess,
                 TokenKind::OpGreaterGreater {
                return true
            } default {
                return false
            }
        }
    }

    /// `=` on a value that is only its bytes; visit_assign_operator_expr has
    /// the others. A C++ class may take another type by an `operator=` of its
    /// own.
    priv fn _known_assign(self, a: *Expressions::AssignOperatorExpr) -> bool {
        if a->resolved_op != &null {
            return true
        }

        if a->op_token.kind == TokenKind::OpEqual {
            var *to? = self._expr_type(a->lhs)
            return to != &null
                && (!self._cxx_record(to)
                    || self._tu.same_unqual(
                        self._tu.object_of(to),
                        self._tu.object_of(self._expr_type(a->rhs)),
                    ))
        }

        return self._arithmetic(OperatorFacts::compound_base(a->op_token.kind))
            && self._builtin(self._expr_type(a->lhs))
            && self._builtin(self._expr_type(a->rhs))
    }

    /// A conversion with a function behind it is that call. The others give
    /// the operand itself, wrap it in a nullable, or are between two simple
    /// values; an array gives its address.
    priv fn _known_cast(self, c: *Expressions::TypeCastExpr) -> bool {
        // the move also marks the local it empties
        if c->disarms != &null {
            return false
        }

        if c->resolved_op != &null
            || c->resolved_ctor != &null
            || c->identity
            || c->nullable_wrap
            || c->checked_downcast {
            return true
        }

        var *to?   = self._tu.object_of(c->target)
        var *from? = self._tu.object_of(self._expr_type(c->operand))
        if to == &null || from == &null {
            return false
        }

        return self._tu.same_unqual(to, from)
            || self._simple(to)
                && (self._simple(from) || unwrap!(from)->kind == TypeKind::FixedArrayType)
    }

    /// As visit_expr, for statements: _known_stmt has the cases of the verdict,
    /// _bounded_stmt those of the proof and _safe_stmt those of the
    /// speculation.
    fn visit_stmt(self, n: *Stmt) -> bool {
        if !self._silent() || self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if !self._known_stmt(n) {
            self._unknown()
        }

        if !self._bounded_stmt(n) {
            self._unproven_stmt()
        }

        if self._walk == PurityWalk::Prove {
            self._traps = self._traps || !self._safe_stmt(n)
        }

        return true
    }

    /// The walk met a statement that no proof says ends: a loop, or a jump of a
    /// lowered `match`. In a field's initializer it costs the mark alone
    /// (_strange). The initializer's own method gets no level for one, so that
    /// every builder of the record reads its body and does not wait for a proof.
    priv fn _unproven_stmt(self) {
        if !self._defaults.is_empty() {
            self._unknown()
        } else if self._walk == PurityWalk::Prove {
            self._unbounded = true
        } else if self._f != &null && is_field_init_thunk(unwrap!(self._f)) {
            self._fail = true
        }
    }

    priv fn _known_stmt(self, n: *Stmt) -> bool {
        match n->kind {
            case StmtKind::CompoundStmt,      StmtKind::ReturnStmt,
                 StmtKind::BreakStmt,         StmtKind::ContinueStmt,
                 StmtKind::StaticAssertStmt,  StmtKind::LoopStmt,
                 StmtKind::LabeledStmt,       StmtKind::UnsafeBlockStmt,
                 StmtKind::EvalBlockStmt,     StmtKind::LabelIntrinsicStmt,
                 StmtKind::JumpIntrinsicStmt {
                return true
            } case StmtKind::ExpressionStmt {
                return !self._owns(
                    self._expr_type(cast<ExpressionStmt>(n)->expr),
                )
            } case StmtKind::DeclStmt {
                // a local type or function is judged where it is used
                var *d = cast<DeclStmt>(n)->decl
                return isa<VariableDecl>(d) || isa<FunctionDecl>(d) || self._tu.is_type_decl(d)
            } case StmtKind::ConditionalStmt {
                return self._simple(
                    self._expr_type(cast<ConditionalStmt>(n)->cond),
                )
            } case StmtKind::WhileLoopStmt {
                return self._simple(
                    self._expr_type(cast<WhileLoopStmt>(n)->cond),
                )
            } case StmtKind::IndexedForStmt {
                return self._simple(
                    self._expr_type(cast<IndexedForStmt>(n)->cond),
                )
            } default {
                self._strange()
                return false
            }
        }
    }

    /// A statement that runs on every argument, once. A loop the proof takes
    /// for bounded still runs as long as a value says (header,
    /// "Speculation").
    priv fn _safe_stmt(self, n: *Stmt) -> bool {
        match n->kind {
            case StmtKind::CompoundStmt,  StmtKind::ExpressionStmt,   StmtKind::DeclStmt,
                 StmtKind::ReturnStmt,    StmtKind::BreakStmt,        StmtKind::ContinueStmt,
                 StmtKind::EvalBlockStmt, StmtKind::StaticAssertStmt, StmtKind::ConditionalStmt {
                return true
            } default {
                return false
            }
        }
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if self._level == PurityLevel::Const && names_global_storage(n->resolved_decl) {
            self._global(n->range, n->resolved_decl, "read")
        }

        var type_name = self._type_name != &null && unwrap!(self._type_name) == n
        self._type_name = &null
        if !type_name && !self._known_name(n->resolved_decl) {
            self._unknown()
        }

        self._reads(n->resolved_decl)
        self._thread_init(n->range, n->resolved_decl)
        self._volatile(n->range, n, "read")
        if isa_and_present<VariableDecl>(n->resolved_decl) {
            return true
        }

        if self._level != PurityLevel::Const {
            return true
        }

        var *p? = dyn_cast_if_present<ParamDecl>(n->resolved_decl)
        if p != &null && self._by_reference(p) {
            var nm = self._tu.decl_name(p)
            if p->is_self {
                nm = "self"
            }

            self._report(
                n->range,
                "read '" + nm + "', which is passed by reference: memory its caller may change between two calls",
            )
        }

        return true
    }

    /// A use of `d` by name reads `d` and nothing else, which the visit of
    /// the name judges: a parameter, a local, a global, a function, a
    /// variant, a constant argument, a type or a module.
    priv fn _known_name(self, d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        var *v? = dyn_cast<VariableDecl>(d)
        if v != &null {
            // a reference's initializer says what a read of it reads
            return v->init != &null || !self._names_place(v)
        }

        var *fd? = dyn_cast<FieldDecl>(d)
        if fd != &null {
            return names_global_storage(d) || fd->is_eval()
        }

        return isa<ParamDecl>(d)
            || isa<FunctionDecl>(d)
            || isa<EnumVariantDecl>(d)
            || isa<GenericParamDecl>(d)
            || isa<ModuleDecl>(d)
            || self._tu.is_type_decl(d)
    }

    /// The local `v` is a name for the place its initializer gives.
    priv fn _names_place(self, v: *VariableDecl) -> bool {
        return v->place_ref
            || v->type_ != &null && is_cxx_ref_canonical(unwrap!(v->type_)->canonical)
    }

    /// Step `i` of `n` names a member of what is before it: a field, a
    /// tuple's element, a method, or through `::` whatever a name may be.
    /// `->` is a pointer's and `.` a value's; `self` is written with `.`
    /// and is a parameter passed by reference.
    priv fn _known_step(self, n: *ChainExpr, i: usize, type_name: bool) -> bool {
        var *st = n->steps.get(i)
        if st->access_kind == ChainExpr::AccessKind::ColonColon {
            return type_name || i + 1 < n->steps.size() || self._known_name(st->resolved_decl)
        }

        if st->hop_type != &null
            || st->target != ChainExpr::StepTarget::TupleIndex
                && !isa_and_present<FieldDecl>(st->resolved_decl)
                && !isa_and_present<FunctionDecl>(st->resolved_decl) {
            return false
        }

        var *t? = if i == 0 => self._expr_type(n->base) else => n->steps.get(i - 1)->resolved_type
        var ptr = self._tu.pointee(self._tu.object_of(t)) != &null
        if st->access_kind == ChainExpr::AccessKind::Arrow {
            return ptr
        }

        return st->access_kind == ChainExpr::AccessKind::Dot
            && (!ptr || i == 0 && self._is_self(n->base))
    }

    priv fn _is_self(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null || !isa<NamedIdentExpr>(x) {
            return false
        }

        var *p? = dyn_cast_if_present<ParamDecl>(
            cast<NamedIdentExpr>(x)->resolved_decl,
        )

        return p != &null && p->is_self
    }

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        var type_name = self._type_name != &null && unwrap!(self._type_name) == n
        self._type_name = &null
        if n->steps.size() > 0
            && n->steps.get(0)->access_kind == ChainExpr::AccessKind::ColonColon {
            self._type_name = self._tu.strip_parens(n->base)
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
            if !self._known_step(n, i, type_name)
                || self._silent() && self._is_volatile(st->resolved_type) {
                self._unknown()
            }

            // Another address in the object, which the arguments may not
            // reach.
            if self._walk == PurityWalk::Prove && self._ref_field(st->resolved_decl) {
                self._traps = true
            }

            if st->access_kind == ChainExpr::AccessKind::Arrow
                || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                // `p->x` reads through the pointer; as the target of an
                // assignment it is a write, which _write reports instead
                // (_dispatch_target keeps this read quiet).
                if self._level == PurityLevel::Const {
                    self._deref(st->range, "read through a pointer")
                }

                if self._walk == PurityWalk::Prove && !self._chain_path(n, i) {
                    self._traps = true
                }
            }

            if self._level == PurityLevel::Const {
                if names_global_storage(st->resolved_decl) {
                    self._global(st->range, st->resolved_decl, "read")
                }

                if self._ref_field(st->resolved_decl) {
                    self._deref(st->range, "read through a C++ reference")
                }
            }

            self._reads(st->resolved_decl)
            self._thread_init(st->range, st->resolved_decl)
        }

        self._volatile(n->range, n, "read")
        return true
    }

    fn visit_subscript_expr(self, n: *Expressions::SubscriptExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            if self._operator(n->range, n->resolved_op, n->base, n->index) {
                self._through(n->range, n->resolved_op, n->type_)
            }

            self._hands(n->base)
            self._hands(n->index)
            return true
        }

        var *bt? = self._tu.object_of(self._expr_type(n->base))
        if bt == &null
            || self._tu.pointee(bt) == &null
                && as_lane(bt) == &null
                && unwrap!(bt)->kind != TypeKind::FixedArrayType {
            self._unknown()
        }

        // Through a pointer the index is not checked: past the object it is
        // undefined, no crash. Into an array or a lane vector it is, unless a
        // pass proved it in range, and the check is the one codegen spells.
        if self._walk == PurityWalk::Prove {
            self._traps = true
            if checked_array_index(n) != &null || checked_lane_index(n) != &null {
                self._crashes()
            }
        }

        self._volatile(n->range, n, "read")

        if self._level != PurityLevel::Const {
            return true
        }

        if self._tu.pointee(self._expr_type(n->base)) != &null {
            self._deref(n->range, "index through a pointer")
        }

        return true
    }

    fn visit_unary_operator_expr(self, n: *Expressions::UnaryOperatorExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            self._operator(n->range, n->resolved_op, n->operand, &null)
            self._hands(n->operand)
            return true
        }

        var k = n->op_token.kind
        if k == TokenKind::OpStar && n->fix == Expressions::UnaryOperatorExpr::Fix::Prefix {
            if self._level == PurityLevel::Const {
                self._deref(n->range, "dereference a pointer")
            }

            self._volatile(n->range, n, "read")
            self._follows(n->operand)
            return true
        }

        if k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus {
            self._rebinds(n->operand)
            self._write_target(n->operand, n->range)
        }

        return true
    }

    fn visit_binary_operator_expr(self, n: *Expressions::BinaryOperatorExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            self._operator(n->range, n->resolved_op, n->lhs, n->rhs)
            self._hands(n->lhs)
            self._hands(n->rhs)
        } else if self._walk == PurityWalk::Prove
            && (n->op_token.kind == TokenKind::OpSlash
                || n->op_token.kind == TokenKind::OpPercent) {
            self._divides(n->lhs, n->rhs)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *Expressions::AssignOperatorExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            self._operator(n->range, n->resolved_op, n->lhs, n->rhs)
            self._hands(n->lhs)
            self._hands(n->rhs)
        } else {
            self._rebinds(n->lhs)
            if self._walk == PurityWalk::Prove
                && (n->op_token.kind == TokenKind::OpSlashEqual
                    || n->op_token.kind == TokenKind::OpPercentEqual) {
                self._divides(n->lhs, n->rhs)
            }
        }

        self._write_target(n->lhs, n->range)

        // The type's copy or move assignment is code. A type an instance
        // decides has none that is certain, and a pattern gets no mark.
        var *to? = self._expr_type(n->lhs)
        if n->resolved_op == &null
            && !self._target_quiet
            && !self._varies_type(to)
            && self._owns(to) {
            self._report(
                n->range,
                "assign a '" + self._tu.str(
                    to,
                ) + "': the assignment ends the old value and copies or moves the new one",
                PurityRule::Assign,
            )
        }

        return true
    }

    /// The target is walked after its node's visit (pre-order), so the
    /// visit's verdict on the write is still fresh in _target_quiet.
    fn traverse_assign_operator_expr(self,
                                     n: *Expressions::AssignOperatorExpr) -> *Expressions::AssignOperatorExpr {
        if self.dyn()->walkup_assign_operator_expr(n) == false {
            return n
        }

        self._dispatch_target(n->lhs)
        if !is_null_addr(n->rhs) {
            self.dyn()->dispatch_expr(n->rhs)
        }

        return n
    }

    fn traverse_unary_operator_expr(self,
                                    n: *Expressions::UnaryOperatorExpr) -> *Expressions::UnaryOperatorExpr {
        if self.dyn()->walkup_unary_operator_expr(n) == false {
            return n
        }

        self._dispatch_target(n->operand)
        return n
    }

    fn visit_type_cast_expr(self, n: *Expressions::TypeCastExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            self._operator(n->range, n->resolved_op, n->operand, &null)
            self._hands(n->operand)
        }

        if n->resolved_ctor != &null {
            self._operator(n->range, n->resolved_ctor, &null, n->operand)
            self._hands(n->operand)
        }

        if n->asserting_downcast {
            self._stops(n->range, Expressions::CrashCause::Downcast)
        } else if n->checked_downcast && self._level == PurityLevel::Const {
            self._report(
                n->range,
                "make a checked downcast: it reads the object's type through the pointer",
            )
        }

        self._made(n, n->range)
        return true
    }

    fn visit_call_expr(self, n: *Expressions::CallExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->is_poisoned() {
            return true
        }

        self._hands_call(n)
        var *d? = callee_decl(n)
        if n->ctor_decl != &null {
            d = n->ctor_decl
        }

        if d == &null {
            // A function value or a closure: nothing says what it does.
            // A callee the typer already rejected is its own error.
            var *ce? = self._tu.strip_parens(n->callee)
            if self._silent() || ce != &null && !ce->is_poisoned() {
                self._call(
                    n->range,
                    if (is_atomic_helper(n->helper_call)) => ("a method of an atomic")
                    else => "a function value",
                )
            }

            return true
        }

        var *f? = dyn_cast<FunctionDecl>(d)
        if f == &null {
            // A binding of function type (a parameter, a local, a field):
            // nothing says what it calls.
            if isa<ParamDecl>(d) || isa<VariableDecl>(d) || isa<FieldDecl>(d) {
                self._call(n->range, "a function value")
                return true
            }

            // A type's construction without a user constructor. With
            // arguments the braces of an aggregate may still leave a field
            // to its default.
            self._made(n, n->range)
            if n->args.size() == 0 || self._silent() {
                self._builds(n->range, n->type_)
            }

            return true
        }

        if self._copy_into_local(n, f) {
            return true
        }

        // The lowering's reads of a nullable or an ADT, which the method of an
        // imported field's initializer holds: each reads its receiver, and
        // that is judged as it is walked.
        if adt_role_only_reads(f->adt_role) {
            self._unknown()
            return true
        }

        // A value that is no variant stops the program, as a zero divisor
        // does: the promise allows it, and nothing marks the function.
        if n->crash == Expressions::CrashCause::EnumCast
            || n->crash == Expressions::CrashCause::Unmatched {
            self._crashes()
            self._unknown()
            return true
        }

        // in such a method, what is left of an `unwrap!` or a downcast
        if !self._defaults.is_empty() && self._tu.is_lang_decl(d, WellKnownType::UnwrapFailed) {
            self._stops(n->range, n->crash)
            return true
        }

        if !self._callee(n->range, d, n) {
            return true
        }

        self._made(n, n->range)
        self._through(n->range, f, n->type_)
        self._arg_copies(n, f)
        return true
    }

    /// The call of `d` gives a place, not a value: a C++ reference, or the
    /// pointer of a user `op []` whose use has the type `got` of what it
    /// points at, itself a pointer or not. The use reads that memory.
    priv fn _through(self, at: SourceRange, d: *Decl?, got: *Type?) {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null {
            self._unknown()
            return
        }

        if f->return_type == &null {
            if got != &null && !self._tu.is_void(got) && !decl_is_ctor(f, self.sc->ctx) {
                self._unknown()
            }

            return
        }

        var *rt?  = unwrap!(f->return_type)->canonical
        var *use? = self._tu.object_of(got)
        var place = self._tu.pointee(rt) != &null
            && (self._tu.pointee(use) == &null
                || OperatorFacts::is_subscript(f) && !self._tu.same_unqual(use, canon_unqual(rt)))
        if !is_cxx_ref_canonical(rt) && !place {
            return
        }

        self._traps = self._traps || self._walk == PurityWalk::Prove
        if self._level == PurityLevel::Const {
            self._deref(
                at,
                "read through a reference another function gives",
                PurityRule::GivenRead,
            )
        }
    }

    /// `sizeof [T; n]` checks `n` as a declaration does; `sizeof a` reads the
    /// length of an array that exists.
    fn visit_size_of_expr(self, n: *Expressions::SizeOfExpr) -> bool {
        if self._level != PurityLevel::None
            && !is_null_addr(n)
            && runtime_array_of(n->type_arg) != &null
            && !isa_and_present<TypeOfType>(n->type_arg) {
            self._crashes()
        }

        return true
    }

    fn visit_string_literal_expr(self, n: *StringLiteralExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->is_format() {
            self._report(n->range, "format a string: it allocates the result")
            return true
        }

        self._made(n, n->range)
        return true
    }

    fn visit_named_initializer_expr(self, n: *Expressions::NamedInitializerExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._type_name = self._tu.strip_parens(n->type_expr)
            self._made(n, n->range)
            self._braces(n)
        }

        return true
    }

    fn visit_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
            self._braces(n)
        }

        return true
    }

    fn visit_init_list_expr(self, n: *Expressions::InitListExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
            if n->length() == 0 {
                self._builds(n->range, n->type_)
            }
        }

        return true
    }

    fn visit_list_literal_expr(self, n: *Expressions::ListLiteralExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_set_literal_expr(self, n: *Expressions::SetLiteralExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_map_literal_expr(self, n: *Expressions::MapLiteralExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_tuple_literal_expr(self, n: *Expressions::TupleLiteralExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_variant_init_expr(self, n: *Expressions::VariantInitExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_unwrap_expr(self, n: *Expressions::UnwrapExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._stops(n->range, Expressions::CrashCause::Null)
        }

        return true
    }

    priv fn _stops(self, at: SourceRange, cause: Expressions::CrashCause) {
        self._report(
            at,
            if cause == Expressions::CrashCause::Downcast => "make an asserting downcast: a mismatch stops the program, and the promise says every call returns"
            else => "unwrap with '!': a null stops the program, and the promise says every call returns",
        )
    }

    fn visit_delete_expr(self, n: *Expressions::DeleteExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(n->range, "free memory")
        }

        return true
    }

    fn visit_cxx_new_expr(self, n: *Expressions::CxxNewExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(n->range, "allocate memory")
        }

        return true
    }

    /// `@create T(args)`: the allocation is reported once, at the node. Its
    /// storage call is alloc.k's, not one the program wrote.
    fn traverse_cxx_new_expr(self, n: *Expressions::CxxNewExpr) -> *Expressions::CxxNewExpr {
        if n->storage == &null {
            return RecursiveASTVisitor<FnPurityCheck>::traverse_cxx_new_expr(
                self,
                n,
            )
        }

        self.visit_cxx_new_expr(n)
        if n->init != &null {
            self.dispatch_expr(n->init)
        }

        return n
    }

    fn visit_verbatim_expr(self, n: *Expressions::VerbatimExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(
                n->range,
                "run inline C++, which the compiler cannot check",
            )
        }

        return true
    }

    fn visit_spawn_expr(self, n: *Expressions::SpawnExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(n->range, "spawn a task")
        }

        return true
    }

    fn visit_thread_expr(self, n: *Expressions::ThreadExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(n->range, "start a thread")
        }

        return true
    }

    fn visit_await_expr(self, n: *Expressions::AwaitExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(n->range, "await")
        }

        return true
    }

    /// `for x in e`: the check runs before IterLowering, so the calls the
    /// loop becomes are not in the tree yet. An integer range, a fixed
    /// array and a pack unroll to plain indexing; a slice reads through its
    /// pointer; anything else runs an iterator protocol (a container's,
    /// an `op in` generator's, C++'s begin/end) this check cannot see.
    fn visit_ranged_for_stmt(self, n: *RangedForStmt) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if self._loaded_binder(n->bindings) != &null {
            self._report(n->range, "read an atomic array element")
            return true
        }

        var k = n->iter_kind
        if k == IterKind::RangeLit
            || k == IterKind::RangeValue
            || k == IterKind::Array
            || k == IterKind::Pack {
            return true
        }

        if k == IterKind::Slice {
            if self._level == PurityLevel::Const {
                self._deref(
                    n->range,
                    "loop over a slice: it reads through the slice's pointer",
                )
            }

            return true
        }

        if k == IterKind::None { // untyped or poisoned: its own error.
            return true
        }

        self._report(
            n->range,
            "loop with 'for ... in' over this value: it runs iterator calls the promise cannot be checked against",
        )

        return true
    }

    fn visit_runtime_assert_stmt(self, n: *RuntimeAssertStmt) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._report(
                n->range,
                "assert: a failed assert stops the program, and the promise says every call returns",
            )
        }

        return true
    }

    /// `var {a} = *s` reads the field; `{*a}` takes its address.
    fn visit_destructuring_decl_stmt(self, n: *DestructuringDeclStmt) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            var *d? = self._loaded_binder(n->bindings)
            if d != &null {
                self._report(
                    n->range,
                    "read the atomic field '" + self._tu.decl_name(d) + "'",
                )
            }
        }

        return true
    }

    /// The first of `bindings` that takes the value of an atomic.
    priv fn _loaded_binder(self, bindings: FrozenList<Binding>) -> *Decl? {
        for var i: usize = 0; i < bindings.size(); ++i {
            var *vd? = dyn_cast_if_present<VariableDecl>(bindings.get(i)->decl)
            if vd != &null && vd->loaded {
                return bindings.get(i)->decl
            }
        }

        return &null
    }

    /// A pattern over an atomic reads it once: a binder, a constant and a
    /// nested alternation alike. '_' reads nothing.
    fn visit_pattern(self, n: *AstPattern) -> bool {
        if self._level == PurityLevel::None
            || is_null_addr(n)
            || n->kind == PatternKind::WildcardPattern {
            return true
        }

        var what = self._atomic_field_what(
            dyn_cast_if_present<FieldDecl>(n->field_decl),
        )

        if what.is_empty()
            && n->kind == PatternKind::SlicePattern
            && canon_has_atomic(self._tu.container_elem(n->type_)) {
            what = "an atomic array element"
        }

        if !what.is_empty() {
            self._report(n->range, "read " + what)
        }

        return true
    }

    /// A pattern that tests the value for equality with a constant: on a
    /// record, that test is a call of the record's `op ==`, which the
    /// pattern is the only trace of until MatchLowering runs.
    fn visit_literal_pattern(self, n: *LiteralPattern) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._pattern_eq(n)
        }

        return true
    }

    fn visit_constructor_pattern(self, n: *ConstructorPattern) -> bool {
        if self._level != PurityLevel::None
            && !is_null_addr(n)
            && n->resolved_decl != &null
            && isa_and_present<VariableDecl>(n->resolved_decl) {
            self._pattern_eq(n)
        }

        return true
    }

    fn visit_unresolved_constructor_pattern(self, n: *UnresolvedConstructorPattern) -> bool {
        if self._level != PurityLevel::None
            && !is_null_addr(n)
            && n->resolved_decl != &null
            && isa_and_present<VariableDecl>(n->resolved_decl) {
            self._pattern_eq(n)
        }

        return true
    }

    /// Every `op ==` of the record `p` is tested against: which one C++
    /// picks is overload resolution against the constant, so each must be
    /// one this function may call.
    priv fn _pattern_eq(self, p: *AstPattern) {
        var *u? = self._tu.as_value(p->type_)
        if u == &null || !isa<RecordType>(u) {
            return
        }

        var cands: [*Decl]
        self._ml.lookup(
            u,
            DeclName::op_name(TokenKind::OpEqualEqual, TokenKind::TkUnknown),
            &cands,
        )

        for var i: usize = 0; i < cands.size(); ++i {
            var *f? = dyn_cast<FunctionDecl>(cands[i])
            if f == &null || f->is_poisoned() {
                continue
            }

            if !self._callee(p->range, cands[i]) {
                return
            }
        }
    }

    /// A local whose type owns memory: building it allocates, and leaving
    /// its scope frees. Parameters are ParamDecls and never come here.
    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) || self._f == &null {
            return true
        }

        // storage a lowering fills and empties by hand
        if n->raw_slot {
            self._unknown()
            return true
        }

        // the initializer is the place, and is judged as it is walked
        if n->place_ref {
            return true
        }

        var *t? = n->type_
        if t == &null && n->init != &null {
            t = self._expr_type(n->init)
        }

        // the length may be negative or more than there is memory for
        if runtime_array_of(t) != &null || n->frame_for != &null {
            self._crashes()
        }

        if t == &null || self._silent() && self._holds_volatile(t) {
            self._unknown()
        }

        if t != &null && self._owns(t) {
            var nm = self._tu.decl_name(n)
            self._report(
                n->name.range,
                "hold '" + nm + "', a '" + self._tu.str(
                    t,
                ) + "': making one allocates, and its destructor frees",
            )

            return true
        }

        if is_global_storage(n) {
            if self._runs_code(t, n->init) {
                self._report(
                    n->name.range,
                    "initialize '" + self._tu.decl_name(
                        n,
                    ) + "' on its first call: every later call reads what that one left",
                    PurityRule::StaticLocal,
                )
            }
        } else if n->init == &null && !n->starts_empty && !n->init_elided && !n->is_eval() {
            self._builds(n->name.range, t)
        }

        return true
    }

    /// # what building a value runs

    /// A value of type `t` is built from nothing at `at`.
    priv fn _builds(self, at: SourceRange, t: *Type?) {
        if t == &null {
            self._unknown()
            return
        }

        // an owning type is an error or a failure of its own
        if self._owns(t) {
            return
        }

        var runs = DefaultRuns()
        Substitution(self.sc).add_default_runs(t, &runs)
        self._run_defaults(at, &runs)
    }

    /// The brace initializer `e` builds its bases and the fields it leaves
    /// out.
    priv fn _braces(self, e: *Expr) {
        if self._owns(e->type_) {
            return
        }

        var runs = DefaultRuns()
        Substitution(self.sc).add_brace_runs(e, &runs)
        self._run_defaults(e->range, &runs)
    }

    priv fn _run_defaults(self, at: SourceRange, runs: *DefaultRuns) {
        // a C++ constructor is not in the tree
        if runs->unseen || runs->unknown {
            self._unknown()
        }

        for var i: usize = 0; i < runs->ctors.size(); ++i {
            self._callee(at, runs->ctors[i], &null, PurityRule::Construct)
            if !self._bare(runs->ctors[i]) {
                self._unknown()
            }
        }

        for var i: usize = 0; i < runs->fields.size(); ++i {
            self._default(at, runs->fields[i])
        }
    }

    /// `f` has no parameter but `self` and a pack, so a call with no
    /// arguments runs no default.
    priv fn _bare(self, f: *FunctionDecl) -> bool {
        for var i: usize = 0; i < f->params.size(); ++i {
            if !f->params[i]->is_self && !f->params[i]->is_pack {
                return false
            }
        }

        return true
    }

    /// The initializer of field `f` runs for the construction at `at`.
    priv fn _default(self, at: SourceRange, f: *FieldDecl) {
        // In an import cycle, whether the initializer is lowered yet
        // follows the entry, so its form decides nothing.
        if !self._settled(f->semantic_dc) {
            self._unknown()
            return
        }

        if f->init != &null {
            if self._silent() {
                self._unknown()
            } else if !decl_in_generic_scope(f) {
                self._in_default(at, f, &null)
            }

            return
        }

        if f->init_fold == FieldFold::Thunk {
            self._default_call(at, f, f->init_thunk)
        } else if f->init_fold == FieldFold::Elems {
            for var i: usize = 0; i < f->init_elems.size(); ++i {
                self._default_call(at, f, f->init_elems[i])
            }
        } else if !self._constant_field(f) {
            self._unknown()
        }
    }

    /// The initializer of `f`, or one element of it, is the method `d`.
    /// Its own verdict answers when it is enough. Else every walk reads the
    /// body: one that reads another field reads the object being built,
    /// which is no memory of the caller's.
    priv fn _default_call(self, at: SourceRange, f: *FieldDecl, d: *Decl?) {
        var *th? = dyn_cast_if_present<FunctionDecl>(d)
        self._traps = self._traps || self._walk == PurityWalk::Prove
        if th == &null || decl_in_generic_scope(unwrap!(th)) {
            self._unknown()
            return
        }

        if self._callable(unwrap!(th)) {
            self._callee(at, th, &null, PurityRule::FieldDefault)
            return
        }

        if self._rivalled(unwrap!(th)) {
            self._unknown()
        }

        self._in_default(at, f, th)
    }

    /// Walks the initializer of `f`, the body of `th` once lowered. One
    /// that builds its own record again is not entered twice, and as no such
    /// construction ends, there is no mark.
    priv fn _in_default(self, at: SourceRange, f: *FieldDecl, th: *FunctionDecl?) {
        if f in self._defaults {
            self._unknown()
            return
        }

        if self._defaults.is_empty() {
            self._built_at = at
        }

        self._defaults.push(f)
        if th != &null {
            self._walk_body(unwrap!(th))
        } else {
            self.dyn()->dispatch_expr(f->init)
        }

        self._defaults.pop()
    }

    /// Giving a variable of type `t` the initializer `init`, or its default
    /// when null, runs code: neither is a constant the program starts with.
    priv fn _runs_code(self, t: *Type?, init: *Expr?) -> bool {
        if init != &null {
            return !self._constant(init)
        }

        var runs = DefaultRuns()
        Substitution(self.sc).add_default_runs(t, &runs)
        return !self._constant_runs(&runs)
    }

    priv fn _constant_runs(self, runs: *DefaultRuns) -> bool {
        if runs->unseen || runs->unknown {
            self._unknown()
        }

        for var i: usize = 0; i < runs->ctors.size(); ++i {
            if !runs->ctors[i]->is_eval() {
                return false
            }

            if !self._bare(runs->ctors[i]) {
                self._unknown()
            }
        }

        for var i: usize = 0; i < runs->fields.size(); ++i {
            if !self._constant_field(runs->fields[i]) {
                return false
            }
        }

        return true
    }

    /// The initializer of `f` is a constant. One that no lowering made a
    /// method may hold a conversion that only its own file's context names
    /// (SemaContext::implicit_convs): no mark.
    priv fn _constant_field(self, f: *FieldDecl) -> bool {
        var saved = self._in_field
        self._in_field = true
        finally {
            self._in_field = saved
        }

        if f->init != &null {
            self._unknown()
            return self._constant(f->init)
        }

        if f->init_fold == FieldFold::Thunk {
            return self._gives_constant(f->init_thunk)
        }

        if f->init_fold == FieldFold::Elems {
            for var i: usize = 0; i < f->init_elems.size(); ++i {
                if !self._gives_constant(f->init_elems[i]) {
                    return false
                }
            }

            return true
        }

        return f->init_fold == FieldFold::Int
            || f->init_fold == FieldFold::True
            || f->init_fold == FieldFold::False
            || f->init_fold == FieldFold::Null
    }

    /// `d` is the method a field's constant initializer became. The value is
    /// the same at every call, but the program computes it at the first one:
    /// the promise is kept, and there is no mark.
    priv fn _gives_constant(self, d: *Decl?) -> bool {
        var *th? = dyn_cast_if_present<FunctionDecl>(d)
        var *b?  = if th != &null => unwrap!(th)->body_block else => &null
        if b == &null || b->body.size() != 1 {
            return false
        }

        self._unknown()
        var *r? = dyn_cast<ReturnStmt>(b->body[0])
        return r != &null && self._constant(r->value)
    }

    /// `x` is a path to a variant or to an `eval` name. What builds a variant
    /// of an enum with payloads is not asked: no mark.
    priv fn _names_constant(self, x: *Expr?) -> bool {
        var *c? = dyn_cast_if_present<ChainExpr>(x)
        if c == &null || c->steps.size() == 0 {
            return false
        }

        var *st = c->steps.get(c->steps.size() - 1)
        if st->access_kind != ChainExpr::AccessKind::ColonColon {
            return false
        }

        if isa_and_present<EnumVariantDecl>(st->resolved_decl) {
            if plain_enum_of(self._tu.object_of(c->type_)) == &null {
                self._unknown()
            }

            return true
        }

        var *v? = dyn_cast_if_present<VariableDecl>(st->resolved_decl)
        var *f? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
        return v != &null && v->is_eval() || f != &null && f->is_eval()
    }

    /// `x`, in a field's own initializer, reads another field of the object
    /// being built. That one is as constant as what it starts with, which is
    /// asked for itself: a given field is an operand of the braces, and every
    /// other one is among the DefaultRuns this initializer came from.
    priv fn _reads_beside(self, x: *Expr?) -> bool {
        if !self._in_field {
            return false
        }

        var *n? = dyn_cast_if_present<NamedIdentExpr>(x)
        if n != &null {
            var *d? = n->resolved_decl
            return isa_and_present<FieldDecl>(d) && !names_global_storage(d) && !self._ref_field(d)
        }

        var *c? = dyn_cast_if_present<ChainExpr>(x)
        if c == &null
            || c->steps.size() == 0
            || !self._is_self(c->base) && !self._reads_beside(self._tu.strip_parens(c->base)) {
            return false
        }

        for var i: usize = 0; i < c->steps.size(); ++i {
            var *st = c->steps.get(i)
            if st->access_kind != ChainExpr::AccessKind::Dot
                || !isa_and_present<FieldDecl>(st->resolved_decl)
                || names_global_storage(st->resolved_decl)
                || self._ref_field(st->resolved_decl)
                || !self._known_step(unwrap!(c), i, false) {
                return false
            }
        }

        return true
    }

    /// `x` is the language's own prefix operator `k`, not a user's.
    priv fn _own_prefix(self, x: *Expr?, k: TokenKind) -> bool {
        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(x)
        return u != &null
            && u->op_token.kind == k
            && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
            && u->resolved_op == &null
            && !u->materialize
            && !u->is_mode_marker
    }

    /// `x` is a cast that calls nothing and tests nothing when it runs: no
    /// user conversion, no downcast, no value a closed enum may lack.
    priv fn _own_cast(self, x: *Expr?) -> bool {
        var *c? = dyn_cast_if_present<Expressions::TypeCastExpr>(x)
        return c != &null
            && c->resolved_op == &null
            && c->resolved_ctor == &null
            && c->enum_check == &null
            && !c->checked_downcast
            && !c->asserting_downcast
            && !c->dynamic_only
    }

    /// LowerSynth::constant_value, a path to a variant or an `eval` name, the
    /// address of static storage, and what an operator, a cast, an `if`, an
    /// `unsafe`, a list or braces make of such values. One that an
    /// `@implicit op as` converts is what that function gives.
    priv fn _constant(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null
            || self.sc->implicit_conv_of(e) != &null
            || self.sc->implicit_conv_of(x) != &null {
            return false
        }

        if self._names_constant(x) || self._reads_beside(x) {
            return true
        }

        var parts: [*Expr]
        if isa<Expressions::ListLiteralExpr>(x) {
            var *l = cast<Expressions::ListLiteralExpr>(x)
            for var i: usize = 0; i < l->elements.size(); ++i {
                parts.push(l->elements[i])
            }
        } else if isa<Expressions::InitListExpr>(x) {
            var *l = cast<Expressions::InitListExpr>(x)
            for var i: usize = 0; i < l->elements.size(); ++i {
                parts.push(l->elements[i])
            }
        } else if isa<Expressions::TupleLiteralExpr>(x) {
            var *l = cast<Expressions::TupleLiteralExpr>(x)
            for var i: usize = 0; i < l->elements.size(); ++i {
                parts.push(l->elements[i])
            }
        } else if isa<Expressions::NamedInitializerExpr>(x)
            || isa<Expressions::AnonInitializerExpr>(x) {
            var runs = DefaultRuns()
            Substitution(self.sc).add_brace_runs(unwrap!(x), &runs)
            if !self._constant_runs(&runs) {
                return false
            }

            var fs = if (isa<Expressions::NamedInitializerExpr>(
                         x,
                     )) => (cast<Expressions::NamedInitializerExpr>(x)->fields)
                     else => cast<Expressions::AnonInitializerExpr>(x)->fields
            for var i: usize = 0; i < fs.size(); ++i {
                var *v? = fs.get(i)->value
                if v == &null {
                    return false
                }

                parts.push(unwrap!(v))
            }
        } else if isa<Expressions::VariantInitExpr>(x) {
            // a variant once lowered; a field left to its default is not here
            var *l   = cast<Expressions::VariantInitExpr>(x)
            var *en? = dyn_cast_if_present<EnumDecl>(l->en)
            var at   = l->variant as usize
            if en == &null
                || at >= en->variants.size()
                || en->variants[at]->payload.size() != l->fields.size() {
                return false
            }

            self._unknown()
            for var i: usize = 0; i < l->fields.size(); ++i {
                parts.push(l->fields[i])
            }
        } else if isa<Expressions::IfExpr>(x) {
            var *c = cast<Expressions::IfExpr>(x)
            parts.push(c->condition)
            parts.push(c->then_expr)
            parts.push(c->else_expr)
            for var i: usize = 0; i < c->else_ifs.size(); ++i {
                parts.push(c->else_ifs.get(i)->condition)
                parts.push(c->else_ifs.get(i)->body)
            }
        } else if isa<Expressions::BinaryOperatorExpr>(x)
            && !LowerSynth::constant_value(x)
            && cast<Expressions::BinaryOperatorExpr>(x)->resolved_op == &null {
            parts.push(cast<Expressions::BinaryOperatorExpr>(x)->lhs)
            parts.push(cast<Expressions::BinaryOperatorExpr>(x)->rhs)
        } else if self._own_prefix(x, TokenKind::OpExclaim)
            || self._own_prefix(x, TokenKind::OpMinus)
            || self._own_prefix(x, TokenKind::OpTilde) {
            parts.push(cast<Expressions::UnaryOperatorExpr>(x)->operand)
        } else if self._own_cast(x) {
            parts.push(cast<Expressions::TypeCastExpr>(x)->operand)
        } else if isa<Expressions::UnsafeExpr>(x) {
            parts.push(cast<Expressions::UnsafeExpr>(x)->operand)
        } else if self._own_prefix(x, TokenKind::OpAmp)
            && self._in_storage(
                cast<Expressions::UnaryOperatorExpr>(x)->operand,
                true,
            ) {
            // a C++ class may have an `operator&` of its own, and the address
            // of another library's variable is known when the program loads
            self._unknown()
            return true
        } else if isa<Expressions::EvalExpr>(x) {
            parts.push(cast<Expressions::EvalExpr>(x)->operand)
        } else if isa<Expressions::CallExpr>(x)
            && LowerSynth::eval_call_operands(
                cast<Expressions::CallExpr>(x),
                &parts,
            ) {
            // runs at compile time: constant when its operands are
        } else {
            return LowerSynth::constant_value(x)
        }

        for var i: usize = 0; i < parts.size(); ++i {
            if !self._constant(parts[i]) {
                return false
            }
        }

        return true
    }

    /// `d` is a `thread` global or static field named at `at`: the first
    /// use in each thread runs its initializer. A C++ one's initializer is
    /// not in the tree: clang says that it runs (VariableDecl::ffi_first_use),
    /// and nothing says that it does not unless clang gave the value. A const
    /// fn may name neither; a `thread` local is judged at its declaration.
    priv fn _thread_init(self, at: SourceRange, d: *Decl?) {
        if self._level != PurityLevel::Pure {
            return
        }

        var *v?  = dyn_cast_if_present<VariableDecl>(d)
        var *f?  = dyn_cast_if_present<FieldDecl>(d)
        var runs = false
        var sure = true
        if v != &null {
            var cxx = decl_is_imported(v)
            if !v->is_thread || v->is_eval() || v->ffi_value.ok || !cxx && v->semantic_dc == &null {
                return
            }

            runs = if cxx => v->ffi_first_use else => self._runs_code(v->type_, v->init)
            sure = sure && !cxx
        } else if f != &null && f->is_thread {
            sure = sure && !decl_is_imported(f)
            runs = if decl_is_imported(f) => false
                   else if field_has_init(unwrap!(f)) => !self._constant_field(unwrap!(f))
                   else => self._runs_code(f->type_, &null)
        } else {
            return
        }

        if !sure || !self._settled(unwrap!(d)->semantic_dc) {
            self._unknown()
        }

        if runs {
            self._report(
                at,
                "use the 'thread' variable '" + self._tu.decl_name(
                    d,
                ) + "': its initializer runs at the first use in each thread",
                PurityRule::ThreadUse,
            )
        }
    }

    /// # queries

    priv fn _expr_type(self, e: *Expr?) -> *Type? {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return &null
        }

        return x->type_
    }

    /// `p` reaches the callee as a pointer in C++ (Speller::param_decl):
    /// `@inout`, `@move`, `self`, a `const` record or type parameter, a
    /// fixed array (never passed by value: `const T (&)[N]`), a parameter
    /// ParamPassInference turned into `const T&`, and a by-value
    /// parameter of a destructive type (or one an instance may make so),
    /// which is a `T&&` to the caller's object. Any other by-value
    /// record is a fresh caller copy (clang weakens the promise to "reads
    /// its argument copies" for it), so reading it is reading an input.
    /// A type pack is not one of these (a `const` one is passed by value,
    /// a plain one's elements are inputs, and Speller::fn_attrs answers
    /// for the references they arrive as), unless `@inout` / `@move`.
    priv fn _by_reference(self, p: *ParamDecl) -> bool {
        // the object being built, which nothing else holds yet
        if p->is_self && !self._defaults.is_empty() {
            return false
        }

        if p->is_self || p->inferred_const {
            return true
        }

        if !p->is_pack && p->type_ != &null {
            var *pc? = canon_unqual(unwrap!(p->type_)->canonical)
            if pc != &null && pc->kind == TypeKind::FixedArrayType || is_cxx_ref_canonical(pc) {
                return true
            }
        }

        if self._f != &null
            && !fn_keeps_value_params(self._f)
            && param_is_plain_value(p)
            && !AttrFacts::type_is_relocatable(p->type_)
            && (type_may_be_destructive(p->type_) && value_param_rule(self._f, p) == 1
                || lifecycle_of(self.sc)->facts_of_type(
                    unwrap!(p->type_)->canonical,
                ).destructive == LifecycleTri::Yes) {
            return true
        }

        if p->mode == ParamMode::Inout || p->mode == ParamMode::Move {
            return true
        }

        // a `const` pack is `const T...`, by value
        if !p->is_const || p->is_pack || p->type_ == &null {
            return false
        }

        // A specialization's is a reference wherever its primary's is
        // (Speller::spec_const_ref).
        if decl_spec_kind(self._f) == SpecKind::Explicit {
            return true
        }

        var *c? = unwrap!(p->type_)->canonical
        if c == &null {
            return true
        }

        return c->kind == TypeKind::RecordType
            || c->kind == TypeKind::GenericParamType
            || self._silent() && !self._simple(c) && c->kind != TypeKind::FunctionPointerType
    }

    /// `d` is a field whose type is a C++ reference (an imported record's
    /// `T&` member): it holds an address, so a read or a write of it goes
    /// through that address whoever holds the record, a by-value copy
    /// included.
    priv fn _ref_field(self, d: *Decl?) -> bool {
        var *fd? = dyn_cast_if_present<FieldDecl>(d)
        return fd != &null
            && fd->type_ != &null
            && is_cxx_ref_canonical(unwrap!(fd->type_)->canonical)
    }

    /// A value of `t` is more than its bytes: its copy, its assignment or its
    /// destructor runs code (a string, a vector, a record holding one, a type
    /// that depends on a generic parameter and so may be either). Every place
    /// that copies, moves, assigns or ends a value asks this one function, so
    /// a type whose copy may be a constructor template's to make
    /// (LifecycleFacts::plain_transfer) is not certain here (_unknown).
    priv fn _owns(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = t->canonical
        if c == &null {
            return false
        }

        if c->is_dependent() || c->is_instantiation_dependent() {
            return true
        }

        var *lc = lifecycle_of(self.sc)
        var f = if self._tu.is_tuple(c) => lc->facts_of_type_concrete(
                    c,
                    "FnPurityCheck",
                )
                else => lc->facts_of_type(c)

        if f.plain_transfer != LifecycleTri::Yes {
            self._unknown()
        }

        return f.trivial_dtor != LifecycleTri::Yes || f.trivially_copyable != LifecycleTri::Yes
    }

    /// `e` makes a new value: one that owns memory breaks both promises.
    priv fn _made(self, e: *Expr, at: SourceRange) {
        var *t? = e->type_
        if t == &null || !self._owns(t) {
            return
        }

        if self._silent() {
            self._fail = true
            return
        }

        self._report(
            at,
            "make a '" + self._tu.str(t) + "': making one allocates, and its destructor frees",
        )
    }

    /// A by-value parameter of an owning type copies its lvalue argument
    /// (the copy constructor runs in the caller, which is this function).
    /// A temporary argument is moved, and was reported where it was made.
    /// An omitted argument runs the parameter's default here too.
    priv fn _arg_copies(self, n: *Expressions::CallExpr, f: *FunctionDecl) {
        if self._silent() {
            self._placed_copies(n, f)
            return
        }

        var np = f->params.size()
        if n->arg_map.size() < np {
            np = n->arg_map.size()
        }

        for var j: usize = 0; j < np; ++j {
            var *p = f->params[j]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var ai = *n->arg_map.get(j)
            if ai < 0
                && (p->default_val != &null || p->default_thunk != &null || p->cxx_default.runs) {
                // The default is evaluated here, in the caller, and it is
                // code nothing in this body shows.
                self._report(
                    n->range,
                    "use the default of parameter '" + self._tu.decl_name(
                        p,
                    ) + "': it is code this function runs without showing it",
                    if p->default_val != &null || p->default_thunk != &null => PurityRule::Always
                    else => PurityRule::CxxDefault,
                )

                continue
            }

            if ai < 0 || (ai as usize) >= n->args.size() {
                continue
            }

            self._arg_copy(f, p, *n->args.get(ai as usize))
        }
    }

    /// As _arg_copies, on the lowered tree: CallLowering has put the
    /// arguments in the parameters' order, every Kairo default written out
    /// and the receiver of a method not among them, unless the call is an
    /// extension's: that one is passed by reference. A C++ default is left
    /// out, so a parameter with no argument is code this function runs and
    /// nothing here says which. A pack takes any number, so its call is
    /// judged by the arguments and the parameters before it.
    priv fn _placed_copies(self, n: *Expressions::CallExpr, f: *FunctionDecl) {
        var pack = false
        for var i: usize = 0; i < f->params.size(); ++i {
            pack = pack || f->params[i]->is_pack
        }

        var recv  = f->params.size() > n->args.size() && f->params[0]->is_self
        var given = if recv => n->args.size() + 1 else => n->args.size()
        var cxx   = decl_is_imported(f)
        // a parameter before the pack takes its argument first; none after it
        // gets one
        var past = false
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            past = past || p->is_pack
            if i < given && !past || pack && !(cxx && p->has_default) {
                continue
            }

            self._unknown()
            if cxx && p->cxx_default.runs {
                self._breaks(PurityRule::CxxDefault)
            }
        }

        for var i: usize = 0; i < n->args.size(); ++i {
            var j    = if recv => i + 1 else => i
            var *arg = *n->args.get(i)
            if !pack && j < f->params.size() {
                if !f->params[j]->is_self {
                    self._arg_copy(f, f->params[j], arg)
                }
            } else if self._owns(self._expr_type(arg)) {
                self._unknown()
            }
        }
    }

    /// `arg` is handed to `p` of `f`. A `const` one the backend passes by
    /// reference (Speller::decl_param_pass) is not copied; the `const` alone
    /// does not make it one, and C++ copies a `const T` argument like any
    /// other. A silent walk takes every value of an owning type for a copy:
    /// one made here has failed it already. `operand`: of a user operator or a
    /// conversion.
    priv fn _arg_copy(self, f: *FunctionDecl, p: *ParamDecl, arg: *Expr?, operand: bool = false) {
        var *a? = self._tu.strip_parens(arg)
        if a == &null || p->type_ == &null {
            self._unknown()
            return
        }

        if p->mode != ParamMode::Value {
            return
        }

        if self._by_const_ref(f, p) {
            return
        }

        var named = isa<NamedIdentExpr>(a)
            || isa<ChainExpr>(a)
            || isa<Expressions::SubscriptExpr>(a)
        var rule = PurityRule::Copy
        if operand {
            rule = PurityRule::Operand
        } else if named && !p->is_const {
            rule = PurityRule::Always
        }

        // a parameter of the callee's own generic type is the argument's
        var *t? = p->type_
        if t == &null || t->canonical == &null || unwrap!(t->canonical)->is_dependent() {
            t = a->type_
        }

        // a pointer to a type parameter depends on it, and owns nothing
        if rule != PurityRule::Always && self._tu.pointee(self._tu.object_of(t)) != &null {
            return
        }

        if self._silent() {
            if t == &null {
                self._unknown()
            }

            if self._owns(t) {
                self._breaks(rule)
            }

            return
        }

        if a->type_ == &null || !self._owns(a->type_) || !self._copied(a) {
            return
        }

        self._report(
            a->range,
            "copy a '" + self._tu.str(
                a->type_,
            ) + "' into a parameter: the copy allocates, and its destructor frees",
            rule,
        )
    }

    /// `p` of `f` arrives as a `const` reference: nothing is copied into it, and
    /// nothing ends with it.
    priv fn _by_const_ref(self, f: *FunctionDecl, p: *ParamDecl) -> bool {
        if !p->is_const {
            return false
        }

        var pass = Speller::decl_param_pass(p, f)
        return pass == ParamPass::ConstRef || pass == ParamPass::TypeParamRef
    }

    /// `e` gives a place, or may, so a by-value use of it is a copy.
    priv fn _copied(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<Expressions::IfExpr>(x) {
            var *c = cast<Expressions::IfExpr>(x)
            for var i: usize = 0; i < c->else_ifs.size(); ++i {
                if self._copied(c->else_ifs.get(i)->body) {
                    return true
                }
            }

            return self._copied(c->then_expr) || self._copied(c->else_expr)
        }

        return x->is_lvalue()
            || isa<NamedIdentExpr>(x)
            || isa<ChainExpr>(x)
            || isa<Expressions::SubscriptExpr>(x)
    }

    /// A call of the user operator `d` on `lhs` (its receiver when it has a
    /// `self`) and `rhs`: true when it may be made.
    priv fn _operator(self, at: SourceRange, d: *Decl?, lhs: *Expr?, rhs: *Expr?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if !self._callee(at, d) || f == &null {
            return false
        }

        // a construction has no receiver, and its `self` takes no operand
        var *next? = if lhs != &null => lhs else => rhs
        var *last? = if lhs != &null => rhs else => &null
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if p->is_self && lhs == &null {
                continue
            }

            if !p->is_self {
                self._arg_copy(unwrap!(f), p, next, true)
            }

            next = last
            last = &null
        }

        return true
    }

    /// A call of `d` (a function, an operator, a constructor) at `at`:
    /// true when it may be made. A non-function callee (a record's implicit
    /// construction) is not a call. `n` is the call's node, null for a call
    /// no node shows, and `rule` says then why the call is made.
    priv fn _callee(self,
                    at:   SourceRange,
                    d:    *Decl?,
                    n:    *Expressions::CallExpr? = null,
                    rule: PurityRule              = PurityRule::Always) -> bool {
        var *g? = dyn_cast_if_present<FunctionDecl>(d)
        if g == &null {
            self._unknown()
            return true
        }

        var *f? = self._served(unwrap!(g), n)
        if f == &null {
            // The promise stands on the verdict of the body `d` names.
            self._unknown()
            f = g
        }

        // The call names a promise, and what answers it may have made none.
        var why = rule
        if why == PurityRule::Always
            && (f != g || n != &null && unwrap!(n)->cxx_spec != &null)
            && self._callable(unwrap!(g)) {
            why = PurityRule::Specialization
        }

        if self._silent() && !rule_refuses(why) {
            self._spare(unwrap!(f), n)
            return true
        }

        if self._walk == PurityWalk::Prove {
            self._edge(unwrap!(f), n)
            return true
        }

        if self._callable(unwrap!(f), n) {
            return true
        }

        if self._silent() {
            self._fail = true
            return false
        }

        if decl_is_requirement(unwrap!(f)) {
            self._report(
                at,
                "call the interface requirement '" + self._tu.decl_name(
                    d,
                ) + "': the conformer's body decides what it does",
            )

            return false
        }

        // no word of Kairo changes what a C++ declaration promises
        var runs: *FunctionDecl? = null
        if !decl_is_imported(unwrap!(f))
            && (why == PurityRule::Construct || why == PurityRule::Specialization && f != g) {
            runs = f
        }

        self._call(at, "'" + self._tu.decl_name(d) + "'", why, runs)
        return !rule_refuses(why)
    }

    /// The function whose body the call `n` of `f` runs: `f`, or the
    /// specialization of it that the call's arguments name. Null when it may
    /// be another: `f` is generic, in a generic scope or virtual, a C/C++
    /// function, or one of a file whose names a header may add to (_rivalled).
    priv fn _served(self, f: *FunctionDecl, n: *Expressions::CallExpr?) -> *FunctionDecl? {
        // C++ picks the overload and the specialization among every header of
        // the program: one that only another file imports may declare a better
        // match. A clang builtin has neither.
        if decl_is_imported(f) {
            return if f->ffi_builtin_id != 0 || self._c_library_call(f, n) => f else => &null
        }

        if self._rivalled(f) || Speller::defines_foreign(f) {
            return &null
        }

        // The library's bit operations are generic, and a specialization of one
        // answers its calls in every file.
        if self._certain(f) || self._is_intrinsic(f) && !self._specialized(f) {
            return f
        }

        if self._in_instance() || f->abi == AbiKind::Virtual || f->abi == AbiKind::Override {
            return &null
        }

        var known = true
        var *s? = dyn_cast_if_present<FunctionDecl>(
            Speller::served_spec(
                f,
                if n != &null => unwrap!(n)->instance else => &null,
                self.sc->instances,
                &known,
            ),
        )

        // a class method's is chosen by the method's own body
        return if s == &null || unwrap!(s)->member_spec_of != &null => &null else => s
    }

    /// A specialization may answer a call of generic `f`: a file that is parsed
    /// writes one of `f` or of a function of its name, or the run has files that
    /// are not. At any arguments: C++ has one type for some that Kairo tells
    /// apart.
    priv fn _specialized(self, f: *FunctionDecl) -> bool {
        if self.sc->opts.several_actions {
            return true
        }

        var specs: [*Decl]
        Speller::fn_specs_of(f, &specs, self.sc->instances)
        return !specs.is_empty() || self.sc->spec_named_unreached(self._tu.decl_name(f), false)
    }

    /// C++ may find a header's function where Sema found one of `f`'s file
    /// (TranslationUnit::cxx_rivals). A call names its function by its full
    /// path, so the namespaces of its arguments add none.
    priv fn _rivalled(self, f: *FunctionDecl) -> bool {
        var *t? = tu_of(
            if f->lexical_dc != &null => f->lexical_dc else => f->semantic_dc,
        )

        return t == &null || t->cxx_rivals
    }

    /// The body a call of `f` runs is the one `f` names, in every instance
    /// and at every dynamic type. A generic function, or one in a generic
    /// scope, has its specialization or overload chosen per instance, and a
    /// virtual one by the object.
    priv fn _certain(self, f: *FunctionDecl) -> bool {
        if f->abi == AbiKind::Virtual || f->abi == AbiKind::Override {
            return false
        }

        return decl_generic_params(f).size() == 0 && !decl_in_generic_scope(f)
    }

    /// The call `n` of `f` runs the C library's function in every program: each
    /// argument is a variable of its parameter's own type, and C++ prefers no
    /// other overload to that without an error. Only a variable written in
    /// Kairo is certain to have that type in C++ too: a literal for a `long` is
    /// an `int`, and a C `long long` is an `i64` as a `long` is.
    priv fn _c_library_call(self, f: *FunctionDecl, n: *Expressions::CallExpr?) -> bool {
        if n == &null
            || unwrap!(n)->args.size() != f->params.size()
            || !ForeignInstantiate::decl_c_library(f) {
            return false
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p   = f->params[i]
            var *x?  = self._tu.strip_parens(*n->args.get(i))
            var *id? = dyn_cast_if_present<NamedIdentExpr>(x)
            if id == &null || p->cxx_int_alias || p->cxx_float_alias || p->cxx_alias_ptr {
                return false
            }

            var *v? = dyn_cast_if_present<VariableDecl>(id->resolved_decl)
            var plain = isa_and_present<ParamDecl>(id->resolved_decl)
                || v != &null && !decl_is_imported(v) && !self._names_place(unwrap!(v))
            var *have? = canon_unqual(id->type_)
            var *want? = canon_unqual(p->type_)
            if !plain || have == &null || have != want {
                return false
            }
        }

        return true
    }

    /// `__builtin_copy(dst, src, n)` under `@pure` whose `dst` is the address
    /// of this function's own local (`&w as unsafe *u8`, `&buf[0]`,
    /// `&s.f`): it reads memory through `src` and writes only storage the
    /// call's caller never sees, which `@pure` (memory(read)) allows. A
    /// const fn reads no memory, so not there; any other `dst` is the
    /// ordinary call, refused.
    priv fn _copy_into_local(self, n: *Expressions::CallExpr, f: *FunctionDecl) -> bool {
        if self._level != PurityLevel::Pure || n->args.size() != 3 || is_null_addr(self.sc->g) {
            return false
        }

        if !self.sc->g->is_builtin_fid(self._tu.fid_of(f))
            || self._tu.decl_name(f) != "__builtin_copy" {
            return false
        }

        var *dst? = self._tu.strip_parens(*n->args.get(0))
        while dst != &null && isa<Expressions::TypeCastExpr>(dst) {
            dst = self._tu.strip_parens(
                cast<Expressions::TypeCastExpr>(dst)->operand,
            )
        }

        return self._own_prefix(dst, TokenKind::OpAmp)
            && self._in_storage(
                cast<Expressions::UnaryOperatorExpr>(unwrap!(dst))->operand,
            )
    }

    /// `e` names storage of the function being checked: a local (not a
    /// static, a global or a parameter), an element of a local array, or a
    /// field of one reached by `.` steps. A static field is not in the
    /// local, and a C++ reference field names the object it refers to
    /// (`&q.ref` is that object's address), so neither step qualifies.
    /// `fixed`: static storage instead, whose address is a constant: no
    /// `thread` variable, and an element only at a constant index.
    priv fn _in_storage(self, e: *Expr?, fixed: bool = false) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *s  = cast<Expressions::SubscriptExpr>(x)
            var *t? = self._tu.object_of(self._expr_type(s->base))
            if s->resolved_op != &null
                || self._tu.pointee(self._expr_type(s->base)) != &null
                || fixed
                    && (t == &null
                        || unwrap!(t)->kind != TypeKind::FixedArrayType
                        || !self._constant(s->index)) {
                return false
            }

            return self._in_storage(s->base, fixed)
        }

        if isa<ChainExpr>(x) {
            var *ch          = cast<ChainExpr>(x)
            var root: *Decl? = &null
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st = ch->steps.get(i)
                if fixed && st->access_kind == ChainExpr::AccessKind::ColonColon {
                    root = st->resolved_decl
                    continue
                }

                if st->access_kind != ChainExpr::AccessKind::Dot
                    || names_global_storage(st->resolved_decl)
                    || self._ref_field(st->resolved_decl) {
                    return false
                }
            }

            if root != &null {
                return self._names_storage(root, fixed)
            }

            return ch->base != &null && self._in_storage(ch->base, fixed)
        }

        return isa<NamedIdentExpr>(x)
            && self._names_storage(
                cast<NamedIdentExpr>(x)->resolved_decl,
                fixed,
            )
    }

    /// _in_storage of the variable `d`, or with `fixed` the static field.
    priv fn _names_storage(self, d: *Decl?, fixed: bool) -> bool {
        var *f? = dyn_cast_if_present<FieldDecl>(d)
        if f != &null {
            return fixed && names_global_storage(d) && !f->is_thread && !self._ref_field(d)
        }

        var *v? = dyn_cast_if_present<VariableDecl>(d)
        return v != &null
            && is_global_storage(v) == fixed
            && !(fixed && v->is_thread)
            && !self._names_place(v)
    }

    /// May the current function call `f`? Either redecl may carry the
    /// attribute (`fn` declared in one place, defined in another), so the
    /// chain's canonical is asked too; inference's verdict counts like a
    /// written promise.
    priv fn _callable(self, f: *FunctionDecl, n: *Expressions::CallExpr? = null) -> bool {
        if decl_is_requirement(f) {
            return false
        }

        if self._walk == PurityWalk::Infer {
            self._deps.push(f)
        }

        var unsafe *c = f->canonical_decl()
        if f->is_eval()
            || f->is_const_fn
            || self._inferred(f->inferred_purity, f->lexical_dc) == (PurityLevel::Const as u8) {
            return true
        }

        if c != &null
            && (c->is_eval()
                || c->is_const_fn
                || self._inferred(
                    c->inferred_purity,
                    c->lexical_dc,
                ) == (PurityLevel::Const as u8)) {
            return true
        }

        if self._level == PurityLevel::Pure {
            if f->is_pure
                || self._inferred(f->inferred_purity, f->lexical_dc) == (PurityLevel::Pure as u8) {
                return true
            }

            if c != &null
                && (c->is_pure
                    || self._inferred(
                        c->inferred_purity,
                        c->lexical_dc,
                    ) == (PurityLevel::Pure as u8)) {
                return true
            }
        }

        var fp = self._foreign_purity(f, n)
        if fp == 1 || fp == 2 && self._level == PurityLevel::Pure {
            return true
        }

        return self._is_intrinsic(f)
    }

    /// What clang says of a C/C++ callee: 0 none, 1 const, 2 pure. Read off
    /// its clang decl's attributes (or, for a builtin Kairo minted from the
    /// table, the table's entry), so a `strlen` or an `abs` keeps the promise
    /// and a `sqrt` (errno) does not, exactly as under our -fmath-errno. For a
    /// function template it is the specialization the call `n` selected that
    /// answers.
    /// Asked in Sema only: the header sets are gone before codegen.
    ///
    /// Never clang_decl_purity directly: this check runs on a pool
    /// thread while another may be filling an instance in the same clang
    /// AST, and the redeclaration walk must hold the set's sema_lock()
    /// ForeignInstantiate::decl_purity takes it.
    priv fn _foreign_purity(self, f: *FunctionDecl, n: *Expressions::CallExpr?) -> u8 {
        if n != &null && unwrap!(n)->cxx_spec != &null {
            return ForeignInstantiate::decl_purity(
                f,
                unwrap!(n)->cxx_spec,
                unwrap!(n)->cxx_spec_set,
            )
        }

        var unsafe *c    = f->canonical_decl()
        var        p: u8 = self._clang_purity(f)
        if p == 0 && c != &null && (c as usize) != (f as usize) {
            p = self._clang_purity(unsafe (c as *FunctionDecl))
        }

        if p == 0 && f->ffi_builtin_id != 0 {
            p = clang_builtin_purity(f->ffi_builtin_id)
        }

        return p
    }

    /// One decl's clang purity, read under its set's lock.
    priv fn _clang_purity(self, f: *FunctionDecl) -> u8 {
        if f->clang_decl == &null {
            return 0
        }

        return ForeignInstantiate::decl_purity(f)
    }

    /// The compiler intrinsics (Lib/builtin/base/intrinsics.k) that keep
    /// the promise: hints with no effect at run time, and for @pure the
    /// ones that only read. Not the traps and aborts (they never return),
    /// the memory writers, or the atomic fences (they synchronize).
    priv fn _is_intrinsic(self, f: *FunctionDecl) -> bool {
        if is_null_addr(self.sc->g) {
            return false
        }

        if !self.sc->g->is_builtin_fid(self._tu.fid_of(f)) {
            return false
        }

        var nm = self._tu.decl_name(f)
        if nm == "__builtin_expect"
            || nm == "__builtin_expect_prob"
            || nm == "__builtin_assume"
            || nm == "__builtin_unpredictable"
            || nm == "__builtin_assume_aligned"
            || nm == "__builtin_unreachable"
            || nm == "__builtin_is_constant_evaluated"
            || nm == "__builtin_target_info" {
            return true
        }

        // The bit operations are functions of their argument's bits alone:
        // they read no memory, so they keep const as well as @pure.
        if nm == "__builtin_ctz"
            || nm == "__builtin_clz"
            || nm == "__builtin_popcount"
            || nm == "__builtin_bswap"
            || nm == "__builtin_rotl"
            || nm == "__builtin_rotr" {
            return true
        }

        if self._level == PurityLevel::Pure
            && (nm == "__builtin_compare_mem" || nm == "__builtin_prefetch") {
            return true
        }

        return false
    }

    /// # writes (const fn and @pure)

    /// `target` is assigned or stepped. Its write is judged once, here; a
    /// const fn's read rules would otherwise report the same place as a
    /// read (`g = x` as "read the global 'g'").
    priv fn _write_target(self, target: *Expr?, at: SourceRange) {
        var before = self._n_reported
        self._write(target, at)
        self._target_quiet = self._n_reported != before
    }

    /// Walks an assignment's target or a step's operand, quiet when its
    /// write was reported. The whole target is quiet, an index inside it
    /// included (`p[g] = x`): its statement already has an error.
    priv fn _dispatch_target(self, e: *Expr?) {
        var saved = self._quiet
        if self._target_quiet {
            self._quiet = true
        }

        self._target_quiet = false
        if e != &null {
            self.dyn()->dispatch_expr(e)
        }

        self._quiet = saved
    }

    /// `target` is assigned (or incremented): a write to a global or
    /// through a pointer breaks both promises; a write to a local does not.
    priv fn _write(self, target: *Expr?, at: SourceRange) {
        var *e? = self._tu.strip_parens(target)
        if e == &null {
            return
        }

        if isa<Expressions::UnsafeExpr>(e) {
            self._write(cast<Expressions::UnsafeExpr>(e)->operand, at)
            return
        }

        if isa<Expressions::TupleLiteralExpr>(e) {
            var *t = cast<Expressions::TupleLiteralExpr>(e)
            for var i: usize = 0; i < t->elements.size(); ++i {
                self._write(t->elements[i], at)
            }

            return
        }

        if isa<Expressions::UnaryOperatorExpr>(e) {
            var *u = cast<Expressions::UnaryOperatorExpr>(e)
            // the step is a write of its own, of the same place
            if u->resolved_op != &null
                || (u->op_token.kind != TokenKind::OpPlusPlus
                    && u->op_token.kind != TokenKind::OpMinusMinus) {
                var star = u->op_token.kind == TokenKind::OpStar
                    && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                self._deref(
                    at,
                    "assign through a pointer",
                    if star => PurityRule::Always else => PurityRule::GivenWrite,
                )
            }

            return
        }

        if isa<Expressions::SubscriptExpr>(e) {
            var *s = cast<Expressions::SubscriptExpr>(e)
            // A user `op []` gives a place, which may be anywhere.
            var through = self._tu.pointee(self._expr_type(s->base)) != &null
            if s->resolved_op != &null || through {
                self._deref(
                    at,
                    "assign through a pointer",
                    if through => PurityRule::Always else => PurityRule::GivenWrite,
                )

                return
            }

            if self._volatile(at, e, "write") {
                return
            }

            self._write(s->base, at)
            return
        }

        if isa<NamedIdentExpr>(e) {
            var *rd? = cast<NamedIdentExpr>(e)->resolved_decl
            // a name for the place its initializer gives
            var *v? = dyn_cast_if_present<VariableDecl>(rd)
            if v != &null && self._names_place(v) && !names_global_storage(rd) {
                if v->init == &null {
                    self._deref(
                        at,
                        "assign through a pointer",
                        PurityRule::GivenWrite,
                    )
                } else {
                    self._write(v->init, at)
                }

                return
            }

            if v == &null && !isa_and_present<ParamDecl>(rd) && !names_global_storage(rd) {
                self._deref(
                    at,
                    "assign through a pointer",
                    PurityRule::GivenWrite,
                )

                return
            }

            if names_global_storage(rd) {
                self._global(at, rd, "write")
            }

            self._volatile(at, e, "write")
            // A parameter passed by reference is the caller's memory.
            var *p? = dyn_cast_if_present<ParamDecl>(rd)
            if p != &null
                && (p->is_self || p->mode == ParamMode::Inout || p->mode == ParamMode::Move) {
                self._deref(at, "assign to a parameter passed by reference")
            } else if p != &null && self._silent() && self._by_reference(p) {
                // By value to the program, but the caller's object to the
                // backend, and the caller's destructor reads it after the
                // call. A written promise stands, without the attribute.
                self._fail = true
            }

            return
        }

        if isa<ChainExpr>(e) {
            var *ch = cast<ChainExpr>(e)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st = ch->steps.get(i)
                if st->access_kind == ChainExpr::AccessKind::Arrow
                    || st->access_kind == ChainExpr::AccessKind::QuestionArrow {
                    self._deref(at, "assign through a pointer")
                    return
                }

                if names_global_storage(st->resolved_decl) {
                    self._global(at, st->resolved_decl, "write")
                    return
                }

                if self._ref_field(st->resolved_decl) {
                    self._deref(at, "assign through a C++ reference")
                    return
                }
            }

            if self._volatile(at, e, "write") {
                return
            }

            if ch->base != &null {
                // `self.x = v` on a method: self is the caller's object.
                var *b? = self._tu.strip_parens(ch->base)
                if b != &null && isa<NamedIdentExpr>(b) {
                    var *p? = dyn_cast_if_present<ParamDecl>(
                        cast<NamedIdentExpr>(b)->resolved_decl,
                    )

                    if p != &null && p->is_self {
                        self._deref(at, "assign to a field of 'self'")
                        return
                    }
                }

                self._write(ch->base, at)
            }

            return
        }

        // What a call or any other expression gives is not this function's.
        self._deref(at, "assign through a pointer", PurityRule::GivenWrite)
    }

    /// # reporting

    priv fn _who(self) -> string {
        return "'" + self._tu.decl_name(self._f) + "'"
    }

    priv fn _promise(self) -> string {
        return if (self._level == PurityLevel::Const) => ("const")
               else => LangAttrs::at(LangAttrs::pure_fn())
    }

    priv fn _head_range(self, f: *FunctionDecl) -> SourceRange {
        return if (f->is_operator) => (f->range) else => f->name.range
    }

    /// The error of `rule` (rule_code), with a note on the function's head that
    /// says what it promised. `what`: the sentence after "<f> is const, so it
    /// cannot". `runs`: the constructor or the specialization that <f> could
    /// call with one more word on its declaration, or null. Whatever a field's
    /// initializer does is that rule's.
    priv fn _report(self,
                    at:         SourceRange,
                    const what: string,
                    rule:       PurityRule = PurityRule::Always,
                    runs:       *FunctionDecl? = null) {
        if self._silent() {
            self._breaks(rule)
            return
        }

        if self._quiet {
            return
        }

        ++self._n_reported
        var *f?    = self._f
        var head   = self._head_range(unwrap!(f))
        var hidden = !self._defaults.is_empty()
        var site   = if (hidden) => (self._built_at) else => at
        var b = self.sc->diag->report(
            rule_code(if hidden => PurityRule::FieldDefault else => rule),
            site.start,
            self._who() + " is " + self._promise() + ", so it cannot " + what,
        )

        b.first(site)
        if hidden {
            var nm = self._tu.decl_name(
                self._defaults[self._defaults.size() - 1],
            )

            b.note(
                at.start,
                "the initializer of field '" + nm + "' runs here and does it",
            )->child_first(at)
        }

        if self._level == PurityLevel::Const {
            b.note(
                head.start,
                self._who() + " is const: it may read only its own inputs",
            )
        } else {
            b.note(
                head.start,
                self._who() + " is " + LangAttrs::at(
                    LangAttrs::pure_fn(),
                ) + ": it may read memory but never write it",
            )
        }

        if runs != &null {
            var to = self._head_range(unwrap!(runs))
            b.note(
                to.start,
                if rule == PurityRule::Construct => f"the constructor is declared here; an 'eval fn' constructor may run in {self._who()}"
                else => f"this specialization answers the call; {self._who()} may call it when it is {self._promise()} too",
            )->child_first(to)
        }

        b.emit()
    }

    /// The promise cannot stand on this function at all. `fix`: offer to
    /// remove the written `const` / `@pure` (FunctionDecl::purity_at).
    priv fn _report_head(self, f: *FunctionDecl, const why: string, fix: bool) {
        if self._silent() {
            self._fail = true
            return
        }

        var head = self._head_range(f)
        var at   = if (f->purity_at.is_valid()) => (f->purity_at) else => head
        var b = self.sc->diag->report(
            DiagID::SC200E,
            at.start,
            self._who() + " is " + self._promise() + " but " + why,
        )

        b.first(at)
        b.note(head.start, "the function is declared here")
        if fix && f->purity_at.is_valid() {
            b.remove(f->purity_at, "remove '" + self._promise() + "'")
        }

        b.emit()
    }

    /// `d` is the global or static (names_global_storage) read or written.
    priv fn _global(self, at: SourceRange, d: *Decl?, const verb: string) {
        if self._silent() {
            self._fail = true
            return
        }

        var what = if (isa_and_present<FieldDecl>(d)) => (" the static field '")
                   else => " the global '"
        self._report(at, verb.copy() + what + self._tu.decl_name(d) + "'")
    }

    /// `e` is read or written: every access to volatile memory is a side
    /// effect, so neither promise allows one. True when it was one.
    priv fn _volatile(self, at: SourceRange, e: *Expr?, const verb: string) -> bool {
        var rule = PurityRule::Volatile
        var what = self._volatile_what(e, &rule)
        if what.is_empty() {
            return false
        }

        self._report(at, verb.copy() + " " + what, rule)
        return true
    }

    /// The one place that decides an access is volatile; "" when it is not.
    /// A variable or a field answers by its declared type, an element of an
    /// array of volatile and a dereference by the access's own type, and a
    /// path by every step of it and by what each `->` points at. What a
    /// path or an element starts from is an expression of its own, which
    /// answers for itself, so one access gets one error. `rule` becomes Always
    /// for the variable, the field, the element or the pointee that is
    /// declared volatile itself.
    priv fn _volatile_what(self, e: *Expr?, rule: *PurityRule) -> string {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return ""
        }

        var atomic_ = self._atomic_what(unwrap!(x))
        if atomic_.size() > 0 {
            *rule = PurityRule::Always
            return atomic_
        }

        if isa<NamedIdentExpr>(x) {
            var *d? = cast<NamedIdentExpr>(x)->resolved_decl
            var *v? = dyn_cast_if_present<VariableDecl>(d)
            var *p? = dyn_cast_if_present<ParamDecl>(d)
            var *t? = if v != &null => v->type_ else => &null
            if p != &null {
                t = p->type_
            }

            if self._is_volatile(t) {
                if v != &null {
                    self._itself(t, rule)
                }

                return "the volatile '" + self._tu.decl_name(d) + "'"
            }

            return ""
        }

        if isa<ChainExpr>(x) {
            var *ch = cast<ChainExpr>(x)
            if ch->steps.size() == 0 {
                return ""
            }

            for var i = ch->steps.size(); i > 0; --i {
                var *st  = ch->steps.get(i - 1)
                var *fd? = dyn_cast_if_present<FieldDecl>(st->resolved_decl)
                if fd != &null && self._is_volatile(fd->type_) {
                    if i == ch->steps.size() {
                        self._itself(fd->type_, rule)
                    }

                    return "the volatile field '" + self._tu.decl_name(fd) + "'"
                }

                var *sv? = dyn_cast_if_present<VariableDecl>(st->resolved_decl)
                if sv != &null && self._is_volatile(sv->type_) {
                    return "the volatile '" + self._tu.decl_name(sv) + "'"
                }

                var arrow = st->access_kind == ChainExpr::AccessKind::Arrow
                    || st->access_kind == ChainExpr::AccessKind::QuestionArrow
                var *from? = if i == 1 => self._expr_type(ch->base)
                             else => ch->steps.get(i - 2)->resolved_type
                if arrow && self._is_volatile(self._tu.pointee(self._tu.object_of(from))) {
                    return "volatile memory through a pointer"
                }
            }

            return ""
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *s = cast<Expressions::SubscriptExpr>(x)
            if s->resolved_op == &null
                && self._is_volatile(x->type_)
                && !self._is_volatile(self._expr_type(s->base)) {
                self._itself(x->type_, rule)
                return "a volatile array element"
            }

            return ""
        }

        if isa<Expressions::UnaryOperatorExpr>(x) {
            var *u = cast<Expressions::UnaryOperatorExpr>(x)
            if u->resolved_op == &null
                && u->op_token.kind == TokenKind::OpStar
                && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix
                && self._is_volatile(x->type_) {
                self._itself(x->type_, rule)
                return "volatile memory through a pointer"
            }
        }

        return ""
    }

    /// What a C++ reference of type `t` refers to is not declared here.
    priv fn _itself(self, t: *Type?, rule: *PurityRule) {
        if t != &null && canon_has_volatile(unwrap!(t)->canonical) {
            *rule = PurityRule::Always
        }
    }

    /// `x` reads an atomic, whose value another thread may change between two
    /// calls; "" when it reads none. A chain reads one at any of its steps
    /// (`h->p->v` loads the atomic `p`), and its base is visited by itself.
    priv fn _atomic_what(self, x: *Expr) -> string {
        if isa<ChainExpr>(x) {
            var *ch = cast<ChainExpr>(x)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *fd? = dyn_cast_if_present<FieldDecl>(
                    ch->steps.get(i)->resolved_decl,
                )

                var what = self._atomic_field_what(fd)
                if !what.is_empty() {
                    return what
                }
            }

            return ""
        }

        if x->type_ == &null || !canon_has_atomic(unwrap!(x->type_)->canonical) {
            return ""
        }

        if isa<NamedIdentExpr>(x) {
            var *d? = cast<NamedIdentExpr>(x)->resolved_decl
            return if (d != &null) => ("the atomic '" + self._tu.decl_name(d) + "'")
                   else => "an atomic"
        }

        if isa<Expressions::SubscriptExpr>(x) {
            return "an atomic array element"
        }

        return if (isa<Expressions::UnaryOperatorExpr>(x)) => ("atomic memory through a pointer")
               else => ""
    }

    /// How an error names the atomic field `fd`; "" when it is not atomic.
    priv fn _atomic_field_what(self, fd: *FieldDecl?) -> string {
        if fd == &null
            || fd->type_ == &null
            || !canon_has_atomic(unwrap!(fd->type_)->canonical) {
            return ""
        }

        return "the atomic field '" + self._tu.decl_name(fd) + "'"
    }

    priv fn _is_volatile(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = if (t->canonical != &null) => (t->canonical) else => t
        return canon_has_volatile(peel_ref(c))
    }

    /// A value of type `t` is volatile memory or holds some in place, so a
    /// copy of it, whole, touches that. Only an array, a nullable, a record
    /// and an enum's payload hold another value in place. A type parameter
    /// is not asked: no value of one is copied under a mark (_owns).
    priv fn _holds_volatile(self, t: *Type?, depth: u32 = 0) -> bool {
        if self._is_volatile(t) || depth > 16 {
            return true
        }

        var *v?  = self._tu.object_of(t)
        var *el? = self._tu.element_of(v)
        if el != &null {
            return self._holds_volatile(el, depth + 1)
        }

        var *nt? = dyn_cast_if_present<NullableType>(v)
        if nt != &null {
            return self._holds_volatile(nt->inner, depth + 1)
        }

        var *rt? = dyn_cast_if_present<RecordType>(v)
        if rt == &null {
            return false
        }

        var key = rt as usize as u64
        var it  = self._vol_known.find(key)
        if it != self._vol_known.end() {
            return it->second == (1 as u8)
        }

        // a record that holds itself does so through a pointer
        self._vol_known[key] = 2
        var yes = self._record_volatile(unwrap!(rt), depth)
        if yes {
            self._vol_known[key] = 1
        }

        return yes
    }

    priv fn _record_volatile(self, rt: *RecordType, depth: u32) -> bool {
        for var i: usize = 0; i < rt->args.size(); ++i {
            if self._holds_volatile(rt->args[i], depth + 1) {
                return true
            }
        }

        var *d?  = self.sc->body_of(rt->decl)
        var *en? = dyn_cast_if_present<EnumDecl>(d)
        if en != &null {
            for var i: usize = 0; i < en->variants.size(); ++i {
                if self._fields_volatile(en->variants[i]->payload, depth) {
                    return true
                }
            }

            return false
        }

        var bases = decl_bases(d)
        for var i: usize = 0; i < bases.size(); ++i {
            if self._holds_volatile(
                Substitution(self.sc).base_through(rt, bases.get(i)),
                depth + 1,
            ) {
                return true
            }
        }

        return self._fields_volatile(decl_fields(d), depth)
    }

    priv fn _fields_volatile(self, fs: FrozenList<*FieldDecl>, depth: u32) -> bool {
        for var i: usize = 0; i < fs.size(); ++i {
            if !fs[i]->is_static() && self._holds_volatile(fs[i]->type_, depth + 1) {
                return true
            }
        }

        return false
    }

    priv fn _deref(self,
                   at:         SourceRange,
                   const what: string,
                   rule:       PurityRule = PurityRule::Always) {
        self._report(at, what, rule)
    }

    priv fn _call(self,
                  at:           SourceRange,
                  const callee: string,
                  rule:         PurityRule = PurityRule::Always,
                  runs:         *FunctionDecl? = null) {
        if self._silent() {
            self._fail = true
            return
        }

        var ok = if (self._level == PurityLevel::Const) => ("a const fn, an eval fn or a side-effect-free intrinsic")
                 else => "a const fn, a " + LangAttrs::at(
                     LangAttrs::pure_fn(),
                 ) + " fn, an eval fn or a side-effect-free intrinsic"
        self._report(at, "call " + callee + ", which is not " + ok, rule, runs)
    }
}
