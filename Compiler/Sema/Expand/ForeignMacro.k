/// --- The Kairo Project ------------------- Sema/Expand/ForeignMacro.k --- ///
///
/// C macro uses (`NAME!`): every integer literal the parser made for one is
/// given the macro's value and C type, before anything reads a literal.
///
///   \detail
///     Runs in E before EvalIfFolding, since `eval if W! > 8` reads the
///     value, as PrimitiveLimitDesugar's literals are made before it for
///     `eval if i32::MAX > N`. Every use of the file is decided at once
///     (Foreign/MacroConst/Resolve.k): one copy-out from the file's header
///     set, one evaluation per name.
///
///     What a resolved literal holds:
///       its value      the magnitude in its slot, wrapped `(-L)` when
///                      negative, the shape `i64::MIN` has;
///       its kind       pinned_kind, the Kairo integer of its C type, the
///                      type it takes where nothing else decides one; in
///                      context it converts as an unsuffixed literal does;
///       its C rank     c_rank and c_alias, which pick `f(long)` over
///                      `f(long long)` for a C `long` and spell it so.
///     A use that failed keeps a literal with no value and no type. Its
///     error waits for the first read (Foreign/MacroConst/Report.k), so a
///     use in a branch the fold discards reports nothing.
///
///   Phase: EXPAND (before EvalIfFolding)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::Node::Base::Expr
import AST::Node::Expressions::{
    ParenExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::IntegerLiteralExpr
import AST::Visitor::ASTWriter::ASTWriter
import Lexer::Immediate::Immediate
import Sema::Foreign::MacroConst::Resolve::{
    ForeignValue,
    resolve_foreign_uses,
}
import Sema::SemaContext::SemaContext
import Support::FlagSet::FlagSet
import Token::Token::Token
import Token::TokenKind::TokenKind

pub class ForeignMacroResolve derives ASTWriter<ForeignMacroResolve> {
    pub var sc:        *SemaContext
    pub var n_written: usize        = 0
    /// One per entry of the TU's foreign_macro_uses, by index.
    priv var _values: [ForeignValue]

    fn ForeignMacroResolve(self, sc: *SemaContext) {
        self.sc        = sc
        self.ctx       = sc->ctx // ASTWriter rebuilds lists in this arena.
        self.n_written = 0
    }

    fn run(self) {
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        if !resolve_foreign_uses(self.sc, run_tu, &self._values) {
            return
        }

        ASTWriter<ForeignMacroResolve>::run(self, run_tu)
    }

    fn transform_integer_literal_expr(self, n: *IntegerLiteralExpr) -> *Expr {
        if n->foreign == u32::MAX
            || (n->foreign as usize) >= self._values.size()
            || n->imm == &null {
            return n
        }

        var *v = &self._values[n->foreign as usize]
        if !v->ok {
            return n
        }

        // unsuffixed: in context it converts as `5` does, and overload
        // ranking defers it like any untyped literal
        n->imm->value_lo = v->mag
        n->imm->value_hi = 0
        n->imm->bits     = v->bits as u16
        n->imm->assign_flags(FlagSet<Immediate::IntFlags, u8>())
        n->pinned_kind = v->kind
        n->c_rank      = v->rank
        n->c_alias     = v->alias
        self.n_written += 1
        if !v->neg {
            return n
        }

        var minus = Token()
        minus.kind  = TokenKind::OpMinus
        minus.range = n->range
        var *neg = UnaryOperatorExpr::create(
            self.sc->ctx,
            n->range,
            n,
            minus,
            UnaryOperatorExpr::Fix::Prefix,
        )

        // a primary: `-W!` stays the negation of the whole value
        return ParenExpr::create(self.sc->ctx, n->range, neg)
    }
}
