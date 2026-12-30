/// --- The Kairo Project -------------------------- Sema/Lower/String.k --- ///
///
/// Every `string` literal becomes the borrowed constructor call it is.
///
///   \detail
///       "hi"                 ->  string("hi" as unsafe *const u8, 2, 2)
///       "Hello, Kairo! 📣"   ->  string("Hello, Kairo! \360\237\223\243" as unsafe *const u8, 17, 15)
///       "a" "b"              ->  string("ab" as unsafe *const u8, 2, 2)
///
///     The bytes are decoded HERE, once: every escape the lexer accepts, into
///     UTF-8; adjacent parts concatenated; the chain cleared. `len` counts
///     bytes, `cp_len` codepoints; `cap` is 0, the borrow flag, because the
///     bytes are a C++ literal in static storage. The constructor is the one
///     X bound (`string_ctor`); nothing is looked up.
///
///     A literal C++ reads at compile time (StringLiteralExpr::const_eval,
///     Compiler/Spec/Eval.md#strings-at-compile-time) passes its bytes uncast: EmitIR spells them as
///     `__kairo_estr<...>`, a `const unsigned char` array.
///
///     A literal CallTyping marked as a C string argument
///     (StringLiteralExpr::c_string) becomes the bytes alone:
///       strlen("ab")         ->  strlen("ab")
///
///     A byte string is the slice over its bytes, and nothing else: no
///     `string`, no allocation, no copy. The bytes are the same static C++
///     literal; its terminating NUL is not counted.
///       b"ab\xff"            ->  Slice("ab\377" as unsafe *const u8, 3)
///
///     Only a literal typed `string`, and a byte string, is rewritten. The
///     byte literals this pass and FStringLowering mint are pointer-typed
///     and pass through to EmitIR, which spells them from their bytes.
///
///   \par Postcondition
///     No StringLiteralExpr typed `string` reaches codegen, and no f-string
///     reaches THIS pass: FStringLowering ran first, and one arriving here is
///     a schedule bug, never data. The exception is one the typer refused in
///     a branch of an `eval if` that compares types: it is reported here.
///
///   Phase: LOWER, last. A literal is pure until it is a constructor call;
///   after SequenceLowering, so no `"hi"` argument is hoisted into a local.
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

import AST::Kind::ExprKind::to_string
import AST::LangItems::{
    WellKnownType,
    to_string,
}
import AST::Node::Base::{
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    canon_unqual,
}
import AST::Node::Casting::cast
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CastMode,
}
import AST::Node::PrimaryExpressions::StringLiteralExpr
import AST::Node::Statements::ConditionalStmt
import AST::Visitor::ASTWriter::ASTWriter
import Lexer::Immediate::string_chain_bytes
import Sema::Lower::LowerStep::LowerStep
import Sema::Lower::LowerSynth::LowerSynth
import Sema::SemaContext::{
    SemaContext,
    SemaPhase,
}
import Sema::Type::TypeTestBranch::{
    report_refused,
    type_test_of,
}
import Sema::Type::TypeUtil::TypeUtil
import Support::NullAddr::is_null_addr

pub class StringLowering derives ASTWriter<StringLowering> {
    pub var  sc:    *SemaContext
    priv var tu:    TypeUtil
    priv var synth: LowerSynth
    /// The type comparison of the innermost `eval if` on one around the walk
    priv var _test: *BinaryOperatorExpr? = null

    fn StringLowering(self, sc: *SemaContext) {
        self.sc    = sc
        self.ctx   = sc->ctx
        self.tu    = TypeUtil(sc)
        self.synth = LowerSynth(sc)
    }

    fn run(self) {
        self.sc->require_phase(SemaPhase::Checked)
        self.sc->begin_lower(LowerStep::String)
        if self.sc->tu == &null {
            return
        }

        var run_tu = unwrap!(self.sc->tu)
        ASTWriter<StringLowering>::run(self, run_tu)
    }

