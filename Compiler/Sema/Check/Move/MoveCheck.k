/// --- The Kairo Project ------------------ Sema/Check/Move/MoveCheck.k --- ///
///
/// Moves: the type must be movable, and a moved-from binding may
/// not be read again until it is reassigned.
///
///   \detail
///     (a) At a call whose parameter is `@move`, the argument's type must be
///         movable (lifecycle_of(sc)->facts_of). Error naming the type and why.
///
///     (b) What moves. An argument to a `@move` parameter, whatever its
///         type. And a MOVE value (moves_on_pass) wherever it is
///         transferred (Doc: Ownership, Function Parameters): passed to a
///         by-value parameter or a C++ `T&&`, initializing a variable,
///         assigned, or returned when it is not a bare local. A C++ `T&` or
///         `const T&` borrows; a const value cannot be moved from; a
///         temporary is moved by C++ on its own. Each transfer is recorded in
///         SemaContext::move_sites, and CopyMoveLowering casts exactly those
///         to `T&&`: what C++ moves is what this pass counts. A user
///         operator's operands are its arguments (binary, compound
///         assignment and subscript alike), and an expression body's value
///         is returned.
///
///     (b') Pending. Two transfers move only if the binding is not read
///         again (PendingMove): one of a value whose category its generic
///         instance decides (`var y = x`, `x: T`), and an expansion `xs...`
///         of a forwarding pack. A later read on any path, the next
///         iteration of a loop included, leaves the earlier one a copy.
///         Neither marks the binding moved-from: the pattern does not know
///         whether the instance is MOVE. Neither moves a binding whose
///         address is taken anywhere in the body (`&x`, `&x.f`, a pointer
///         capture, a C++ `T&` or `@inout` argument, `&a` of a `for` binding
///         over it): a read through that pointer is no read of the binding.
///         A transfer of such a value out of storage the body does not own
///         (`*p`, `p->f`, `*f()`, a part of `self` or of a reference
///         parameter) is not pending: it moves at an instance that cannot
///         copy the value and copies at every other (MoveKind::Instance),
///         as the transfer of a MOVE value does in a body that is not
///         generic. A later read of that storage, and a transfer out of a
///         const place, are judged per instance too. So is a transfer of a
///         pack element (`for a in args { one(a) }`), which copies at every
///         instance: one that cannot copy the element reports SC182E. A
///         value of a record over the pack (`o: Outcome<i32, E...>`) is no
///         element and is pending like any other.
///
///     (b'') Match binders. A `case var x` binder of a type that cannot be
///         copied borrows what it matched (PatternTyping). A transfer of
///         one inside a constructor pattern (`case .Found(var x)`), as
///         the arm's value, a return, a by-value argument or an initializer,
///         takes the payload by move when the match owns its scrutinee:
///         a temporary, or a local or by-value parameter of the body
///         (_owned_scrutinee). That scrutinee is then moved-from, from the
///         transfer on, so a later read of it is a use after move. Over any
///         other scrutinee the transfer is a copy the type cannot make
///         (d). The binder stays read-only either way; once every body is
///         walked it names the payload by `T&` (VariableDecl::moves_payload),
///         and each of its transfers moves the payload out at that point.
///
///     (c) Use after move. A moved local or parameter (`self` included), or
///         a part of one, is MOVED-FROM from that point. A part is a field
///         path (`p.a.b`, `self.r`) or what a pointer on the path points at
///         (`p->r`, `*p`, `h.link->a`). A later READ that touches it (the
///         part, something inside it, or storage that holds it by value)
///         in the same function body is an error; the pointer itself stays
///         readable. An assignment to it, or to something enclosing it,
///         clears it; at a join, moved on either path means moved. A `var`
///         declaration starts a new binding. A move out of an element
///         (`v[i]`) leaves the container moved-from: which element is gone
///         is not tracked. `p[i]` on a pointer is not tracked at all.
///
///     (d) Copies it cannot make. A transfer that copies a value whose type
///         cannot be copied is SC182E here rather than in clang: a MOVE value
///         out of a place const by its type or root (place_has_const_root:
///         `self.r` in a `const self` method, `p.r` of a `const p`), an
///         element reached through a C++ `T&` (never moved from), a MOVE
///         value reached through a pointer or a reference (`p->f`, `*p`, a
///         reference a call returns: _unowned_move; `std::move(...)`
///         is the explicit hand-off and moves), a deleted
///         or constraint-dropped `@copy`, `v[i] = v[j]` of a MOVE element (a
///         move out of `x[i]` is not decided), and four copies the language
///         makes on its own: `yield` of a const place, a plain `for` binder,
///         the left operand of an `op +` derived from `op +=`, and the
///         elements of a vector, set or map literal.
///
///     Storage the body does not own (`self`, an `@inout` parameter, what
///     a parameter points at, a `|*x|` capture inside its closure) that is
///     still moved-from at a return is recorded on the function
///     (FunctionDecl::move_out, _exit), and a call marks the same part of
///     its argument moved-from (_call_leaves). Only the called declaration
///     is consulted: a call through an interface, a virtual method, a
///     function pointer or a stored closure marks nothing. A C++ function's
///     body is read instead (_call_cxx): a MOVE argument it moves out of
///     through a `T&` / `T*` is moved-from, and one it cannot be inspected
///     for is an unchecked assumption.
///
///     Each record says on which outcomes of the call the part is
///     moved-from (MoveOut::when), from the exits that leave it so: `return
///     true` / `return false` of a `bool` function, `return null` / a return
///     of a value that cannot be null of a `T?` function, any other return,
///     and a panic that leaves the body (a `panic`, or a call that may panic
///     outside a `try` that catches it). A call that is a condition (of an
///     `if`, an `else if`, a `while` or a C-style `for`, alone or under `!`,
///     `&&`, `||`, a postfix `?`, or `== null` / `!= null`) marks each
///     branch with the outcomes that reach it (_cond). A `return` of such
///     a condition from a `bool` function, or of a call of the function's
///     own `T?` type, leaves once per outcome of the call from the state
///     that outcome reaches, so the function's record carries its callee's
///     (_return); an expression body is that `return`. A local
///     initialised from a call (`var ok = q.push(&t)`) holds the call's
///     outcome (CondLink): its marks stand on every outcome until a test of
///     the local, which splits them as a test of the call would, as long as
///     nothing else has used the local or moved the part. A call anywhere
///     else, its result passed on, marks what any return leaves.
///     The path a panic takes from a call marks what a panic leaves: the
///     catch arms of the enclosing `try`, or the caller's own panic exit.
///     A part moved on the way to a panic is recorded with the panic's
///     type when that is known statically (a `panic X`, a call with a
///     declared set, a callee's own record), and the path is taken once
///     per such type: a typed catch arm receives only the panics it
///     catches (_arm_entry_of), and one that catches the type stops it.
///
///     By name only. A second pointer to the same object does not see a
///     move made through the first; that stays AMT's (Stage 2).
///
///     Path-insensitive by design: the right operand of `&&` moves on one
///     path only, so after `if a && f(x) { return }` x is maybe-moved, and a
///     read under `if !a` is reported. Proving it unreachable would need the
///     values of conditions, which this dataflow does not track.
///
///   \par Flow
///     The walk is the RAV's, with dispatch_expr / dispatch_stmt overridden
///     for the constructs that fork or end a path: if/match/try (stmt and
///     expr forms), `&&`/`||`, loops, return/break/continue/panic, and a
///     call typed `!` (`-> !`, `__builtin_trap()`, an imported
///     `[[noreturn]]`). Everything else falls through to the base
///     traversal, whose children route back here. A loop body is walked
///     TWICE, the second time with the back edge joined in, so a move on
///     iteration one that is read on iteration two is seen; diagnostics are
///     deduplicated by (binding, use). A path that has returned is `dead`
///     and contributes nothing to a join.
///
///     A `finally` body is NOT walked where it is written. It runs when its
///     block is LEFT, so it is recorded as pending on that block and walked
///     at every exit of it over the state at that exit: the block's end,
///     and each return, break, continue or panic that leaves it (return and
///     panic after their operand; every open block, innermost first; break
///     and continue down to the loop body's). A call that does not return
///     leaves no block: the process ends and no destructor runs, so no
///     body is walked on that path. The body's own moves and clears persist
///     past a fallthrough, break or continue, which is where they happen.
///
///   \par Which parameter is `@move`
///     The callee is the promoted decl (CallTyping wrote it) or a
///     fn-pointer type. Arguments map positionally, skipping a bound
///     receiver, by name for named arguments; a pack tail is by value.
///
///   Phase: CHECK, after ClassLifecycle, which it reads.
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
ffi "c++" import "vector"

