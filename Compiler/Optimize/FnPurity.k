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
///                      a fixed array, `self`): memory(none) lets clang
///                      move the call across a store to it. A type pack's
///                      elements are inputs that arrive as references, so
///                      Speller::fn_attrs spells such a function pure.
///       @pure          may read memory, never write it: no write to a
///                      global or static, no assignment through a pointer.
///       both           call only const fns, @pure fns, eval fns and the
///                      side-effect-free intrinsics (a user operator, a
///                      conversion operator and a constructor are calls,
///                      and so are two that no node shows: an implicit
///                      conversion's `@implicit op as`, judged at the
///                      converted expression from SemaContext::
///                      implicit_convs, and a `match` pattern's test of a
///                      record against a constant, its `op ==`, judged at
///                      the pattern);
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

import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::Context::SymbolTable::DeclName
import AST::DeclFacts::{
    decl_in_generic_scope,
    decl_is_file_main,
    decl_is_imported,
    decl_is_requirement,
    decl_spec_kind,
    fn_keeps_value_params,
    is_global_storage,
    names_global_storage,
    param_is_plain_value,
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
import AST::Kind::StmtKind::StmtKind
import AST::Kind::TypeKind::TypeKind
import AST::LangItems::LangAttrs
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
    FieldDecl,
    FnBodyKind,
    FunctionDecl,
    ParamDecl,
    ParamOwner,
    PurityLevel,
    PurityProof,
    SpecKind,
    TransferKind,
    VariableDecl,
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
    IndexedForStmt,
    IterKind,
    RangedForStmt,
    RuntimeAssertStmt,
    WhileLoopStmt,
}
import AST::Node::Types::TypeOfType
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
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
import Sema::Resolve::MemberLookup::MemberLookup
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::LaneRules::as_lane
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
    priv var _unbounded: bool            = false
    priv var _bad_call:  bool            = false
    priv var _deps:      [*FunctionDecl]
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
    /// Errors the Check walk has reported. _target_reported: the
    /// assignment or step just visited had its target's write reported, so
    /// _dispatch_target walks that target with _quiet set: a write is not
    /// also a read, a dereference or an index of the same place.
    priv var _n_reported:      usize = 0
    priv var _target_reported: bool  = false
    priv var _quiet:           bool  = false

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
        self._deps.clear()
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
            for var j: usize = 0; j < f->params.size(); ++j {
                if runtime_param_extent(f->params[j]) != &null {
                    self._crashes()
                }
            }

            self._walk_body(f)
            traps.push(self._traps)
            crashes.push(self._crash)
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
        while changed {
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
                for var k = dep_lo[i]; k < dep_lo[i + 1]; ++k {
                    var p = self._proof_of(self._deps[k])
                    if p == PurityProof::Crashes {
                        crash = true
                    } else if p != PurityProof::Proven {
                        all = false
                        break
                    }

                    if !self._speculatable(self._deps[k]) {
                        spec = false
                    }
                }

                if all {
                    self._mark(
                        f,
                        if (crash) => (PurityProof::Crashes) else => PurityProof::Proven,
                    )

                    self._speculate(f, spec)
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
        self._check_head(f)
        if !self._fail {
            self._walk_body(f)
        }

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
    priv fn _edge(self, f: *FunctionDecl) {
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
            self._deps.push(f)
            return
        }

        if self._level_of(f) == PurityLevel::None && self._foreign_purity(f) != 0 {
            // A C/C++ function's promise says nothing of the arguments it
            // may be handed (`strlen` of a pointer the program never passed).
            self._traps = true
            return
        }

        self._bad_call = true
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
    /// ConstEval folds, or `sizeof` / `alignof` of a type, whose zero is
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

    /// A loop or jump whose end is not proven: `while` and `loop` as
    /// written, a C-style `for`, a label (a jump's target), and a `for ...
    /// in` that is not a bounded loop by now. An `eval for` and a loop over
    /// a pack unroll at compile time.
    priv fn _unbounded_stmt(self, n: *Stmt) -> bool {
        match n->kind {
            case StmtKind::WhileLoopStmt {
                return !cast<WhileLoopStmt>(n)->bounded
            } case StmtKind::LoopStmt, StmtKind::LabelIntrinsicStmt, StmtKind::JumpIntrinsicStmt {
                return true
            } case StmtKind::IndexedForStmt {
                return !cast<IndexedForStmt>(n)->is_eval
            } case StmtKind::RangedForStmt {
                var *r = cast<RangedForStmt>(n)
                return !r->is_eval && r->iter_kind != IterKind::Pack
            } default {
                return false
            }
        }

        return false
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

        // A ZstParamLowering twin holds the user's body: judged as written.
        if (f->is_implicit && f->erased_pair == &null) || f->is_poisoned() {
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
            && !self.sc->unwind_all_on()
            && f->has_body()
            && !decl_is_imported(unsafe (f->first_decl() as *FunctionDecl?)) {
            // X stamps no_unwind on every typed function but one marked
            // `@unwind`; under -funwind none is stamped, and the attribute
            // itself then supplies the nounwind every callee also keeps. A
            // definition of a header's function has the header's spec.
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

    /// Inference: a node kind outside this list is a construct the rules do
    /// not model (a closure, a match a lowering has not removed, a panic
    /// slot), so the function is impure.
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

        if self._walk == PurityWalk::Prove && n->kind == ExprKind::UnsafeExpr {
            self._traps = true
        }

        if (self._walk != PurityWalk::Infer) {
            return true
        }

        match n->kind {
            case ExprKind::IntegerLiteralExpr,       ExprKind::FloatingLiteralExpr,
                 ExprKind::CharacterLiteralExpr,     ExprKind::BooleanLiteralExpr,
                 ExprKind::NullLiteralExpr,          ExprKind::StringLiteralExpr,
                 ExprKind::TupleLiteralExpr,         ExprKind::NamedInitializerExpr,
                 ExprKind::AnonInitializerExpr,      ExprKind::InitListExpr,
                 ExprKind::ChainExpr,                ExprKind::CallExpr,
                 ExprKind::SubscriptExpr,            ExprKind::NamedIdentExpr,
                 ExprKind::UnaryOperatorExpr,        ExprKind::BinaryOperatorExpr,
                 ExprKind::AssignOperatorExpr,       ExprKind::IfExpr,
                 ExprKind::SizeOfExpr,               ExprKind::AlignOfExpr,
                 ExprKind::OffsetOfExpr,             ExprKind::TypeTraitExpr,
                 ExprKind::UnsafeExpr,               ExprKind::TypeCastExpr,
                 ExprKind::ImplicitBoundaryCastExpr, ExprKind::ParenExpr,
                 ExprKind::NamedArgExpr,             ExprKind::StmtExpr {
                return true
            } default {
                self._fail = true
                return true
            }
        }

        return true
    }

    fn visit_stmt(self, n: *Stmt) -> bool {
        if self._walk == PurityWalk::Prove && !is_null_addr(n) && self._unbounded_stmt(n) {
            self._unbounded = true
        }

        // A loop the proof takes for bounded still runs as long as a value
        // says (header, "Speculation").
        if self._walk == PurityWalk::Prove
            && !is_null_addr(n)
            && (n->kind == StmtKind::UnsafeBlockStmt
                || n->kind == StmtKind::WhileLoopStmt
                || self._unbounded_stmt(n)) {
            self._traps = true
        }

        if (self._walk != PurityWalk::Infer)
            || self._level == PurityLevel::None
            || is_null_addr(n) {
            return true
        }

        match n->kind {
            case StmtKind::CompoundStmt,      StmtKind::ExpressionStmt,
                 StmtKind::DeclStmt,          StmtKind::ReturnStmt,
                 StmtKind::BreakStmt,         StmtKind::ContinueStmt,
                 StmtKind::StaticAssertStmt,  StmtKind::ConditionalStmt,
                 StmtKind::WhileLoopStmt,     StmtKind::LoopStmt,
                 StmtKind::IndexedForStmt,    StmtKind::LabeledStmt,
                 StmtKind::UnsafeBlockStmt,   StmtKind::InlineBlockStmt,
                 StmtKind::EvalBlockStmt,     StmtKind::LabelIntrinsicStmt,
                 StmtKind::JumpIntrinsicStmt {
                return true
            } default {
                self._fail = true
                return true
            }
        }

        return true
    }

    fn visit_named_ident_expr(self, n: *NamedIdentExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if self._level == PurityLevel::Const && names_global_storage(n->resolved_decl) {
            self._global(n->range, n->resolved_decl, "read")
        }

        self._reads(n->resolved_decl)
        if isa_and_present<VariableDecl>(n->resolved_decl) {
            self._volatile(n->range, n, "read")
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

    fn visit_chain_expr(self, n: *ChainExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        for var i: usize = 0; i < n->steps.size(); ++i {
            var *st = n->steps.get(i)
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
        }

        self._volatile(n->range, n, "read")
        return true
    }

    fn visit_subscript_expr(self, n: *Expressions::SubscriptExpr) -> bool {
        if self._level == PurityLevel::None || is_null_addr(n) {
            return true
        }

        if n->resolved_op != &null {
            self._callee(n->range, n->resolved_op)
            self._hands(n->base)
            self._hands(n->index)
            return true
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
            self._callee(n->range, n->resolved_op)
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
            self._callee(n->range, n->resolved_op)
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
            self._callee(n->range, n->resolved_op)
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
        return true
    }

    /// The target is walked after its node's visit (pre-order), so the
    /// visit's verdict on the write is still fresh in _target_reported.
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
            self._callee(n->range, n->resolved_op)
            self._hands(n->operand)
        }

        if n->resolved_ctor != &null {
            self._callee(n->range, n->resolved_ctor)
            self._hands(n->operand)
        }

        if n->asserting_downcast {
            self._report(
                n->range,
                "make an asserting downcast: a mismatch stops the program, and the promise says every call returns",
            )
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
                self._call(n->range, "a function value")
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

            // A type's construction without a user constructor: its value
            // is what may own memory.
            self._made(n, n->range)
            return true
        }

        if self._copy_into_local(n, f) {
            return true
        }

        if !self._callee(n->range, d) {
            return true
        }

        self._made(n, n->range)
        self._arg_copies(n, f)
        return true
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
            self._made(n, n->range)
        }

        return true
    }

    fn visit_anon_initializer_expr(self, n: *Expressions::AnonInitializerExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
        }

        return true
    }

    fn visit_init_list_expr(self, n: *Expressions::InitListExpr) -> bool {
        if self._level != PurityLevel::None && !is_null_addr(n) {
            self._made(n, n->range)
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
            self._report(
                n->range,
                "unwrap with '!': a null stops the program, and the promise says every call returns",
            )
        }

        return true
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

        if n->raw_slot || n->place_ref {
            return true
        }

        var *t? = n->type_
        if t == &null && n->init != &null {
            t = self._expr_type(n->init)
        }

        // the length may be negative or more than there is memory for
        if runtime_array_of(t) != &null {
            self._crashes()
        }

        if t != &null && self._owns(t) {
            var nm = self._tu.decl_name(n)
            self._report(
                n->name.range,
                "hold '" + nm + "', a '" + self._tu.str(
                    t,
                ) + "': making one allocates, and its destructor frees",
            )
        }

        return true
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

        return c->kind == TypeKind::RecordType || c->kind == TypeKind::GenericParamType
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

    /// A value of `t` is more than its bytes: its copy or its destructor
    /// runs code (a string, a vector, a record holding one, a type that
    /// depends on a generic parameter and so may be either).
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
        if self._tu.is_tuple(c) {
            var tf = lc->facts_of_type_concrete(c, "FnPurityCheck")
            return tf.trivial_dtor != LifecycleTri::Yes
                || tf.trivially_copyable != LifecycleTri::Yes
        }

        var f = lc->facts_of_type(c)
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
            if ai < 0 && (p->default_val != &null || p->default_thunk != &null) {
                // The default is evaluated here, in the caller, and it is
                // code nothing in this body shows.
                if self._silent() {
                    self._fail = true
                    return
                }

                self._report(
                    n->range,
                    "use the default of parameter '" + self._tu.decl_name(
                        p,
                    ) + "': it is code this function runs without showing it",
                )

                continue
            }

            if p->is_const || p->mode != ParamMode::Value {
                continue
            }

            if ai < 0 || (ai as usize) >= n->args.size() {
                continue
            }

            var *a? = self._tu.strip_parens(*n->args.get(ai as usize))
            if a == &null {
                continue
            }

            if (!isa<NamedIdentExpr>(a))
                && (!isa<ChainExpr>(a))
                && !isa<Expressions::SubscriptExpr>(a) {
                continue
            }

            if a->type_ == &null || !self._owns(a->type_) {
                continue
            }

            if self._silent() {
                self._fail = true
                return
            }

            self._report(
                a->range,
                "copy a '" + self._tu.str(
                    a->type_,
                ) + "' into a parameter: the copy allocates, and its destructor frees",
            )
        }
    }

    /// A call of `d` (a function, an operator, a constructor) at `at`:
    /// true when it may be made. A non-function callee (a record's implicit
    /// construction) is not a call.
    priv fn _callee(self, at: SourceRange, d: *Decl?) -> bool {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f == &null {
            return true
        }

        if self._walk == PurityWalk::Prove {
            self._edge(f)
            return true
        }

        if self._callable(f) {
            return true
        }

        if self._silent() {
            self._fail = true
            return false
        }

        if decl_is_requirement(f) {
            self._report(
                at,
                "call the interface requirement '" + self._tu.decl_name(
                    d,
                ) + "': the conformer's body decides what it does",
            )

            return false
        }

        self._call(at, "'" + self._tu.decl_name(d) + "'")
        return false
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

        var *u? = dyn_cast_if_present<Expressions::UnaryOperatorExpr>(dst)
        if u == &null
            || u->op_token.kind != TokenKind::OpAmp
            || u->resolved_op != &null
            || u->fix != Expressions::UnaryOperatorExpr::Fix::Prefix {
            return false
        }

        return self._local_storage(u->operand)
    }

    /// `e` names storage of the function being checked: a local (not a
    /// static, a global or a parameter), an element of a local array, or a
    /// field of one reached by `.` steps. A static field is not in the
    /// local, and a C++ reference field names the object it refers to
    /// (`&q.ref` is that object's address), so neither step qualifies.
    priv fn _local_storage(self, e: *Expr?) -> bool {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return false
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *s = cast<Expressions::SubscriptExpr>(x)
            if s->resolved_op != &null || self._tu.pointee(self._expr_type(s->base)) != &null {
                return false
            }

            return self._local_storage(s->base)
        }

        if isa<ChainExpr>(x) {
            var *ch = cast<ChainExpr>(x)
            for var i: usize = 0; i < ch->steps.size(); ++i {
                var *st = ch->steps.get(i)
                if st->access_kind != ChainExpr::AccessKind::Dot
                    || names_global_storage(st->resolved_decl)
                    || self._ref_field(st->resolved_decl) {
                    return false
                }
            }

            return ch->base != &null && self._local_storage(ch->base)
        }

        if !isa<NamedIdentExpr>(x) {
            return false
        }

        var *v? = dyn_cast_if_present<VariableDecl>(
            cast<NamedIdentExpr>(x)->resolved_decl,
        )

        return v != &null && !is_global_storage(v)
    }

    /// May the current function call `f`? Either redecl may carry the
    /// attribute (`fn` declared in one place, defined in another), so the
    /// chain's canonical is asked too; inference's verdict counts like a
    /// written promise.
    priv fn _callable(self, f: *FunctionDecl) -> bool {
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

        var fp = self._foreign_purity(f)
        if fp == 1 || fp == 2 && self._level == PurityLevel::Pure {
            return true
        }

        return self._is_intrinsic(f)
    }

    /// What clang says of a C/C++ callee: 0 none, 1 const, 2 pure. Read off
    /// its clang decl's attributes (or, for a builtin Kairo minted from the
    /// table, the table's entry), so a `strlen` or an `abs` keeps the promise
    /// and a `sqrt` (errno) does not, exactly as under our -fmath-errno. A
    /// decl whose header set was released (clang_decl nulled) says 0.
    ///
    /// Never clang_decl_purity directly: this check runs on a pool
    /// thread while another may be filling an instance in the same clang
    /// AST, and the redeclaration walk must hold the set's sema_lock()
    /// ForeignInstantiate::decl_purity takes it.
    priv fn _foreign_purity(self, f: *FunctionDecl) -> u8 {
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
        self._target_reported = self._n_reported != before
    }

    /// Walks an assignment's target or a step's operand, quiet when its
    /// write was reported. The whole target is quiet, an index inside it
    /// included (`p[g] = x`): its statement already has an error.
    priv fn _dispatch_target(self, e: *Expr?) {
        var saved = self._quiet
        if self._target_reported {
            self._quiet = true
        }

        self._target_reported = false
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

        if isa<Expressions::UnaryOperatorExpr>(e) {
            var *u = cast<Expressions::UnaryOperatorExpr>(e)
            if u->op_token.kind == TokenKind::OpStar
                && u->fix == Expressions::UnaryOperatorExpr::Fix::Prefix {
                self._deref(at, "assign through a pointer")
            }

            return
        }

        if isa<Expressions::SubscriptExpr>(e) {
            var *s = cast<Expressions::SubscriptExpr>(e)
            if self._tu.pointee(self._expr_type(s->base)) != &null {
                self._deref(at, "assign through a pointer")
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
        }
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

    /// The error, with a note on the function's head that says what it
    /// promised. `what`: the sentence after "<f> is const, so it cannot".
    priv fn _report(self, at: SourceRange, const what: string) {
        if self._silent() {
            self._fail = true
            return
        }

        if self._quiet {
            return
        }

        ++self._n_reported
        var *f?  = self._f
        var head = self._head_range(unwrap!(f))
        var b = self.sc->diag->report(
            DiagID::SC200E,
            at.start,
            self._who() + " is " + self._promise() + ", so it cannot " + what,
        )

        b.first(at)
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
        var what = self._volatile_what(e)
        if what.is_empty() {
            return false
        }

        self._report(at, verb.copy() + " " + what)
        return true
    }

    /// The one place that decides an access is volatile; "" when it is not.
    /// A variable or a field answers by its declared type, an element of an
    /// array of volatile and a dereference by the access's own type. An
    /// element of a `volatile [T; N]` is left to its base, which is the
    /// volatile variable or field, so one access gets one error.
    priv fn _volatile_what(self, e: *Expr?) -> string {
        var *x? = self._tu.strip_parens(e)
        if x == &null {
            return ""
        }

        if isa<NamedIdentExpr>(x) {
            var *v? = dyn_cast_if_present<VariableDecl>(
                cast<NamedIdentExpr>(x)->resolved_decl,
            )

            if v != &null && self._is_volatile(v->type_) {
                return "the volatile '" + self._tu.decl_name(v) + "'"
            }

            return ""
        }

        if isa<ChainExpr>(x) {
            var *ch = cast<ChainExpr>(x)
            if ch->steps.size() == 0 {
                return ""
            }

            var *fd? = dyn_cast_if_present<FieldDecl>(
                ch->steps.get(ch->steps.size() - 1)->resolved_decl,
            )

            if fd != &null && self._is_volatile(fd->type_) {
                return "the volatile field '" + self._tu.decl_name(fd) + "'"
            }

            return ""
        }

        if isa<Expressions::SubscriptExpr>(x) {
            var *s = cast<Expressions::SubscriptExpr>(x)
            if s->resolved_op == &null
                && self._is_volatile(x->type_)
                && !self._is_volatile(self._expr_type(s->base)) {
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
                return "volatile memory through a pointer"
            }
        }

        return ""
    }

    priv fn _is_volatile(self, t: *Type?) -> bool {
        return t != &null && canon_has_volatile(unwrap!(t)->canonical)
    }

    priv fn _deref(self, at: SourceRange, const what: string) {
        self._report(at, what)
    }

    priv fn _call(self, at: SourceRange, const callee: string) {
        if self._silent() {
            self._fail = true
            return
        }

        var ok = if (self._level == PurityLevel::Const) => ("a const fn, an eval fn or a side-effect-free intrinsic")
                 else => "a const fn, a " + LangAttrs::at(
                     LangAttrs::pure_fn(),
                 ) + " fn, an eval fn or a side-effect-free intrinsic"
        self._report(at, "call " + callee + ", which is not " + ok)
    }
}