    fn transform_conditional_stmt(self, n: *ConditionalStmt) -> [*Stmt] {
        var *outer? = self._test
        var *t?     = if (n->is_eval) => (type_test_of(n->cond)) else => &null
        if t != &null {
            self._test = t
        }

        var out = ASTWriter<StringLowering>::transform_conditional_stmt(self, n)
        self._test = outer
        return out
    }

    fn transform_string_literal_expr(self, n: *StringLiteralExpr) -> *Expr {
        // Ahead of the holes: one error for a refused f-string inside another
        if n->is_format() && n->is_poisoned() && self._test != &null {
            report_refused(self.sc->diag, n, unwrap!(self._test))
            return n
        }

        var *out = ASTWriter<StringLowering>::transform_string_literal_expr(
            self,
            n,
        )

        if n->is_format() {
            kairo::std::ice_fail(
                "StringLowering: f-string survived FStringLowering; check Sema::_stage_lowerings order",
            )
        }

        if n->is_poisoned() || n->imm == &null {
            return out
        }

        if n->is_bytes() {
            return self._byte_slice(n)
        }

        if n->udl_op != &null && n->type_ != &null {
            // Typed as the operator's result, not `string`: the early return
            // below would leave a literal in codegen.
            var bytes: [u8]
            self._collect(n, &bytes)
            return self._udl_call(n, &bytes)
        }

        if n->type_ == &null || !self.tu.is_string(n->type_) { // a minted byte literal.
            return out
        }

        if n->string_ctor == &null {
            kairo::std::ice_fail(
                "StringLowering: literal with no constructor bound; LiteralTyping must bind it",
            )
        }

        var bytes: [u8]
        self._collect(n, &bytes)
        var cp = LowerSynth::cp_count(bytes)

        var *u8t? = self.sc->types->qualified(
            self.sc->builtin(BuiltinKind::U8),
            QUAL_CONST,
        )

        var *pu8? = self.sc->types->pointer(u8t)

        // A literal at a C string parameter: the static bytes ARE
        // the argument, and no string is made. `"..."` is C++'s `const
        // char *`, which a `c_char` target is; a `*const u8` one is the
        // same cast the constructor's `data` takes.
        if n->c_string != &null {
            var *ct? = n->c_string
            if self.tu.is_builtin(
                canon_unqual(self.tu.pointee(ct)),
                BuiltinKind::CChar,
            ) {
                return self.synth.bytes_literal(n->range, &bytes, ct)
            }

            return self.synth.cast_to(
                n->range,
                self.synth.bytes_literal(n->range, &bytes, pu8),
                ct,
                CastMode::Unsafe,
            )
        }

        var *lit  = self.synth.bytes_literal(n->range, &bytes, pu8)
        var *data = lit
        if self.sc->well_known->two_word() {
            // The two-word string reads a literal's codepoint count from the
            // word before its bytes: the literal is a constant object with
            // that header, and its bytes member is the pointer as it is, at
            // run time and in a constant expression alike.
            cast<StringLiteralExpr>(lit)->lit_header = true
        } else if n->const_eval {
            // C++ reads it at compile time (Compiler/Spec/Eval.md#strings-at-compile-time): the bytes become
            // `__kairo_estr<...>`, already `const unsigned char`, and the
            // literal constructor is constexpr. No cast, which a constant
            // expression could not contain.
            cast<StringLiteralExpr>(lit)->const_eval = true
            unwrap!(self.sc->tu)->has_eval_string             = true
        } else {
            data = self.synth.cast_to(n->range, lit, pu8, CastMode::Unsafe) // `"..."` is const char*; the parameter is const unsigned char*.
        }

        var args = self.list_builder<*Expr>()
        args.push(data)
        args.push(
            self.synth.int_literal(
                n->range,
                bytes.size() as u64,
                BuiltinKind::USize,
            ),
        )

        args.push(
            self.synth.int_literal(n->range, cp as u64, BuiltinKind::USize),
        )

        return self.synth.ctor_call(
            n->range,
            n->string_ctor,
            to_string(WellKnownType::String),
            &args,
            n->type_,
        )
    }

