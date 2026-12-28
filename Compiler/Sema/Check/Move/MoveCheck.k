/// --- The Kairo Project ------------------ Sema/Check/Move/MoveCheck.k --- ///
///
/// Moves: the type must be movable, and a moved-from binding may
/// not be read again until it is reassigned.
///
///   \detail
///     MoveCheck decides every move (SemaContext::move_sites, for
///     CopyMoveLowering), the pending moves of generic values and
///     forwarding packs, use after move, the copies a type cannot make,
///     what a function leaves moved-from in storage it does not own
///     (FunctionDecl::move_out), `x.finally()` and delayed initialization,
///     and the sites a local's destructor mode is decided from (LocalEnds).
///     Each rule is stated in the header of the part that enforces it.
///
///   \par The walk
///     The walk is the RAV's, with dispatch_expr / dispatch_stmt overridden
///     for the constructs that fork or end a path: if/match/try (stmt and
///     expr forms), `&&`/`||`, loops, return/break/continue/panic, and a
///     call typed `!` (`-> !`, `__builtin_trap()`, an imported
///     `[[noreturn]]`). Other hooks take function bodies, closures,
///     variables, initializers, literals, patterns and `yield`. Everything
///     else falls through to the base traversal, whose children route back
///     here. A path that has returned is `dead` and contributes nothing to
///     a join. Each hook stays in this class and forwards to its part's
///     `_walk_*`: an `extend MoveCheck` member is never the override the
///     base calls. The parts call the base's own traversal through the
///     methods under "The base traversal" here, since an extension is no
///     class that derives from RecursiveASTVisitor and its prot members are
///     out of reach there.
///
///   \par Where its parts are
///     This file holds the class: its fields, grouped by the part that
///     owns them, construction, `run`, the hooks and the base traversal.
///     The rest are `extend MoveCheck` blocks, one file per phase or
///     concern, reaching the fields as `prot` (Sema/module.k makes Sema/
///     one module); a helper only its own part calls stays `priv` there.
///     Each part's header says what it owns, what it writes and who calls
///     it.
///       State.k        MoveState and its join, moved parts, pending moves
///       Frames.k       loop, try and body frames, call marks
///       Places.k       the storage an expression names (MovePlace)
///       Bodies.k       function bodies: entry, parameters, their locals
///       Exits.k        leaving a body, and what it leaves moved-from
///       Returns.k      `return` and an expression body
///       Stmts.k        the statement walk
///       Flow.k         arms, `if` values, loops, finally bodies at exits
///       Exprs.k        the expression walk
///       Assign.k       assignments and stores
///       Conds.k        conditions and a call's outcomes (CondLink)
///       Panics.k       panic paths and `try`
///       Calls.k        one call: order, borrows, hand-offs
///       Args.k         one argument and its parameter
///       Callees.k      what a callee leaves moved-from; C++ bodies
///       Inits.k        variables, initializers, `@create`
///       Transfers.k    what moves, and out of what it may not
///       Marks.k        moved-from marks and taken addresses
///       Pending.k      moves decided once every body is walked
///       Reads.k        use after move
///       Copies.k       copies a type cannot make
///       Report.k       note text, explicit-copy fix-its, deprecated copies
///       Binders.k      copies of `yield` values and `for` binders
///       Operands.k     derived `op +` and `??` operands
///       Literals.k     container and tuple literals
///       Lifecycle.k    finally(), delayed initialization, remakes
///       Disarm.k       the sites the LocalEnds providers count
///       Closures.k     closures, captures, move-only `fn` values
///       Patterns.k     patterns, match arms and binders
///       Scans.k        the small visitors
///
///   \par Order
///     run walks the TU's items. For one function Bodies.k enters the
///     body, Stmts.k and Exprs.k walk it, and every exit goes through
///     Exits.k. A transfer goes through Transfers.k, which asks Copies.k
///     and Pending.k, then Marks.k, which feeds Disarm.k. Once every body
///     is walked, run settles what waited on the whole walk, in a fixed
///     order: addresses (Marks.k) first, since pending moves, hand sites
///     and derived operands read them.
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
    FieldDecl,
    FunctionDecl,
    ParamDecl,
    VariableDecl,
}
import AST::Node::Expressions
import AST::Node::Patterns::{
    BindingPattern,
    ConstructorPattern,
    TupleDestructurePattern,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements
import AST::Node::Types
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
    PlacedBinder,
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
    /// ## Shared by every part

    pub var  sc:     *SemaContext
    prot var _tu:    TypeUtil
    prot var _synth: LowerSynth
    /// The state of the path being walked (State.k).
    prot var _st:       MoveState
    pub var  n_moves:   usize     = 0
    pub var  n_errored: usize     = 0

    /// ## Bodies.k: per body, saved and restored around a nested one

    /// The function whose body is being walked; null in a closure body and
    /// at file scope.
    prot var _fn: *FunctionDecl? = null
    /// The closure whose body is being walked; null in a function body and
    /// at file scope. Its parameters and locals are the body's own
    /// (_returned_local); a capture is the enclosing body's.
    prot var _closure: *Expressions::ClosureExpr? = null
    /// Function and closure bodies being walked (_enter_body). 0 at file
    /// scope, whose statements have no body to settle their locals'
    /// storage (_settle_locals).
    prot var _bodies: usize = 0
    /// Why no local of the body being walked may have a move disarmed
    /// ("" when they may): a constructor (CtorInitLowering may carry a local
    /// across its split as a slot), an `eval` or constexpr function (the
    /// union storage's destructor is not constexpr). A closure keeps its
    /// enclosing function's.
    prot var _body_refusal: string = ""
    /// The body being walked is marked `panic`: a panic that no enclosing
    /// `try` stops leaves it. False at file scope.
    prot var _body_panics: bool = false
    /// The expression body of the function being walked, until
    /// dispatch_expr meets it and walks it as the body's return (_return).
    prot var _ret_expr: *Expr? = null
    /// The current body's plain binders whose mode each instance decides
    /// (VariableDecl::borrow_inst): their writes are recorded on the
    /// function when its walk ends (FunctionDecl::binder_write_site).
    prot var _inst_binders: [*Decl]

    /// ## Exits.k and Returns.k

    /// What the exits met so far leave moved-from in storage the body does
    /// not own (_exit).
    prot var _out: [MovedPart]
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
    /// The local a `return` being left returns by a disarmed move
    /// (_return_value), null outside one: at that return's exits the
    /// local is moved, though no mark says so.
    prot var _returning: *Decl? = null

    /// ## Stmts.k and Flow.k: blocks, loops, arms

    prot var _loops: [LoopFrame]
    /// Every local declared so far, in walk order: what a loop pass adds
    /// here is its body's, forgotten again at each declaration (_loop).
    prot var _declared: [*Decl]
    /// Pending finally bodies per open block, innermost block last (Flow.k,
    /// Finally bodies). Per body: saved and cleared across a nested function
    /// or closure like _st is.
    prot var _blocks: [[*Statements::FinallyStmt]]
    /// Parallel to _blocks: the locals each open block has declared so far,
    /// whose scope an exit of the block leaves (_exit_check), less those an
    /// exit has seen that the state did not name. Per body.
    prot var _block_locals: [[*Decl]]
    /// Parallel to _blocks: a number no other block of the walk has, a loop
    /// body's next pass included.
    prot var _block_ids:     [u64]
    prot var _next_block_id: u64   = 0
    /// The number of the block that declared each local so far.
    prot var _local_block: llvm::DenseMap<u64, u64>
    /// The blocks being walked, innermost last, across bodies: the one a
    /// DeclStmt stands in is the scope of the local it declares
    /// (_delays_init).
    prot var _open: [*Statements::CompoundStmt]
    /// The DeclStmt being dispatched is a C-style `for`'s init.
    prot var _for_init: bool = false
    /// Finally bodies being walked: a panic met inside one does not walk
    /// the pending bodies again, its own among them.
    prot var _fin_depth: usize = 0
    /// The pending finally bodies a walk from a clear state (MoveState::
    /// is_clear) went through and left clear, meeting no move, exit or
    /// error: a later exit in that state would only repeat it
    /// (_run_block_finallys). Taken out when the `finally` is recorded
    /// again, since a loop's next pass declares what the body reads anew.
    prot var _fin_clear: llvm::DenseSet<u64>
    /// The label of the LabeledStmt being entered, for the loop it wraps
    /// to take onto its frame (_loop); cleared there.
    prot var _pending_has_label: bool  = false
    prot var _pending_label:     Token
    /// A match or statement expression whose value is discarded (an
    /// expression statement): it yields nothing, so no arm and no last
    /// expression transfers its value.
    prot var _discarded: *Expr? = null
    /// The last expression of the statement expression being walked, whose
    /// value the block yields: transferred once the walk reaches it
    /// (_walk_expr).
    prot var _se_tail: *Expr? = null
    /// `for a in xs`: the binding (a) and what it iterates (xs), so an
    /// address of an element makes the iterated binding aliased too.
    prot var _for_bind:  [*Decl]
    prot var _for_over:  [*Decl?]
    prot var _arm_entry: [MoveState] ///< stack: entry state per open arm set.
    prot var _arm_acc:   [MoveState] ///< stack: accumulated exit per open arm set.
    prot var _arm_any:   [u8]

    /// ## Exprs.k

    /// Operands being walked that C++ never evaluates (`typeof e`): a move
    /// there is not made, so none of the local's moves may disarm.
    prot var _uneval: usize = 0

    /// Inside the operand of a `typeof e` type: a call there is compiled as
    /// a declaration only, so no C++ body copies its argument (Callees.k).
    prot var _in_typeof: bool = false
    /// The tuple literal that is the scrutinee of the match being walked.
    prot var _unbuilt_tuple: *Expr? = null
    /// The operand its parent reads only in place, set just before the
    /// parent walks it: the receiver of a `const self` method, an argument
    /// to a `const` parameter, the base of a field read, a `string` hole of
    /// an f-string. A `??` that is this borrows its operands
    /// (_coalesce_borrows).
    prot var _in_place: *Expr? = null
    /// The left operand of the `??` being walked when that `??` borrows
    /// (_coalesce_borrows): a `?.` chain there reads its field in place, so
    /// _safe_access_copy has no copy to refuse. Unlike _in_place, a `const`
    /// argument or a receiver never sets it: those take the chain's value.
    prot var _borrowed_lhs: *Expr? = null

    /// ## Assign.k

    /// The assignment whose right-hand side is the transfer being checked
    /// (_uncopyable_place leaves one ClassLifecycle refuses to its SC071E).
    prot var _assigning: *Expressions::AssignOperatorExpr? = null
    /// Whole assignments met in this run: the first visit clears what an
    /// earlier check wrote (AssignOperatorExpr::remake).
    prot var _remake_seen: llvm::DenseSet<u64>

    /// ## Conds.k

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
    prot var _link_got:  *Expressions::CallExpr? = null
    prot var _link:      CondLink

    /// ## Panics.k

    /// The `try` bodies open in this body, innermost last; per body like
    /// _blocks.
    prot var _tries: [TryFrame]
    /// The bindings of bare catch arms met: `panic e` of one rethrows a
    /// panic whose type is not known statically.
    prot var _bare_binds: llvm::DenseSet<u64>

    /// ## Calls.k and Args.k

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
    /// its destructor (_assign), and the assignment its value.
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
    /// The arguments being passed are those of `cxx::std::move` /
    /// `cxx::std::forward`: an explicit hand-off, which may move out of any
    /// place it names (_unowned_move).
    prot var _handoff: bool = false

    /// The parameter of the user's own function the argument being passed by
    /// value goes into, which could borrow instead; else null. Read by _mark
    /// for the note a later use of the argument gets.
    prot var _into_param: *ParamDecl? = null

    /// ## Callees.k

    /// Functions whose walk has started. A call into one of this TU's not
    /// yet walked walks it first (_walk_callee), so what it leaves
    /// moved-from is known at the call; `_depth` bounds that nesting.
    prot var _walked: llvm::DenseSet<u64>
    prot var _depth:  usize               = 0

    /// ## Inits.k

    /// The variable whose initializer is being walked: a literal that is
    /// that whole initializer fills it (TypeUtil::literal_fills).
    prot var _init_owner: *VariableDecl? = null
    /// The variable a transfer initializes (traverse_variable_decl), for the
    /// borrow fix-it of _unowned_move.
    prot var _init_var: *VariableDecl? = null
    /// Brace initializers and `R()` calls whose unset fields a local's
    /// delayed init follows (_unset_parts): anywhere else such a value is
    /// used whole at once (_unset_whole_use).
    prot var _unset_seen: llvm::DenseSet<u64>

    /// ## Marks.k

    /// Bindings whose address is taken somewhere (`&x`, `&x.f`, `&x[i]`, a
    /// pointer capture, a C++ `T&` / `@inout` argument). A pending move out
    /// of one stays a copy whatever the order: a pointer taken before the
    /// transfer and read after it is no read of the BINDING, so the
    /// last-use test cannot see it. Decided at the end of run, over the
    /// whole body.
    prot var _addr: llvm::DenseSet<u64>

    /// ## Pending.k

    /// Every non-pack PendingMove site seen, in order, and the ones a later
    /// read demoted. What is left once every body is walked moves (run).
    prot var _tentative:      [*Expr]
    prot var _demoted:        llvm::DenseSet<u64>
    prot var _tentative_decl: [*Decl] ///< parallel to _tentative: the binding moved from.
    /// Every forwarding-pack expansion seen, and its pack.
    prot var _pack_sites: [*Expr]
    prot var _pack_decl:  [*Decl]
    /// The current function body's demoted pending moves, one per binding:
    /// the transfer, the read that followed it, and the binding. Written to
    /// the function (FunctionDecl::move_reuse_site) when its walk ends, for
    /// each instance to judge: the pattern does not know whether the value
    /// can be copied, an instance does.
    prot var _reuse_site: [*Expr]
    prot var _reuse_read: [*Expr]
    prot var _reuse_decl: [*Decl?]

    /// ## Report.k

    /// Where an implicit copy through a deprecated constructor was reported
    /// (_deprecated_copy): one warning a place, however many checks see it.
    prot var _copy_warned: [SourceLocation]

    /// ## Operands.k

    /// The derived `a + b` whose left operand moves into the result if
    /// nothing reads it again (_derived_operand), and for each demoted one
    /// the read that followed it (site -> read, as u64).
    prot var _derived_sites: [*Expressions::BinaryOperatorExpr]
    prot var _derived_read:  llvm::DenseMap<u64, u64>

    /// ## Disarm.k

    /// The body's locals and what ends them (Optimize/LocalDisposition.k).
    /// Per body; settled when its walk ends (_settle_locals).
    prot var _ends: LocalEnds

    /// ## Lifecycle.k

    /// Depth of the `eval if` branches the walk is inside: a local of a type
    /// parameter there is built by the instance the branch is taken in, so
    /// it is not judged by the parameter's bounds (_delays_init). Per body.
    prot var _eval_if: usize = 0
    /// The locals _warn_never_set has judged: a loop body is walked twice.
    prot var _never_set: llvm::DenseSet<u64>

    /// ## Closures.k

    /// The by-pointer captures of the closure being walked.
    prot var _caps: [*Decl]
    /// Parallel: a local of MoveState::move_fns and the closure it was
    /// last seen to take (the note's capture).
    prot var _mfn_d: [*Decl]
    prot var _mfn_c: [*Expressions::ClosureExpr]
    /// Parallel: a by-value `fn` parameter of a walked function and the
    /// first copy of it in that body. A closure with a MOVE capture passed
    /// to it traps there, which only the call site can see.
    prot var _pcopy_p: [*ParamDecl]
    prot var _pcopy_e: [*Expr]

    /// ## Patterns.k

    /// The scrutinee of the match whose case patterns are being walked:
    /// each binder they declare inside a constructor pattern
    /// (`.Found(var v)`, `_ctor_depth`) is recorded against it.
    prot var _pattern_scrut: *Expr? = null
    /// What the pattern being walked is matched against: the scrutinee, or an
    /// element of it under a tuple literal.
    prot var _pattern_on: *Expr? = null
    prot var _ctor_depth: usize  = 0
    /// The scrutinee whose case guard is being walked: the guard runs before
    /// the arm is chosen, so it takes no payload out of it.
    prot var _guard_scrut: *Expr? = null
    /// Every payload binder seen, to its match's scrutinee (both as u64),
    /// and every match binder seen.
    prot var _binder_scrut:  llvm::DenseMap<u64, u64>
    prot var _match_binders: llvm::DenseSet<u64>
    /// The part of the scrutinee the record pattern being walked destructures
    /// ("a.b"), and whether a subpattern of it is a further part: a field of
    /// a record is, a payload of a variant is not.
    prot var _part_in:     string = ""
    prot var _part_fields: bool   = true
    /// The binders that name what they matched where it is, and each one's
    /// index in the list.
    prot var _placed:    [PlacedBinder]
    prot var _placed_at: llvm::DenseMap<u64, u64>
    /// The borrowing binders an arm moves out of a match that owns its
    /// scrutinee (_take_payload). They take the payload by move: written
    /// to the binders once every body is walked (run).
    prot var _taken: [*VariableDecl]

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
        self.sc->forward_sites.clear()
        self.sc->forward_takers.clear()
        self.sc->coalesce_borrows.clear()
        self.sc->spec_unset_reads.clear()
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

        // A script's top-level statements are the body of the `main`
        // ScriptLowering writes, walked here outside any body: their
        // locals get modes as a body's do, or a `finally()` in one of
        // their blocks reaches EmitIR on a local with no union storage.
        // Always flagged (may_unwind): this walk is not a body's, so no
        // exit of that `main` is known to be seen.
        self._ends.settle(self.sc, true)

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

    /// # The walk's hooks
    ///
    /// Each forwards to the part that walks its construct (file header).

    /// Bodies.k, _walk_function.
    fn traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return self._walk_function(n)
    }

    /// Closures.k, _walk_closure.
    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        return self._walk_closure(n)
    }

    /// Stmts.k, _walk_stmt.
    fn dispatch_stmt(self, sn: *Stmt?) -> *Stmt? {
        return self._walk_stmt(sn)
    }

    /// Exprs.k, _walk_expr.
    fn dispatch_expr(self, en: *Expr?) -> *Expr? {
        return self._walk_expr(en)
    }

    /// The operand of a written `typeof e` type.
    fn traverse_type_of_type(self, n: *Types::TypeOfType) -> *Types::TypeOfType {
        const outer = self._in_typeof
        self._in_typeof = true
        self._uneval += 1
        var before = self._st.copy()
        self._st.dead_defaults.clear() // only the type is asked for
        RecursiveASTVisitor<MoveCheck>::traverse_type_of_type(self, n)
        // Read but never run, like `typeof e` (Exprs.k): no move in it happens.
        self._st = before
        self._uneval -= 1
        self._in_typeof = outer
        return n
    }

    /// Inits.k, _walk_variable.
    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        return self._walk_variable(n)
    }

    /// Inits.k, _walk_field.
    fn traverse_field_decl(self, n: *FieldDecl) -> *FieldDecl {
        return self._walk_field(n)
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

    /// Patterns.k, _walk_destructuring.
    fn traverse_destructuring_decl_stmt(self,
                                        n: *Statements::DestructuringDeclStmt) -> *Statements::DestructuringDeclStmt {
        return self._walk_destructuring(n)
    }

    /// Patterns.k, _walk_constructor_pattern.
    fn traverse_constructor_pattern(self, n: *ConstructorPattern) -> *ConstructorPattern {
        return self._walk_constructor_pattern(n)
    }

    /// Patterns.k, _walk_tuple_pattern.
    fn traverse_tuple_destructure_pattern(self,
                                          n: *TupleDestructurePattern) -> *TupleDestructurePattern {
        return self._walk_tuple_pattern(n)
    }

    /// Patterns.k, _walk_binding_pattern.
    fn traverse_binding_pattern(self, n: *BindingPattern) -> *BindingPattern {
        return self._walk_binding_pattern(n)
    }

    /// Binders.k, _walk_yield.
    fn traverse_yield_stmt(self, n: *Statements::YieldStmt) -> *Statements::YieldStmt {
        return self._walk_yield(n)
    }

    /// # The base traversal

    /// RecursiveASTVisitor's own traverse_function_decl. The parts of
    /// MoveCheck reach the base's prot members through these: an `extend
    /// MoveCheck` is no class that derives from RecursiveASTVisitor.
    prot fn _base_traverse_function_decl(self, n: *FunctionDecl) -> *FunctionDecl {
        return RecursiveASTVisitor<MoveCheck>::traverse_function_decl(self, n)
    }

    prot fn _base_traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        return RecursiveASTVisitor<MoveCheck>::traverse_variable_decl(self, n)
    }

    prot fn _base_traverse_field_decl(self, n: *FieldDecl) -> *FieldDecl {
        return RecursiveASTVisitor<MoveCheck>::traverse_field_decl(self, n)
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
}
