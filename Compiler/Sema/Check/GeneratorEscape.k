/// --- The Kairo Project ----------------- Sema/Check/GeneratorEscape.k --- ///
///
/// A generator kept past the life of what it borrows.
///
///   \detail
///     A generator's suspended body keeps references to `self` and to its
///     `@inout` arguments after the call that made it returns
///     (functions-generators.mdx, Generator lifetimes). A `for` over the
///     call keeps them alive for the loop; a generator value kept longer
///     reads them after they are destroyed. This pass reports one that
///     visibly is:
///
///       over a temporary (`make().gen()`, `L().gen()`), and it initializes
///         a variable, is assigned, or is returned: the temporary dies at
///         the end of its statement;
///       over a local or a by-value parameter, and it is returned, stored
///         to a static, stored through a parameter, or stored to a variable
///         declared outside the local's block.
///
///     "Over" is direct only: the call of a generator, a local holding one
///     (initialized or assigned from such a call or from another such
///     local), or the call of a generator handed such a value as a plain
///     argument, which its frame then owns. Otherwise a generator handed
///     into a call is not followed, nor one that a function which is not
///     itself a generator returns, nor anything a closure does. A pointer
///     ends the walk: a generator over `p->x` or `(*p).x` borrows a pointee
///     whose life is not known here, and so does one over a `const` or
///     reference parameter of the walked function.
///
///   Phase: CHECK (after ExprTyper: reads resolved callees, `is_generator`
///          and `arg_map`; before every lowering, so it sees only what the
///          user wrote)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::ExprFacts::{
    callee_decl,
    is_temporary,
}
import AST::Node::Base::{
    Decl,
    Expr,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    FunctionDecl,
    ParamDecl,
    StorageClass,
    VariableDecl,
}
import AST::Node::Expressions::{
    AssignOperatorExpr,
    CallExpr,
    ClosureExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    ReturnStmt,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::{
    RecursiveASTVisitor,
    named_call_arg_value,
}
import Diagnostic::Registry::DiagID
import Sema::Check::ScopePlace::{
    BlockLocal,
    PlaceHome,
    PlaceRules,
    address_operand,
    end_block_locals,
    local_index,
    place_home,
    place_root_decl,
    store_outlives,
}
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeUtil::TypeUtil
import Token::TokenKind::TokenKind

/// What a generator value borrows that dies first: a temporary (`temp`),
/// or else what dies with the block at depth `origin`; nothing when
/// neither. `at` is the borrowed expression, where the note goes.
struct GenBorrow {
    pub var temp:   bool   = false
    pub var origin: u32    = 0
    pub var at:     *Expr? = null
}

pub class GeneratorEscapeCheck derives RecursiveASTVisitor<GeneratorEscapeCheck> {
    pub var  sc:  *SemaContext
    priv var _tu: TypeUtil

    /// Block nesting inside the current function body (the body is 1; 0
    /// outside any function).
    priv var _depth: u32 = 0
    /// The current function's locals, in declaration order; a local's
    /// origin is the depth whose end kills what the generator it holds
    /// borrows. A block's locals die with it.
    priv var _locals: [BlockLocal]

    fn GeneratorEscapeCheck(self, sc: *SemaContext) {
        self.sc  = sc
        self._tu = TypeUtil(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::TypesResolved)
        var *tu? = self.sc->tu
        if tu == &null {
            return
        }

        if tu->program == &null {
            return
        }

        self.run(tu)
    }

    /// # structure

    /// Each function starts clean: a local never crosses into a nested
    /// function's body, and comes back after it.
    fn visit_function_decl(self, n: *FunctionDecl) -> bool {
        if n == &null || n->is_poisoned() {
            return false
        }

        var s_depth  = self._depth
        var s_locals = move(self._locals)
        self._depth  = 0
        self._locals = []

        if n->body_block != &null {
            self.dyn()->traverse_block(unwrap!(n->body_block))
        } else if n->body_expr != &null {
            // `= e` is `return e`.
            self._check_return(n->body_expr)
        }

        self._depth  = s_depth
        self._locals = s_locals
        return false
    }

    /// A closure's body is its own function, and where the closure goes is
    /// not followed.
    fn visit_closure_expr(self, n: *ClosureExpr) -> bool {
        return false
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        if n == &null {
            return n
        }

        self._depth += 1
        var *out = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_compound_stmt(
            self,
            n,
        )

        end_block_locals(&self._locals, self._depth)
        self._depth -= 1
        return out
    }

    fn traverse_variable_decl(self, n: *VariableDecl) -> *VariableDecl {
        if n == &null {
            return n
        }

        var *out? = RecursiveASTVisitor<GeneratorEscapeCheck>::traverse_variable_decl(
            self,
            n,
        )

        var d: *Decl = n
        var nm       = "'" + self._tu.decl_name(d) + "'"
        var b        = self._borrow(n->init)
        if self._depth == 0 || n->storage == StorageClass::Static || n->is_thread {
            if b.temp || b.origin > 0 {
                self._report(
                    n->init,
                    "initializes the static variable " + nm,
                    b,
                )
            }

            return out
        }

        if b.temp {
            self._report(n->init, "initializes " + nm, b)
            b = GenBorrow {}
        }

        self._locals.push(
            BlockLocal { decl: d, depth: self._depth, origin: b.origin, src: b.at },
        )

        return out
    }

    /// # the rules

    fn visit_return_stmt(self, n: *ReturnStmt) -> bool {
        if n != &null {
            self._check_return(n->value)
        }

        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n == &null || n->op_token.kind != TokenKind::OpEqual {
            return true
        }

        var b = self._borrow(n->rhs)
        if b.temp {
            self._report(n->rhs, "is assigned", b)
            return true
        }

        if b.origin == 0 {
            return true
        }

        var nm = self._borrowed_name(b)
        var why = store_outlives(
            &self._tu,
            self._locals,
            n->lhs,
            b.origin,
            nm,
            "the block of " + nm,
        )

        if why != "" {
            self._report(n->rhs, why, b)
            return true
        }

        // `g = l.gen()` into a local of l's own block (or deeper): g holds
        // a generator over l from here on, the shorter-lived borrow wins.
        var *lhs? = self._tu.strip_parens(n->lhs)
        if lhs != &null && isa<NamedIdentExpr>(lhs) {
            var i = local_index(
                self._locals,
                cast<NamedIdentExpr>(lhs)->resolved_decl,
            )

            if i < self._locals.size() && self._locals[i].origin < b.origin {
                self._locals[i].origin = b.origin
                self._locals[i].src    = b.at
            }
        }

        return true
    }

    priv fn _check_return(self, value: *Expr?) {
        var b = self._borrow(value)
        if b.temp || b.origin > 0 {
            self._report(value, "is returned from the function", b)
        }
    }

    /// # queries

    /// What the generator value `e_in` borrows that dies first: through a
    /// local holding one, or each borrowed parameter of a generator call.
    priv fn _borrow(self, e_in: *Expr?) -> GenBorrow {
        var *e? = self._tu.strip_parens(e_in)
        if e == &null {
            return GenBorrow {}
        }

        if isa<NamedIdentExpr>(e) {
            var i = local_index(
                self._locals,
                cast<NamedIdentExpr>(e)->resolved_decl,
            )

            if i < self._locals.size() && self._locals[i].origin > 0 {
                return GenBorrow { origin: self._locals[i].origin, at: self._locals[i].src }
            }

            return GenBorrow {}
        }

        if !isa<CallExpr>(e) {
            return GenBorrow {}
        }

        var *c  = cast<CallExpr>(e)
        var *f? = dyn_cast_if_present<FunctionDecl>(callee_decl(c))
        if f == &null || !f->is_generator {
            return GenBorrow {}
        }

        // The frame keeps `self` and every `@inout` parameter as a
        // reference. A plain parameter is moved into it, so a generator
        // passed there brings what it borrows along.
        var out = GenBorrow {}
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p? = f->params[i]
            if p == &null {
                continue
            }

            var by_ref = p->is_self || p->is_inout()
            var plain  = !by_ref && !p->is_const && p->mode == ParamMode::Value
            if !by_ref && !plain {
                continue
            }

            var ai: i32 = -1
            if i < c->arg_map.size() {
                ai = c->arg_map[i]
            }

            var b = GenBorrow {}
            if ai >= 0 && (ai as usize) < c->args.size() {
                var *arg? = c->args[ai as usize]
                var *nv?  = named_call_arg_value(arg)
                if nv != &null {
                    arg = nv
                }

                b = if (by_ref) => (self._held(arg, false)) else => self._borrow(arg)
            } else if p->is_self {
                // `x.m()`: the receiver is bound, not an argument.
                b = self._held(c->callee, true)
            }

            if !out.temp && (b.temp || b.origin > out.origin) {
                out = b
            }
        }

        return out
    }

    /// What argument `arg_in` (the value of a named one) hands a reference
    /// parameter: the temporary,
    /// or the local or by-value parameter its place is rooted at. With
    /// `receiver`, `arg_in` is the callee chain of `x.m()` and the receiver
    /// is all of it but the last step.
    priv fn _held(self, arg_in: *Expr?, receiver: bool) -> GenBorrow {
        var *a? = self._tu.strip_parens(arg_in)
        if a == &null {
            return GenBorrow {}
        }

        var *marked? = address_operand(a)
        if marked != &null {
            a = self._tu.strip_parens(marked)
        }

        if a == &null {
            return GenBorrow {}
        }

        // The expression whose life is the receiver's: the chain's base. A
        // call with no chain (`m()` in a method) is on the caller's own
        // `self`, which outlives it.
        var *head? = a
        if receiver {
            var *ch? = dyn_cast_if_present<ChainExpr>(a)
            if ch == &null || ch->base == &null || ch->steps.size() == 0 {
                return GenBorrow {}
            }

            if ch->steps.get(
                ch->steps.size() - 1,
            )->access_kind == ChainExpr::AccessKind::ColonColon {
                return GenBorrow {}
            }

            head = ch->base
        }

        // Every local is inner here: the block it dies with is looked up.
        var none: [*Decl?] = []
        var r              = place_home(&self._tu, a, none, PlaceRules {})
        if r.via_pointer || head == &null {
            return GenBorrow {}
        }

        if r.home == PlaceHome::Unknown {
            // A record prvalue, or a member of one; a pointer prvalue's
            // pointee is not the temporary.
            if is_temporary(head) && self._tu.pointee(unwrap!(head)->type_) == &null {
                return GenBorrow { temp: true, at: head }
            }

            return GenBorrow {}
        }

        if r.home == PlaceHome::Inner {
            var i = local_index(self._locals, r.decl)
            if i < self._locals.size() {
                return GenBorrow { origin: self._locals[i].depth, at: head }
            }

            return GenBorrow {}
        }

        // The walked function's own copy dies when it returns, after every
        // local of its body. A `const`, `@inout` or `@move` parameter, and
        // `self`, are the caller's.
        var *p? = dyn_cast_if_present<ParamDecl>(r.decl)
        if r.home == PlaceHome::Param
            && p != &null
            && !p->is_self
            && !p->is_const
            && p->mode == ParamMode::Value {
            return GenBorrow { origin: 1, at: head }
        }

        return GenBorrow {}
    }

    /// `'x'` for the local or parameter `b` borrows, "a temporary" for a
    /// temporary.
    priv fn _borrowed_name(self, const b: GenBorrow) -> string {
        if b.temp {
            return "a temporary"
        }

        return "'" + self._tu.decl_name(place_root_decl(b.at)) + "'"
    }

    /// # reporting

    /// `what`: the rest of "a generator that borrows <x> <what>".
    priv fn _report(self, at_e: *Expr?, const what: string, const b: GenBorrow) {
        if at_e == &null {
            return
        }

        var nm   = self._borrowed_name(b)
        var dies = "the temporary is destroyed at the end of the statement"
        var here = "the generator borrows this temporary"
        if !b.temp {
            dies = f"{nm} is destroyed at the end of its block"
            if isa_and_present<ParamDecl>(place_root_decl(b.at)) {
                dies = f"{nm} is destroyed when the function returns"
            }

            here = f"the generator borrows {nm} here"
        }

        var at = at_e->range
        var d = self.sc->diag->report(
            DiagID::SC001E,
            at.start,
            f"a generator that borrows {nm} {what}, but {dies}",
        )

        d.first(at)
        if b.at != &null {
            d.note(unwrap!(b.at)->range.start, here)->child_first(unwrap!(b.at)->range)
        }

        d.emit()
    }
}