import AST::Node::Base::{
    AstPattern,
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Patterns::{
    BindingPattern,
    ConstructorPattern,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Location::SourceLocation::SourceLocation
import Optimize::LocalDisposition::LocalEnds
import Sema::Check::Move::Binders
import Sema::Check::Move::Bodies
import Sema::Check::Move::Calls
import Sema::Check::Move::Closures
import Sema::Check::Move::Exprs
import Sema::Check::Move::Frames::{
    CallMarks,
    LoopFrame,
    TryFrame,
}
import Sema::Check::Move::Inits
import Sema::Check::Move::Literals
import Sema::Check::Move::Marks
import Sema::Check::Move::Operands
import Sema::Check::Move::Patterns
import Sema::Check::Move::Pending
import Sema::Check::Move::State::{
    CondLink,
    MoveState,
    MovedPart,
}
import Sema::Check::Move::Stmts
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Token::Token::Token

pub class MoveCheck derives RecursiveASTVisitor<MoveCheck> {
    pub var  sc:     *SemaContext
    prot var _tu:    TypeUtil
    prot var _synth: LowerSynth
    prot var _st:    MoveState
    prot var _loops: [LoopFrame]
    /// Pending finally bodies per open block, innermost block last (file
    /// header, Flow). Per body: saved and cleared across a nested function
    /// or closure like _st is.
    prot var _blocks: [[*Statements::FinallyStmt]]
    /// The `try` bodies open in this body, innermost last; per body like
    /// _blocks.
    prot var _tries: [TryFrame]
    /// Parallel to _blocks: the locals each open block has declared so far,
    /// whose scope an exit of the block leaves (_exit_check). Per body.
    prot var _block_locals: [[*Decl]]
    /// The body's locals and what ends them (Optimize/LocalDisposition.k).
    /// Per body; settled when its walk ends (_settle_locals).
    prot var _ends: LocalEnds
    /// The DeclStmt being dispatched is a C-style `for`'s init.
    prot var _for_init: bool = false
    /// The blocks being walked, innermost last, across bodies: the one a
    /// DeclStmt stands in is the scope of the local it declares
    /// (_delays_init).
    prot var _open: [*Statements::CompoundStmt]
    /// Function and closure bodies being walked (_enter_body). 0 at file
    /// scope, whose statements have no body to settle their locals'
    /// storage (_settle_locals).
    prot var _bodies: usize = 0
    /// Finally bodies being walked: a panic met inside one does not walk
    /// the pending bodies again, its own among them.
    prot var _fin_depth: usize = 0
    /// The local a `return` being left returns by a disarmed move
    /// (_return_value), null outside one: at that return's exits the
    /// local is moved, though no mark says so.
    prot var _returning: *Decl? = null
    /// Why no local of the body being walked may have a move disarmed
    /// ("" when they may): a constructor (CtorInitLowering may carry a local
    /// across its split as a slot), an `eval` or constexpr function (the
    /// union storage's destructor is not constexpr). A closure keeps its
    /// enclosing function's.
    prot var _body_refusal: string = ""
    /// Operands being walked that C++ never evaluates (`typeof e`): a move
    /// there is not made, so none of the local's moves may disarm.
    prot var _uneval: usize = 0
    /// Points met so far, in the body being walked (saved and restored
    /// around a nested one, _enter_body), where the walk leaves the
    /// expression it is in: a
    /// panic that leaves a call, a `return`, `break` or `continue`. A call
    /// whose arguments met one may be left between an argument and the
    /// call itself, so none of them hands its storage over
    /// (SemaContext::hand_sites).
    prot var _leaves: usize = 0
    /// LocalEnds::clock where the outermost operand list being walked
    /// began (an initializer's fields, the operands of a `@create`
    /// construction, a call's arguments); usize::MAX outside one. A
    /// lowering or C++ may run one operand of such a list ahead of a move
    /// written before it, so a whole assignment met in the list to a
    /// local moved since then may run on a live object: that local keeps
    /// its destructor (dispatch_expr), and the assignment its value.
    prot var _list_mark: usize = usize::MAX
    /// No call of the body being walked hands storage to its callee
    /// (SemaContext::hand_sites): its frame can be destroyed at a point the
    /// walk has no exit for (an `async` function, suspended at an `await`),
    /// a C++ exception can leave it where the walk does not see, or its
    /// temporaries must be constexpr (`eval`). A closure keeps its
    /// enclosing function's.
    prot var _no_hand: bool = false
    /// The call whose argument _pass is binding and its callee, for the
    /// parameter's type as that call instantiates it (_pass_dest); null
    /// for an operator's operands.
    prot var _pass_call: *Expressions::CallExpr? = null
    prot var _pass_fn:   *FunctionDecl?          = null
    /// The arguments recorded so far that may hand their storage over
    /// (SemaContext::hand_sites) and name a whole local or parameter, with
    /// that binding: an assignment that builds the binding again from the
    /// call's result takes the hand back (_unhand).
    prot var _hand_log_e: [*Expr]
    prot var _hand_log_d: [*Decl]
    /// Arguments whose C++ evaluation order is not the walk's (a call with
    /// a named argument, which C++ evaluates in parameter order) or that run
    /// on some paths only (the arguments of a `?.` call): a real transfer
    /// there is not added to MoveState::disarmed.
    prot var _no_must: usize = 0
    /// Whole assignments met in this run: the first visit clears what an
    /// earlier check wrote (AssignOperatorExpr::remake).
    prot var _remake_seen: llvm::DenseSet<u64>
    /// The body being walked is marked `panic`: a panic that no enclosing
    /// `try` stops leaves it. False at file scope.
    prot var _body_panics: bool = false
    /// The call being dispatched is a condition (_cond): it leaves its
    /// marks in `_split` for the branches instead of applying them, and
    /// sets `_split_done`.
    prot var _split_req:  bool      = false
    prot var _split_done: bool      = false
    prot var _split:      CallMarks
    /// The call that initialises the local being declared, when a test of
    /// the local can split its marks (_link_target); `_link` is what it
    /// marked, filled by _call once `_link_got` is that call.
    prot var _link_call: *Expressions::CallExpr? = null
    /// The variable whose initializer is being walked: a literal that is
    /// that whole initializer fills it (TypeUtil::literal_fills).
    prot var _init_owner: *VariableDecl? = null
    /// The tuple literal that is the scrutinee of the match being walked.
    prot var _unbuilt_tuple: *Expr? = null
    /// The scrutinee of the match whose case patterns are being walked:
    /// each binder they declare inside a constructor pattern
    /// (`.Found(var v)`, `_ctor_depth`) is recorded against it.
    prot var _pattern_scrut: *Expr? = null
    prot var _ctor_depth:    usize  = 0
    /// A match expression whose value is discarded (an expression
    /// statement): it yields nothing, so no arm transfers its value.
    prot var _discarded_match: *Expr? = null
    /// Every payload binder seen, to its match's scrutinee (both as u64),
    /// and every match binder seen.
    prot var _binder_scrut:  llvm::DenseMap<u64, u64>
    prot var _match_binders: llvm::DenseSet<u64>
    /// The borrowing binders an arm moves out of a match that owns its
    /// scrutinee (_take_payload). They take the payload by move: written
    /// to the binders once every body is walked (run).
    prot var _taken:    [*VariableDecl]
    prot var _link_got: *Expressions::CallExpr? = null
    prot var _link:     CondLink
    /// The expression body of the function being walked, until
    /// dispatch_expr meets it and walks it as the body's return (_return).
    prot var _ret_expr: *Expr? = null
    /// The label of the LabeledStmt being entered, for the loop it wraps
    /// to take onto its frame (_loop); cleared there.
    /// The assignment whose right-hand side is the transfer being checked
    /// (_uncopyable_place leaves one ClassLifecycle refuses to its SC071E).
    prot var _assigning: *Expressions::AssignOperatorExpr? = null
    /// The arguments being passed are those of `cxx::std::move` /
    /// `cxx::std::forward`: an explicit hand-off, which may move out of any
    /// place it names (_unowned_move).
    prot var _handoff: bool = false
    /// The variable a transfer initializes (traverse_variable_decl), for the
    /// borrow fix-it of _unowned_move.
    prot var _init_var: *VariableDecl? = null
    /// Where an implicit copy through a deprecated constructor was reported
    /// (_deprecated_copy): one warning a place, however many checks see it.
    prot var _copy_warned: [SourceLocation]
    /// The function whose body is being walked; null in a closure body and
    /// at file scope. `_caps` is the by-pointer captures of the closure
    /// being walked. `_out` is what the exits met so far leave moved-from
    /// in storage the body does not own (_exit).
    prot var _fn:   *FunctionDecl? = null
    prot var _caps: [*Decl]
    prot var _out:  [MovedPart]
    /// Returns of the body met so far, and at how many each `_out` entry
    /// was moved-from (MoveOut::always).
    prot var _exits:    usize   = 0
    prot var _out_hits: [usize]
    /// Parallel to `_out`: the outcomes of the exits it was moved-from at
    /// (MoveOut::when).
    prot var _out_when: [u8]
    /// Parallel to `_out`: the types of the panics it was moved-from at,
    /// and whether one of them was not known statically (MoveOut::pcount).
    prot var _out_pty:  [[*Type]]
    prot var _out_pany: [u8]
    /// The bindings of bare catch arms met: `panic e` of one rethrows a
    /// panic whose type is not known statically.
    prot var _bare_binds: llvm::DenseSet<u64>
    /// Functions whose walk has started. A call into one of this TU's not
    /// yet walked walks it first (_walk_callee), so what it leaves
    /// moved-from is known at the call; `_depth` bounds that nesting.
    prot var _walked:            llvm::DenseSet<u64>
    prot var _depth:             usize               = 0
    prot var _pending_has_label: bool                = false
    prot var _pending_label:     Token
    pub var  n_moves:            usize               = 0
    pub var  n_errored:          usize               = 0
    /// Every non-pack PendingMove site seen, in order, and the ones a later
    /// read demoted. What is left once every body is walked moves (run).
    prot var _tentative:      [*Expr]
    prot var _demoted:        llvm::DenseSet<u64>
    prot var _tentative_decl: [*Decl] ///< parallel to _tentative: the binding moved from.
    /// Every forwarding-pack expansion seen, and its pack.
    prot var _pack_sites: [*Expr]
    prot var _pack_decl:  [*Decl]
    /// Bindings whose address is taken somewhere (`&x`, `&x.f`, `&x[i]`, a
    /// pointer capture, a C++ `T&` / `@inout` argument). A pending move out
    /// of one stays a copy whatever the order: a pointer taken before the
    /// transfer and read after it is no read of the BINDING, so the
    /// last-use test cannot see it. Decided at the end of run, over the
    /// whole body.
    prot var _addr: llvm::DenseSet<u64>
    /// Parallel: a local of MoveState::move_fns and the closure it was
    /// last seen to take (the note's capture).
    prot var _mfn_d: [*Decl]
    prot var _mfn_c: [*Expressions::ClosureExpr]
    /// Parallel: a by-value `fn` parameter of a walked function and the
    /// first copy of it in that body. A closure with a MOVE capture passed
    /// to it traps there, which only the call site can see.
    prot var _pcopy_p: [*ParamDecl]
    prot var _pcopy_e: [*Expr]
    /// `for a in xs`: the binding (a) and what it iterates (xs), so an
    /// address of an element makes the iterated binding aliased too.
    prot var _for_bind: [*Decl]
    prot var _for_over: [*Decl?]
    /// The current function body's demoted pending moves, one per binding:
    /// the transfer, the read that followed it, and the binding. Written to
    /// the function (FunctionDecl::move_reuse_site) when its walk ends, for
    /// each instance to judge: the pattern does not know whether the value
    /// can be copied, an instance does.
    prot var _reuse_site: [*Expr]
    prot var _reuse_read: [*Expr]
    prot var _reuse_decl: [*Decl?]
    /// The current body's plain binders whose mode each instance decides
    /// (VariableDecl::borrow_inst): their writes are recorded on the
    /// function when its walk ends (FunctionDecl::binder_write_site).
    prot var _inst_binders: [*Decl]
    /// The derived `a + b` whose left operand moves into the result if
    /// nothing reads it again (_derived_operand), and for each demoted one
    /// the read that followed it (site -> read, as u64).
    prot var _derived_sites: [*Expressions::BinaryOperatorExpr]
    prot var _derived_read:  llvm::DenseMap<u64, u64>

    fn MoveCheck(self, sc: *SemaContext) {
        self.sc     = sc
        self._tu    = TypeUtil(sc)
        self._synth = LowerSynth(sc)
    }

    /// PRE: TypesResolved (ExprTyper has run in this stage: callees promoted,
    /// arguments typed).
    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        // Keyed by node address and written afresh by this walk: a second
        // check of the same tree must not read the last one's.
        self.sc->real_moves.clear()
        self.sc->disarm_sites.clear()
        self.sc->hand_sites.clear()
        self.sc->kept_move_sites.clear()
        self._hand_log_e = []
        self._hand_log_d = []
        var *items = &unwrap!(tu->program)->items
        for var i: usize = 0; i < items->size(); ++i {
            if self.stop {
                break
            }

            var item = *items->get(i)
            match item.get_kind() {
                case TopLevelKind::Decl {
                    self.dyn()->dispatch_decl(item.as_decl())
                } case TopLevelKind::Stmt {
                    self.dyn()->dispatch_stmt(item.as_stmt())
                } case TopLevelKind::Expr {
                    self.dispatch_expr(item.as_expr())
                }
            }
        }

        // Decided only now: a loop's second pass, or a read in a later
        // branch, can still demote a site recorded early, and an address
        // taken anywhere in the body demotes every pending move out of it.
        // _settle_addr first: pending, hands and derived read _addr.
        self._settle_addr()
        self._settle_pending()
        self._settle_hands()
        self._settle_derived()
        self._settle_taken()
    }

    /// RecursiveASTVisitor's own traverse_function_decl. The parts of
    /// MoveCheck reach the base's prot members through these: an `extend
    /// MoveCheck` is no class that derives from RecursiveASTVisitor.
    prot fn _base_traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return RecursiveASTVisitor<MoveCheck>::traverse_function_decl(self, n)
    }

    prot fn _base_traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        return RecursiveASTVisitor<MoveCheck>::traverse_variable_decl(self, n)
    }

    prot fn _base_traverse_destructuring_decl_stmt(self,
                                                   n: *Statements::DestructuringDeclStmt) -> *Statements::DestructuringDeclStmt {
        return RecursiveASTVisitor<MoveCheck>::traverse_destructuring_decl_stmt(
            self,
            n,
        )
    }

    prot fn _base_traverse_constructor_pattern(self,
                                               n: *ConstructorPattern) -> *ConstructorPattern {
        return RecursiveASTVisitor<MoveCheck>::traverse_constructor_pattern(
            self,
            n,
        )
    }

    prot fn _base_traverse_binding_pattern(self, n: *BindingPattern) -> *BindingPattern {
        return RecursiveASTVisitor<MoveCheck>::traverse_binding_pattern(self, n)
    }

    prot fn _base_traverse_yield_stmt(self, n: *Statements::YieldStmt) -> *Statements::YieldStmt {
        return RecursiveASTVisitor<MoveCheck>::traverse_yield_stmt(self, n)
    }

    /// The CRTP calls of the base's prot members, for the parts as above.
    prot fn _traverse_block(self, b: *Statements::CompoundStmt) -> *Statements::CompoundStmt {
        return self.dyn()->traverse_block(b)
    }

    prot fn _walkup_closure_expr(self, n: *Expressions::ClosureExpr) -> bool {
        return self.dyn()->walkup_closure_expr(n)
    }

    prot fn _dispatch_pattern(self, p: *AstPattern?) -> *AstPattern? {
        return self.dyn()->dispatch_pattern(p)
    }

    /// # bodies

    /// Bodies.k, _walk_function.
    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return self._walk_function(n)
    }

    /// Closures.k, _walk_closure.
    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return self._walk_closure(n)
    }

    /// Inits.k, _walk_variable.
    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        return self._walk_variable(n)
    }

    /// Patterns.k, _walk_destructuring.
    fn traverse_destructuring_decl_stmt(self,
                                        n: *Statements::DestructuringDeclStmt) -> *Statements::DestructuringDeclStmt {
        return self._walk_destructuring(n)
    }

    /// Patterns.k, _walk_constructor_pattern.
    fn traverse_constructor_pattern(self, n: *ConstructorPattern) -> *ConstructorPattern {
        return self._walk_constructor_pattern(n)
    }

    /// Patterns.k, _walk_binding_pattern.
    fn traverse_binding_pattern(self, n: *BindingPattern) -> *BindingPattern {
        return self._walk_binding_pattern(n)
    }

    /// Inits.k, _walk_named_init.
    fn traverse_named_initializer_expr(self,
                                       n: *Expressions::NamedInitializerExpr) -> *Expressions::NamedInitializerExpr {
        return self._walk_named_init(n)
    }

    /// Inits.k, _walk_anon_init.
    fn traverse_anon_initializer_expr(self,
                                      n: *Expressions::AnonInitializerExpr) -> *Expressions::AnonInitializerExpr {
        return self._walk_anon_init(n)
    }

    /// Inits.k, _walk_cxx_new.
    fn traverse_cxx_new_expr(self, n: *Expressions::CxxNewExpr) -> *Expressions::CxxNewExpr {
        return self._walk_cxx_new(n)
    }

    /// # expressions

    /// Exprs.k, _walk_expr.
    fn dispatch_expr(self, en: *Expr?) -> *Expr? {
        return self._walk_expr(en)
    }

    prot var _arm_entry: [MoveState] ///< stack: entry state per open arm set.
    prot var _arm_acc:   [MoveState] ///< stack: accumulated exit per open arm set.
    prot var _arm_any:   [u8]

    /// # statements

    /// Stmts.k, _walk_stmt.
    fn dispatch_stmt(self, sn: *Stmt?) -> *Stmt? {
        return self._walk_stmt(sn)
    }

    /// # closures with a MOVE capture
    ///
    /// A closure that captures a MOVE value by copy holds it by move, and a
    /// copy of the `fn` value holding it traps at run time: the type
    /// `fn() -> T` is COPY and cannot say the value is not. A copy this walk
    /// can see is SC182E with the `std::move(...)` fix-it; one it cannot (a
    /// value from a field, a call, another TU) still traps.

    /// Binders.k, _walk_yield.
    fn traverse_yield_stmt(self, n: *Statements::YieldStmt) -> *Statements::YieldStmt {
        return self._walk_yield(n)
    }

    /// # literals

    /// Literals.k, _walk_list_literal.
    fn traverse_list_literal_expr(self,
                                  n: *Expressions::ListLiteralExpr) -> *Expressions::ListLiteralExpr {
        return self._walk_list_literal(n)
    }

    /// Literals.k, _walk_tuple_literal.
    fn traverse_tuple_literal_expr(self,
                                   n: *Expressions::TupleLiteralExpr) -> *Expressions::TupleLiteralExpr {
        return self._walk_tuple_literal(n)
    }

    /// Literals.k, _walk_set_literal.
    fn traverse_set_literal_expr(self,
                                 n: *Expressions::SetLiteralExpr) -> *Expressions::SetLiteralExpr {
        return self._walk_set_literal(n)
    }

    /// Literals.k, _walk_map_literal.
    fn traverse_map_literal_expr(self,
                                 n: *Expressions::MapLiteralExpr) -> *Expressions::MapLiteralExpr {
        return self._walk_map_literal(n)
    }
}