    /// `Slice(<bytes> as unsafe *const u8, <len>)`, typed `[const u8;]`: the
    /// address of the literal's static bytes and how many there are. Each
    /// escape is one byte (string_chain_bytes reads the Bytes prefix).
    priv fn _byte_slice(self, n: *StringLiteralExpr) -> *Expr {
        if n->bytes_ctor == &null || n->type_ == &null {
            kairo::std::ice_fail(
                "StringLowering: byte string with no constructor bound; LiteralTyping must bind it",
            )
        }

        var bytes: [u8]
        self._collect(n, &bytes)

        var *u8t? = self.sc->types->qualified(
            self.sc->builtin(BuiltinKind::U8),
            QUAL_CONST,
        )

        var *pu8? = self.sc->types->pointer(u8t)
        var args  = self.list_builder<*Expr>()
        args.push(
            self.synth.cast_to(
                n->range,
                self.synth.bytes_literal(n->range, &bytes, pu8),
                pu8,
                CastMode::Unsafe,
            ),
        )

        args.push(
            self.synth.int_literal(
                n->range,
                bytes.size() as u64,
                BuiltinKind::USize,
            ),
        )

        return self.synth.ctor_call(
            n->range,
            n->bytes_ctor,
            to_string(WellKnownType::Slice),
            &args,
            n->type_,
        )
    }

    /// `operator""_x(<bytes>, <len>)`: C++'s own explicit spelling of what
    /// `"..."_x` means, so the emitter needs nothing new. The first parameter
    /// is the C string (`const char *`), cast as a C string argument is.
    priv fn _udl_call(self, n: *StringLiteralExpr, bytes: *[u8]) -> *Expr {
        var *f = cast<FunctionDecl>(unwrap!(n->udl_op))
        var *u8t? = self.sc->types->qualified(
            self.sc->builtin(BuiltinKind::U8),
            QUAL_CONST,
        )

        var *pu8? = self.sc->types->pointer(u8t)
        var *pt?  = unwrap!(f->params[0]->type_)->canonical
        var *arg = self.synth.cast_to(
            n->range,
            self.synth.bytes_literal(n->range, bytes, pu8),
            pt,
            CastMode::Unsafe,
        )

        if self.tu.is_builtin(
            canon_unqual(self.tu.pointee(pt)),
            BuiltinKind::CChar,
        ) {
            arg = self.synth.bytes_literal(n->range, bytes, pt)
        }

        var args = self.list_builder<*Expr>()
        args.push(arg)
        args.push(
            self.synth.int_literal(
                n->range,
                bytes->size() as u64,
                BuiltinKind::USize,
            ),
        )

        return self.synth.free_call(n->range, n->udl_op, &args, n->type_)
    }

    /// The literal's decoded bytes: its own body, then every chained part.
    /// Reads only: the chain is the lexer's, and the same literal reaches
    /// lowering again from every expansion of a macro that writes it.
    priv fn _collect(self, n: *StringLiteralExpr, out: *[u8]) {
        // The chain lives in the table that holds n->imm: the file that
        // wrote the literal, which for an imported macro's body is not this
        // one (the parser found it through get_payload_table). Following
        // `next` in ours read some other literal, or past the end (null).
        var *tbl = self.sc->imm_table()
        if !is_null_addr(n->ctx) {
            tbl = unwrap!(n->ctx->get_payload_table(n->token))
        }

        if !string_chain_bytes(tbl, self.sc->ctx->sm, n->imm, out) {
            kairo::std::ice_fail(
                "StringLowering: escape the lexer accepted but the decoder does not know; Immediate::Escape is the one table for both",
            )
        }
    }
}
