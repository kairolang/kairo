/// --- The Kairo Project --------------------- Sema/Check/Move/Frames.k --- ///
///
///   The frames MoveCheck keeps while it walks one body: an enclosing loop
///   (LoopFrame) and `try` (TryFrame), the marks a call's callee leaves
///   (CallMarks), a condition's two states (CondStates), and what one body's
///   walk carries that a nested body starts without (BodyFlow).
///
///   \par Boundary
///     Value types only. Flow.k pushes and pops loops, Panics.k tries, Conds.k
///     and Callees.k build CallMarks, Bodies.k saves and restores BodyFlow.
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
    Decl,
    Type,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions
import AST::Node::Statements
import Optimize::LocalDisposition::LocalEnds
import Sema::Check::Move::State::{
    MoveState,
    MovedPart,
    copy_parts,
    copy_states,
}
import Token::Token::Token

/// One enclosing loop: the states at each `break` / `continue` inside it.
pub class LoopFrame {
    pub var breaks:    [MoveState]
    pub var continues: [MoveState]
    /// The join of the condition's false state at each evaluation: where
    /// the loop is left by its condition.
    pub var done:        MoveState
    pub var block_depth: usize     = 0 ///< _blocks.size() when the loop was entered; its body's block sits at this index.
    pub var has_label:   bool      = false ///< written `label: loop`; a labeled break/continue finds its frame by it.
    pub var label:       Token
    fn LoopFrame(self) { }

    fn copy(const self) -> LoopFrame {
        var r = LoopFrame()
        r.breaks      = copy_states(self.breaks)
        r.continues   = copy_states(self.continues)
        r.done        = self.done.copy()
        r.block_depth = self.block_depth
        r.has_label   = self.has_label
        r.label       = self.label
        return r
    }
}

/// One enclosing `try` body: the state at each point inside it where a
/// panic can leave it for its catch arms.
pub class TryFrame {
    pub var panics: [MoveState]
    /// Parallel to `panics`: the type of the panic that brought each state,
    /// null when it is not known statically.
    pub var panic_ty:    [*Type?]
    pub var block_depth: usize    = 0 ///< _blocks.size() when the `try` was entered.
    /// A bare `catch` arm catches whatever reaches it: no panic passes the
    /// `try` to an enclosing one or out of the body.
    pub var catch_all: bool = false
    /// Per arm, in order: it takes a panic of any type (`arm_any`: a bare
    /// arm, or a filter that is unresolved, names a type parameter or is a
    /// C++ type), or only one of its filter's type (`arm_ty`, a set of one,
    /// as PanicWalk keeps an arm's type).
    pub var arm_any: [u8]
    pub var arm_ty:  [[*Type]]
    /// The typed arms' types: a panic of one of them stops here.
    pub var types: [*Type]
    /// A C++ exception arm: a C++ call in the body can leave every block
    /// inside it at a point the walk does not see.
    pub var cxx_arm: bool = false
    fn TryFrame(self) { }

    fn copy(const self) -> TryFrame {
        var r = TryFrame()
        r.panics      = copy_states(self.panics)
        r.panic_ty    = self.panic_ty.copy()
        r.block_depth = self.block_depth
        r.catch_all   = self.catch_all
        r.arm_any     = self.arm_any.copy()
        r.arm_ty      = self.arm_ty.copy()
        r.types       = self.types.copy()
        r.cxx_arm     = self.cxx_arm
        return r
    }
}

/// The parts a call's callee leaves moved-from in the caller's storage,
/// each with the outcomes on which it does (MoveOut::when). Applied by the
/// context the call is in (MoveCheck::_apply): the condition of an `if` or
/// a loop marks each branch with the outcomes that reach it.
pub struct CallMarks {
    pub var parts: [MovedPart]
    pub var when:  [u8]
    /// Parallel: the panic types on which a part with MOVE_ON_PANIC is
    /// moved-from (MoveOut::pcount); empty for a panic of any type.
    pub var ptys: [[*Type]]
}

extend CallMarks {
    fn copy(const self) -> CallMarks {
        var r = CallMarks{}
        r.parts = copy_parts(self.parts)
        r.when  = self.when.copy()
        r.ptys  = self.ptys.copy()
        return r
    }
}

/// A condition's state when it is true and when it is false
/// (MoveCheck::_cond).
pub struct CondStates {
    pub var t: MoveState
    pub var f: MoveState
    /// A call's outcome split the two: they differ by what its record
    /// leaves on each outcome. False when they are the same state, or
    /// differ only by an operand of `&&` / `||` run on one path.
    pub var split: bool = false
}

/// What one body's walk carries and a nested body (a function, a closure)
/// starts without: saved and restored as one value (MoveCheck::_enter_body /
/// _leave_body), so neither walker can restore part of it.
pub struct BodyFlow {
    pub var st:        MoveState
    pub var loops:     [LoopFrame]
    pub var blocks:    [[*Statements::FinallyStmt]]
    pub var tries:     [TryFrame]
    pub var locals:    [[*Decl]]
    pub var block_ids: [u64]
    pub var ends:      LocalEnds
    pub var leaves:    usize                        = 0
    pub var list_mark: usize                        = usize::MAX
    /// The body's owner and its exit records (MoveCheck::_fn, _closure,
    /// _caps, _out and its parallel rows, _exits, _body_panics,
    /// _body_refusal).
    pub var owner_fn: *FunctionDecl?             = null
    pub var closure:  *Expressions::ClosureExpr? = null
    pub var caps:     [*Decl]
    pub var out:      [MovedPart]
    pub var out_hits: [usize]
    pub var out_when: [u8]
    pub var out_pty:  [[*Type]]
    pub var out_pany: [u8]
    pub var exits:    usize                      = 0
    pub var panics:   bool                       = false
    pub var refusal:  string
}
