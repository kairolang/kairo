/// --- The Kairo Project ------------------------ Codegen/Emit/Locals.k --- ///
///
///   EmitIR, part: locals and storage. Local declarations and their
///   initializers, local records, namespace-scope variables, the names a local
///   is spelled by, and the union-stored locals
///   (Compiler/Spec/Lowering.md#union-storage-locals): their storage, the uses
///   that read it, the `finally()` and disarm sites that end it, and the
///   assignment that builds one again after `finally()`.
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
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_fold_pin,
    decl_name_tok,
    decl_pattern,
}
import AST::ExprFacts::strip_parens
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::ExprKind::to_string
import AST::Kind::StmtKind::to_string
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    LowerTargets,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_has_const,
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
    LocalDtor,
    ParamDecl,
    ParamOwner,
    SlotType,
    StorageClass,
    StructDecl,
    TypeAliasDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    AnonInitializerExpr,
    AssignOperatorExpr,
    CallExpr,
    ClosureExpr,
    FinalizeKind,
    InitField,
    InitListExpr,
    ListLiteralExpr,
    NamedInitializerExpr,
    REMAKE_DEAD,
    REMAKE_LIVE,
    REMAKE_MAYBE,
    StmtExpr,
    TypeCastExpr,
    raw_ordered,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Statements::{
    CompoundStmt,
    DeclStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    FixedArrayType,
    PointerType,
}
import AST::ParamMode::ParamMode
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Emit::Convert
import Codegen::Emit::Ctors
import Codegen::Emit::Decls
import Codegen::Emit::EmitIR::EmitIR
import Codegen::Emit::Exprs
import Codegen::Emit::Literals
import Codegen::Emit::Names
import Codegen::Emit::Stmts
import Codegen::Plan::Visitors::GlobalInitReach
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::TokenKind

/// The borrowed temporaries built in the order written
/// (Expressions::raw_ordered) among the expressions of one statement, in
/// the order met: each such initializer that is neither a part of another
/// one (a field value or an array element, built where its part is) nor a
/// local's initializer. `placed` holds those of them that an assignment
/// builds in storage a lowering declared (_remake), which need flags only. A
/// block, a statement expression and a closure hold statements of their own,
/// which EmitIR::emit scans as it writes them, so the walk stays out of them.
pub class RawTempScan derives RecursiveASTVisitor<RawTempScan> {
    pub var  roots:  [*Expr]
    pub var  placed: [*Expr]
    priv var _parts: [*Expr]

    fn RawTempScan(self) { }

    priv fn _is_part(self, e: *Expr) -> bool {
        for var i: usize = 0; i < self._parts.size(); ++i {
            if self._parts[i] == e {
                return true
            }
        }

        return false
    }

    /// `v` is built where its owner puts it: no root of its own, and
    /// neither is an initializer among its elements.
    priv fn _own(self, v: *Expr?) {
        if v == &null {
            return
        }

        if isa<NamedInitializerExpr>(v) || isa<AnonInitializerExpr>(v) {
            self._parts.push(unwrap!(v))
            return
        }

        if isa<ListLiteralExpr>(v) {
            var *l = cast<ListLiteralExpr>(v)
            for var i: usize = 0; i < l->elements.size(); ++i {
                self._own(l->elements[i])
            }
        } else if isa<InitListExpr>(v) {
            var *il = cast<InitListExpr>(v)
            for var i: usize = 0; i < il->elements.size(); ++i {
                self._own(il->elements[i])
            }
        }
    }

    priv fn _take(self, n: *Expr, fields: FrozenList<InitField>) {
        if !raw_ordered(n) {
            return
        }

        if !self._is_part(n) {
            self.roots.push(n)
        }

        for var i: usize = 0; i < fields.size(); ++i {
            self._own(fields.get(i)->value)
        }
    }

    fn visit_named_initializer_expr(self, n: *NamedInitializerExpr) -> bool {
        self._take(n, n->fields)
        return true
    }

    fn visit_anon_initializer_expr(self, n: *AnonInitializerExpr) -> bool {
        self._take(n, n->fields)
        return true
    }

    fn visit_assign_operator_expr(self, n: *AssignOperatorExpr) -> bool {
        if n->remake != 0 && raw_ordered(strip_parens(n->rhs)) {
            self.placed.push(unwrap!(strip_parens(n->rhs)))
        }

        return true
    }

    fn visit_variable_decl(self, n: *VariableDecl) -> bool {
        if raw_ordered(n->init) {
            self._own(n->init)
        }

        return true
    }

    fn traverse_compound_stmt(self, n: *CompoundStmt) -> *CompoundStmt {
        return n
    }

    fn traverse_stmt_expr(self, n: *StmtExpr) -> *StmtExpr {
        return n
    }

    fn traverse_closure_expr(self, n: *ClosureExpr) -> *ClosureExpr {
        return n
    }
}

extend EmitIR {
    /// The storage of each borrowed temporary built in the order written
    /// among the expressions of the statement `s` (RawTempScan), declared
    /// ahead of it: `::__kairo_ur<T> __k_rtK; bool __k_rtK_b[N];`. The
    /// storage has no hook: the hold ends the object (_raw_temp). The flags
    /// need no initializer: each is set before the guard that reads it is
    /// made (_raw_guard). One an assignment builds in storage that stands
    /// already has its flags declared here, and nothing else. A temporary
    /// under a nested statement that is no block (an `else if`, a labeled
    /// loop) is declared ahead of the outermost one, where a declaration can
    /// stand; the nested one finds it declared. With `block`, a `{` comes
    /// ahead of the first. Returns the rows declared, which EmitIR::emit
    /// drops, and closes the block, once `s` is written.
    prot fn _raw_temps(self, s: *Stmt, block: bool) -> [u64] {
        var rows: [u64]
        var scan        = RawTempScan()
        scan.dispatch_stmt(s)
        for var i: usize = 0; i < scan.roots.size(); ++i {
            var *e = scan.roots[i]
            if self._rt_row.find(e as usize as u64) != self._rt_row.end() {
                continue
            }

            if block && rows.is_empty() {
                self._cg->out()->spell(s->range, "{")
            }

            rows.push(e as usize as u64)

            var store = LowerTargets::raw_temp_store(self._rt_store.size())
            var k     = self._raw_flag_count(e) + 1
            self._rt_row[e as usize as u64] = self._rt_store.size() as u64
            self._rt_store.push(store.copy())
            if !(e in scan.placed) {
                self._cg->out()->spell(
                    e->range,
                    "::" + LowerTargets::union_local_raw() + "<" + self._spell._type(
                        e->type_,
                    ) + "> " + store + "; ",
                )
            }

            self._cg->out()->spell(
                e->range,
                "bool " + store + "_b[" + f"{k}" + "];",
            )
        }

        return rows
    }

    /// The body that declared the union-stored locals from row `mark` on
    /// is written. An Elided or Flagged local no written site ended would
    /// never be destroyed: its mode and its sites came from one provider
    /// (Optimize/LocalDisposition.k), so a mismatch is an ICE, never a
    /// silent leak.
    prot fn _ul_leave(self, mark: usize) {
        for var i: usize = mark; i < self._ul_decl.size(); ++i {
            var *v = self._ul_decl[i]
            // Storage that starts empty is ended by its flag alone.
            if v->dtor_mode != LocalDtor::Cleanup && self._ul_ends[i] == 0 && !v->starts_empty {
                self._ice(
                    v->range,
                    "EmitIR: a local whose destructor is elided or flagged has no site that ends it; its mode and its sites disagree",
                )
            }

            self._ul_row.erase(v as usize as u64)
        }

        while self._ul_decl.size() > mark {
            self._ul_decl.pop()
            self._ul_store.pop()
            self._ul_obj.pop()
            self._ul_ends.pop()
        }
    }

    /// `d`'s row when it is a union-stored local a use here spells through
    /// its storage, else usize(-1). Inside a closure that captures it, the
    /// name is the closure's own copy (_capture_list), spelled bare.
    prot fn _ul_use(self, d: *Decl?) -> usize {
        if d == &null || self._ul_decl.is_empty() {
            return usize::MAX
        }

        var it = self._ul_row.find(d as usize as u64)
        if it == self._ul_row.end() {
            return usize::MAX
        }

        if self._closure != &null {
            for var i: usize = 0; i < self._closure->held.size(); ++i {
                if self._closure->held[i].decl == d {
                    return usize::MAX
                }
            }
        }

        return it->second as usize
    }

    /// The declaration of the union-stored local `n`, in place of
    /// `T x = init` (no trailing `;`; _decl writes it):
    ///   Cleanup  `::__kairo_ul<T> __k_s_x{init}; <hook>`
    ///   Elided   `::__kairo_ul<T> __k_s_x{init}`
    ///   Flagged  `::__kairo_ulf<T> __k_s_x{{init}, true}; <hook>`
    /// where the hook is `__attribute__((cleanup(__kairo_ul_run)))
    /// ::__kairo_ulh __k_h_x{&__k_s_x, &<storage type>::__drop}`, declared
    /// after the object so a path that leaves while the initializer runs
    /// destroys nothing. A Cleanup local with moved parts
    /// (VariableDecl::moved_parts) has a hook of its own instead, which
    /// destroys what is left (_residual).
    /// `{}` for `var x: T` value-initializes as `T x{}`
    /// does (`T()` where `{}` cannot, _var_init). False when this
    /// declaration cannot take the storage: only a Cleanup local, which is
    /// then the plain `T x` it is equivalent to. An initializer built in
    /// the order written (Expressions::raw_ordered) fills storage that
    /// starts empty, `::__kairo_ur<T> __k_s_x; { .. }` (_raw_build_stmt),
    /// in place of `{init}`.
    priv fn _union_local_decl(self, n: *VariableDecl, in_for_init: bool) -> bool {
        var m   = n->dtor_mode
        var raw = raw_ordered(n->init)
        var why = ""
        if in_for_init {
            why = "a C-style for's variable"
        } else if n->type_ == &null || unwrap!(n->type_)->canonical == &null {
            why = "a local with no type"
        } else if self._spell.names_hidden_member(n->type_) {
            why = "a local whose type is a hidden member type"
        } else if AttrFacts::decl_align_attr(
            n,
            self._cg->ctx->tcm->get_imm_table_for_fid(self._owning_fid()),
        ).size() > 0 {
            why = "an '@align' local"
        }

        if why.size() > 0 {
            if raw {
                self._ice(
                    n->range,
                    "EmitIR: an initializer built in the order written for " + why + ", which takes no union storage; _for declares a C-style for's variable ahead of its loop, and SequenceLowering refuses the rest",
                )
            }

            if m == LocalDtor::Cleanup {
                return false
            }

            self._ice(
                n->range,
                "EmitIR: union storage for " + why + "; LocalDisposition gives only Cleanup to one",
            )
        }

        var ty = self._spell._type(n->type_)
        if n->is_const() {
            ty = self._spell.const_decl(n->type_, "")
        }

        // From the local's own C++ name: a shadowing local (its rebind)
        // has storage and a hook of its own beside the binding it hides.
        var nm    = self._local_name(n)
        var store = LowerTargets::union_local_store(nm)
        // Built field by field, or a temporary a lowering holds, the storage
        // starts with no object in it and its bytes unwritten
        // (union_local_raw): the same members, so nothing else changes.
        var held = n->starts_empty && nm.starts_with(LowerTargets::reserved_prefix())
        var bare = raw || held
        var ul = "::" + (if (bare) => (LowerTargets::union_local_raw())
                         else => LowerTargets::union_local()) + "<" + ty + ">"
        var fl =      if (n->slot_type == SlotType::Instance) => (LowerTargets::union_local_instance())
                 else if (bare) => (LowerTargets::union_local_raw_flagged())
                 else => LowerTargets::union_local_flagged()
        var st = if (m == LocalDtor::Flagged) => ("::" + fl + "<" + ty + ">") else => ul
        var at = n->name.range
        var obj = if (m == LocalDtor::Flagged) => (store.copy() + ".s." + LowerTargets::union_local_obj())
                  else => store.copy() + "." + LowerTargets::union_local_obj()
        if raw {
            if n->starts_empty {
                self._ice(
                    n->range,
                    "EmitIR: storage that starts empty with an initializer built in the order written; a lowering's local never has one",
                )
            }

            // `T x = { b: .., a: .. }` built as written:
            //   ::__kairo_ur<T> __k_s_x; { <flags>; (<each field, in place>); }
            // then, flagged, `live = true`, and the hook as for any union
            // local: it is declared after the build, so a path that leaves
            // mid-build destroys only the parts their guards hold
            // (_raw_build_stmt), never the object.
            self._cg->out()->spell(at, st.copy() + " " + store + ";")
            self._raw_build_stmt(unwrap!(n->init), obj)
            if m == LocalDtor::Flagged {
                self._cg->out()->spell(at, store.copy() + ".live = true")
            }
        } else if n->starts_empty {
            if m != LocalDtor::Flagged || n->init != &null {
                self._ice(
                    n->range,
                    "EmitIR: storage that starts empty must be flagged and have no initializer",
                )
            }

            self._cg->out()->spell(
                at,
                if (held) => (st.copy() + " " + store + "; " + store + ".live = false")
                else => st.copy() + " " + store + "{{." + LowerTargets::union_local_none() + " = 0}, false}",
            )
        } else {
            self._cg->out()->spell(at, st.copy() + " " + store + "{")
            if m == LocalDtor::Flagged {
                self._cg->out()->spell(at, "{")
            }

            if n->init == &null {
                var vi = self._spell.default_init(n->type_)
                self._cg->out()->spell(
                    at,
                    if (vi.size() > 0) => (vi) else => ("{}"),
                )
            } else {
                self._value(n->init, n->type_)
            }

            if m == LocalDtor::Flagged {
                self._cg->out()->spell(at, "}, true")
            }

            self._cg->out()->spell(at, "}")
        }

        if m != LocalDtor::Elided {
            var drop = "&" + st + "::" + LowerTargets::union_local_drop()
            if n->moved_parts.size() > 0 {
                if m != LocalDtor::Cleanup {
                    self._ice(
                        n->range,
                        "EmitIR: moved parts on a local whose storage is not Cleanup; LocalDisposition writes them only with Cleanup",
                    )
                }

                drop = "+[](void* q) noexcept { auto& " + LowerTargets::union_local_obj() + " = static_cast<" + st + "*>(q)->" + LowerTargets::union_local_obj() + "; " + self._residual(
                    n,
                ) + "}"
            }

            self._cg->out()->spell(
                at,
                "; __attribute__((cleanup(" + LowerTargets::union_local_run() + "))) ::" + LowerTargets::union_local_hook() + " " + LowerTargets::union_local_hook_var(
                    nm,
                ) + "{" + LowerTargets::address_of(store) + ", " + drop + "}",
            )
        }

        self._ul_add(n, store, obj)
        return true
    }

    /// Every use of `n` is spelled `obj`, in the storage `store` (_ul_use).
    priv fn _ul_add(self, n: *VariableDecl, store: string, obj: string) {
        self._ul_row[n as usize as u64] = self._ul_decl.size() as u64
        self._ul_decl.push(n)
        self._ul_store.push(store)
        self._ul_obj.push(obj)
        self._ul_ends.push(0)
    }

    /// How many statements of `b`, from the first, declare storage that
    /// starts empty.
    prot fn _opening(self, b: *CompoundStmt) -> usize {
        var k: usize = 0
        while k < b->body.size() {
            var *ds? = dyn_cast<DeclStmt>(b->body[k])
            var *v? = if (ds != &null) => (dyn_cast_if_present<VariableDecl>(
                          ds->decl,
                      ))
                      else => &null
            if v == &null || !v->starts_empty {
                break
            }

            k += 1
        }

        return k
    }

    /// The head of `se` (StmtExpr::outlives), whose first `lead` statements
    /// declare the storage of its temporaries. The storage is one temporary
    /// of the expression around the block, passed to a lambda that is the
    /// block, so C++ ends it with that expression:
    ///
    ///   [&](::__kairo_uo<A, B>&& __k_o) -> T { auto& __k_s_x = __k_o.s;
    ///       auto& __k_s_y = __k_o.r.s; ...; return v; }(::__kairo_uo<A, B>())
    ///
    /// Written up to the block's own first statement; returned is the
    /// argument.
    prot fn _outliving(self, se: *StmtExpr, lead: usize) -> string {
        var *b    = se->body
        var store = LowerTargets::union_local_outer_param()
        var args  = ""
        var binds = ""
        for var i: usize = 0; i < lead; ++i {
            var *v = cast<VariableDecl>(cast<DeclStmt>(b->body[i])->decl)
            var nm = LowerTargets::union_local_store(self._local_name(v))
            var ty = self._spell._type(v->type_)
            if v->slot_type == SlotType::Instance {
                ty = "::" + LowerTargets::union_local_instance() + "<" + ty + ">"
            }

            args += (if (i > 0) => (", ") else => "") + ty
            binds += "auto& " + nm + " = " + store + ".s; "
            store += ".r"
            self._ul_add(
                v,
                nm.copy(),
                nm + ".s." + LowerTargets::union_local_obj(),
            )
        }

        var given = "::" + LowerTargets::union_local_outer() + "<" + args + ">"
        var ret   = self._spell.value_decl(se->type_, "")
        if se->value_type == SlotType::Instance {
            ret = "auto"
        } else if se->value_type == SlotType::Same {
            var was = self._cg->out()->is_unanchored()
            self._cg->out()->unanchored(true)
            self._cg->out()->spell(
                se->range,
                "::" + LowerTargets::same_result() + "<" + ret + ">(",
            )

            self._cg->out()->unanchored(was)
            ret = "auto"
        }

        self._cg->out()->spell(
            se->range,
            LowerTargets::closure_head(
                if (self._ns_init) => ("[]") else => "[&]",
                given.copy() + "&& " + LowerTargets::union_local_outer_param(),
                self._cg->opts.unwind,
                ret,
            ) + binds,
        )

        return given + "()"
    }

    /// The destruction of what is left of `n` once its moved parts are
    /// out (VariableDecl::moved_parts): each remaining by-value field of
    /// its class in reverse declaration order, as the implicit destructor
    /// would run them, a field with a moved part of its own taken apart
    /// the same way. The object is the hook's `v` (_union_local_decl).
    priv fn _residual(self, n: *VariableDecl) -> string {
        var *r? = dyn_cast_if_present<RecordType>(canon_unqual(unwrap!(n->type_)->canonical))
        if r == &null || r->decl == &null || !isa_and_present<ClassDecl>(decl_pattern(r->decl)) {
            self._ice(
                n->range,
                "EmitIR: moved parts on a local that is not a class; LocalDisposition gives them only to one",
            )
        }

        var starts: [usize]
        var at:     usize   = 0
        while at < n->moved_parts.size() {
            starts.push(at)
            while n->moved_parts[at] != &null {
                at += 1
            }

            at += 1
        }

        return self._residual_of(
            cast<ClassDecl>(unwrap!(decl_pattern(unwrap!(r)->decl))),
            LowerTargets::union_local_obj(),
            n,
            starts,
            0,
        )
    }

    /// _residual for the class `c` at `obj`, the paths of `n`'s moved parts
    /// that start at `starts` all running through it, `depth` fields in.
    /// `c` is a pattern, never an instance, which has no fields of its
    /// own. Every path must name one of `c`'s fields: one that names none
    /// would leave a field undestroyed, so it is an ICE.
    priv fn _residual_of(self,
                         c:            *ClassDecl,
                         const obj:    string,
                         n:            *VariableDecl,
                         const starts: [usize],
                         depth:        usize) -> string {
        var s              = ""
        var matched: usize = 0
        var i              = c->fields.size()
        while i > 0 {
            i -= 1
            var *fd = c->fields[i]
            if is_null_addr(fd) || fd->is_static() {
                continue
            }

            var nm = self._spell.tok_name(fd->name, Speller::fid_of(fd))

            // By name: an instance's fields and the pattern's that a
            // moved part's path may hold are different declarations, and
            // a class's field names are its own.
            var whole         = false
            var sub:  [usize]
            for var k: usize = 0; k < starts.size(); ++k {
                var *pf? = n->moved_parts[starts[k] + depth]
                if pf == &null || self._spell.tok_name(pf->name, Speller::fid_of(pf)) != nm {
                    continue
                }

                matched += 1
                if n->moved_parts[starts[k] + depth + 1] == &null {
                    whole = true
                } else {
                    sub.push(starts[k])
                }
            }

            var at = obj.copy() + "." + nm

            if whole {
                if sub.size() > 0 {
                    self._ice(
                        n->range,
                        "EmitIR: a moved part inside another; LocalDisposition refuses overlapping parts",
                    )
                }

                continue
            }

            if sub.size() == 0 {
                s += "::" + LowerTargets::union_local_destroy() + "(" + at + "); "
                continue
            }

            var *next?             = n->moved_parts[sub[0] + depth + 1]
            var nc:    *ClassDecl? = null
            if unwrap!(next)->semantic_dc != &null && unwrap!(next->semantic_dc)->dc_owner != &null {
                nc = dyn_cast_if_present<ClassDecl>(unwrap!(next->semantic_dc)->dc_owner)
            }

            if nc == &null {
                self._ice(
                    n->range,
                    "EmitIR: a moved part's field outside a class; LocalDisposition gives them only to one",
                )
            }

            s += self._residual_of(unwrap!(nc), at, n, sub, depth + 1)
        }

        if matched != starts.size() {
            self._ice(
                n->range,
                "EmitIR: a moved part that names no field of its class; the rest of the local would not be destroyed",
            )
        }

        return s
    }

    /// `x.finally()` (CallExpr::finalize, decided by MoveCheck): the
    /// storage's `__end()`, which runs the destructor and, flagged, clears
    /// `live` first; nothing for a trivially destroyed local.
    prot fn _finally_site(self, n: *CallExpr) {
        if n->finalize == FinalizeKind::NoEffect {
            self._cg->out()->spell(n->range, "(void)0")
            return
        }

        if n->finalize != FinalizeKind::Ends {
            self._ice(
                n->range,
                "EmitIR: a finally() call MoveCheck did not decide",
            )
        }

        var *ce? = dyn_cast<ChainExpr>(n->callee)
        var *ni? = if (ce != &null) => (dyn_cast_if_present<NamedIdentExpr>(ce->base)) else => &null
        var r = if (ni != &null) => (self._ul_use(ni->resolved_decl)) else => usize::MAX
        if r == usize::MAX || self._ul_decl[r]->dtor_mode == LocalDtor::Cleanup {
            self._ice(
                n->range,
                "EmitIR: finally() on a local that is not elided or flagged; its mode and its sites disagree",
            )
        }

        var end = if (self._ul_decl[r]->slot_type == SlotType::Instance) => (LowerTargets::union_local_kill())
                  else => LowerTargets::union_local_end()
        self._cg->out()->spell(
            n->range,
            self._ul_store[r].copy() + "." + end + "()",
        )

        self._ul_ends[r] += 1
    }

    /// A move a provider disarmed (TypeCastExpr::disarms): the move, and
    /// what `finally()` does minus the destructor call. Flagged, `live` is
    /// cleared as the moved object is named, before the move constructor
    /// runs: nothing reads the flag but the hook at the scope's end, and a
    /// real transfer's constructor is a Kairo one, which cannot throw.
    /// Elided, nothing is left to run.
    prot fn _disarm_site(self, n: *TypeCastExpr) {
        // A move out of a parameter its body consumes: the guard's flag
        // is cleared with the move, as a flagged local's is.
        var *pd? = dyn_cast_if_present<ParamDecl>(n->disarms)
        if pd != &null {
            if !self._param_guarded(self._cur_fn, pd) {
                self._cast(n)
                return
            }

            self._cg->out()->spell(
                n->range,
                "(" + LowerTargets::before(
                    LowerTargets::value_param_guard_var(
                        self._spell.param_name(unwrap!(pd), self._owning_fid()),
                    ) + ".live = false",
                ),
            )

            self._cast(n)
            self._cg->out()->spell(n->range, ")")
            return
        }

        var r = self._ul_use(n->disarms)
        if r == usize::MAX || self._ul_decl[r]->dtor_mode == LocalDtor::Cleanup {
            self._ice(
                n->range,
                "EmitIR: a disarmed move of a local that is not elided or flagged; its mode and its sites disagree",
            )
        }

        self._ul_ends[r] += 1
        if self._ul_decl[r]->dtor_mode != LocalDtor::Flagged {
            self._cast(n)
            return
        }

        self._cg->out()->spell(
            n->range,
            "(" + LowerTargets::before(
                self._ul_store[r].copy() + ".live = false",
            ),
        )

        self._cast(n)
        self._cg->out()->spell(n->range, ")")
    }

    /// `p`, a parameter of `f`, has a guard in `f`'s body: the body
    /// consumes it (ParamOwner::Consumed) and C++ passes it as `T&&`.
    priv fn _param_guarded(self, f: *FunctionDecl?, p: *ParamDecl?) -> bool {
        return f != &null
            && p != &null
            && p->owner == ParamOwner::Consumed
            && Speller::value_param_passed_rref(f, p)
    }

    /// -fnonnull-safe-pointers: every safe `*T` parameter of `f`, told to the
    /// optimizer as non-null first in the body (`::__kairo_nn(p);`), and, where
    /// the pointee has a size, as aligned and dereferenceable
    /// (`::__kairo_ps(p);`, _ps_on), so a
    /// `p == &null` test in it folds. In the body, not as `nonnull` on the
    /// declaration: clang drops that attribute while null is a valid address
    /// (-fno-delete-null-pointer-checks, the default), and the body has the
    /// fact however it is called (through a `fn` value, virtually, from C++).
    /// None for a function a foreign caller reaches by design (`ffi "c"`,
    /// `@export`): nothing checks what such a caller passes. None in a
    /// generator, an `async` fn or an eval fn, whose body is no plain frame.
    prot fn _nonnull_params(self, f: *FunctionDecl, at: SourceRange) {
        if !self._pointer_facts_fn(f) {
            return
        }

        for var i: usize = 0; i < f->params.size(); ++i {
            var *p? = f->params[i]
            if p == &null || p->is_self || !self._ptr_facts(p->type_) {
                continue
            }

            var nm = self._spell.param_name(p, Speller::fid_of(f))
            if self._nn_on(p->type_) {
                self._cg->out()->spell(
                    at,
                    "::" + LowerTargets::nonnull_ptr() + "(" + nm + ");",
                )
            }

            // Aligned by the parameter's own attribute (_align_attr): the
            // helper then only says dereferenceable.
            var attr = self._align_param(f, p) != &null
            if self._ps_on(p->type_) && (!attr || self._cg->opts.nonnull_ptrs) {
                self._cg->out()->spell(
                    at,
                    "::" + LowerTargets::sized_ptr() + (if (attr) => ("<false>")
                                                        else => ("")) + "(" + nm + ");",
                )
            }
        }
    }

    /// Whether `f` is a function whose `*T` parameters are told to the
    /// optimizer at all (_nonnull_params, _align_attr). None for one a
    /// foreign caller reaches by design (`ffi "c"`, `@export`), and none
    /// in a generator, an `async` fn or an eval fn.
    prot fn _pointer_facts_fn(self, f: *FunctionDecl) -> bool {
        if f->is_generator || f->is_async() || f->is_eval() {
            return false
        }

        return Speller::c_linkage(f).size() == 0 && AttrFacts::export_name(f).is_empty()
    }

    /// The pointee of `p`, a by-value safe `*T` parameter of `f` whose
    /// alignment is stated on the parameter (_align_attr) in an optimized
    /// build, or null. A pointee that C++ defines is left to the helper in
    /// the body (LowerTargets::sized_ptr).
    prot fn _align_param(self, f: *FunctionDecl, p: *ParamDecl?) -> *Type? {
        if !self._cg->opts.align_ptrs
            || p == &null
            || p->is_self
            || p->is_pack
            || p->mode != ParamMode::Value
            || !self._pointer_facts_fn(f) {
            return &null
        }

        return Speller::sized_pointer_pointee(p->type_, true)
    }

    /// `__attribute__((align_value(::__kairo_pa<T>)))` after a parameter that
    /// _align_param names, or "". LLVM gets `align N` on the argument, with
    /// no instruction in the body. Written on the definition only: a
    /// declaration can stand in a record's own body, before the pointee is
    /// complete, and param_align keeps the first answer it gives.
    prot fn _align_attr(self, f: *FunctionDecl, p: *ParamDecl?) -> string {
        var *t? = self._align_param(f, p)
        if t == &null {
            return ""
        }

        return " __attribute__((align_value(::" + LowerTargets::param_align() + "<" + self._spell.type_specifier(
            t,
        ) + ">)))"
    }

    /// The guards of the parameters `f`'s body consumes, first in the body
    /// (`::__kairo_pc<T> __k_g_p{&p, true};`): at every exit where no move
    /// cleared `live`, the guard moves the value into a temporary and
    /// destroys that, so the caller's object is moved-from on every path
    /// out of the body (Compiler/Spec/Ownership.md#by-value-parameters).
    prot fn _param_guards(self, f: *FunctionDecl, at: SourceRange) {
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if !self._param_guarded(f, p) {
                continue
            }

            var nm = self._spell.param_name(p, Speller::fid_of(f))

            self._cg->out()->spell(
                at,
                "::" + LowerTargets::value_param_guard() + "<" + self._spell._type(
                    p->type_,
                ) + "> " + LowerTargets::value_param_guard_var(nm) + "{" + LowerTargets::address_of(
                    nm,
                ) + ", true};",
            )
        }
    }

    /// Frame storage a lowering sized (VariableDecl::frame_for):
    /// `alignas(<T's, 16 at least>) unsigned char name[<bytes>]`.
    priv fn _frame_storage(self, n: *VariableDecl) {
        var e = self._spell.value_specifier(n->frame_for)
        self._cg->out()->spell(
            n->name.range,
            "alignas(alignof(" + e + ") > 16 ? alignof(" + e + ") : 16) unsigned char",
        )

        self._local_ref(n, n->name)
        self._cg->out()->spell(n->name.range, "[")
        self.emit(unwrap!(n->init))
        self._cg->out()->spell(n->name.range, "]")
    }

    /// `x = e` that constructs a finalized local again
    /// (AssignOperatorExpr::remake): `e` built in place in the storage, as
    /// `T x = e` would build it, and `live` set when flagged. Maybe dead,
    /// the object a flagged `live` says is there is destroyed first. A value
    /// read (`(x = e).f`, an operand) is the rebuilt object, as an ordinary
    /// assignment's is; void only as a statement. Storage that an instance
    /// types takes `e` in the type it has there, read as an rvalue if `taken`
    prot fn _remake(self, n: *AssignOperatorExpr, taken: bool = false) {
        var *ni? = dyn_cast<NamedIdentExpr>(n->lhs)
        var r = if (ni != &null) => (self._ul_use(ni->resolved_decl)) else => usize::MAX
        var b     = n->remake
        var maybe = (b & REMAKE_MAYBE) != 0 || (b & REMAKE_DEAD) != 0 && (b & REMAKE_LIVE) != 0
        if r == usize::MAX
            || self._ul_decl[r]->dtor_mode == LocalDtor::Cleanup
            || maybe && self._ul_decl[r]->dtor_mode != LocalDtor::Flagged {
            self._ice(
                n->range,
                "EmitIR: a construction after finally() on a local whose mode cannot take it; its mode and its sites disagree",
            )
        }

        var obj = self._ul_obj[r].copy()
        var st  = self._ul_store[r].copy()
        var s   = "("
        if maybe {
            s += st.copy() + "." + LowerTargets::union_local_kill() + "(), "
        }

        var *raw? = strip_parens(n->rhs)
        var *il?  = dyn_cast<InitListExpr>(n->rhs)
        var t     = ")"
        var place = "::new (static_cast<void*>(" + LowerTargets::address_of(
            obj,
        ) + "), ::" + LowerTargets::union_local_place() + "{}) "
        // Clang names the place of a check that fails by the tokens of its call,
        // and one that claims a byte of the file can walk to a later line
        var was = self._cg->out()->is_unanchored()
        if self._ul_decl[r]->slot_type == SlotType::Instance {
            var into = if (taken) => (LowerTargets::union_local_taken())
                       else => LowerTargets::union_local_kept()
            self._cg->out()->unanchored(true)
            self._cg->out()->spell(
                n->range,
                s + st + "." + into + "(" + place + "auto(",
            )

            self._cg->out()->unanchored(was)

            self._value(n->rhs, n->lhs->type_)
            self._cg->out()->spell(n->range, ")))")
            return
        }

        if raw != &null && il == &null && raw_ordered(raw) {
            // no prvalue has its fields run in the order written: each is
            // built in the storage, under the flags _raw_temps declared
            var it = self._rt_row.find(raw as usize as u64)
            if it == self._rt_row.end() {
                self._ice(
                    n->range,
                    "EmitIR: an initializer built in the order written is assigned to storage with no flags declared for it; _raw_temps scans each statement for one",
                )
            }

            self._cg->out()->spell(n->range, s)
            self._raw_build(
                unwrap!(raw),
                obj,
                self._rt_store[it->second as usize].copy() + "_b",
            )

            t = "void()"
        } else if il != &null && isa_and_present<FixedArrayType>(canon_unqual(n->lhs->type_)) {
            // no cast builds an array, and an array `new` may ask for more
            // than its elements: the storage's own union, built around it
            self._cg->out()->spell(
                n->range,
                s + place + "::" + LowerTargets::union_local() + "<decltype(" + obj + ")>{",
            )

            self._init_list(unwrap!(il), true)
            t = "}"
        } else {
            var ty   = "decltype(" + obj + ")"
            var same = self._ul_decl[r]->slot_type == SlotType::Same
            if same {
                s += "::" + LowerTargets::same_type() + "<" + ty + ">("
                ty = "auto"
                t  = "))"
            }

            self._cg->out()->unanchored(was || same)
            self._cg->out()->spell(n->range, s + place + ty + "(")
            self._cg->out()->unanchored(was)

            self._value(n->rhs, n->lhs->type_)
        }

        if self._ul_decl[r]->dtor_mode == LocalDtor::Flagged {
            t += ", " + st + ".live = true"
        }

        if self._stmt_node == n {
            t += ", void())"
        } else {
            t = LowerTargets::before(t) + obj + ")"
        }

        self._cg->out()->spell(n->range, t)
    }

    /// `e as T&&` where `e` fills storage that an instance types: the object
    /// as an rvalue of its own type. False for any other `e`
    prot fn _taken_fill(self, e: *Expr?) -> bool {
        var *a? = dyn_cast_if_present<AssignOperatorExpr>(strip_parens(e))
        var *ni? = if (a != &null) => (dyn_cast<NamedIdentExpr>(a->lhs)) else => &null
        var r = if (ni != &null) => (self._ul_use(ni->resolved_decl)) else => usize::MAX
        if r == usize::MAX || self._ul_decl[r]->slot_type != SlotType::Instance {
            return false
        }

        self._remake(unwrap!(a), true)
        return true
    }

    prot fn _decl(self, n: *DeclStmt) {
        if is_null_addr(n->decl) {
            self._ice(n->range, "EmitIR: DeclStmt with no decl")
        }

        match n->decl->kind {
            case DeclKind::VariableDecl {
                // A local S_post reads is its slot's first assignment.
                if self._slot_of(n->decl, false) != usize::MAX {
                    var dm = cast<VariableDecl>(n->decl)->dtor_mode
                    if dm == LocalDtor::Elided || dm == LocalDtor::Flagged {
                        self._ice(
                            n->range,
                            "EmitIR: a split constructor's carried local cannot take union storage; LocalDisposition gave it an ending mode",
                        )
                    }

                    self._slot_local_init(cast<VariableDecl>(n->decl))
                } else if cast<VariableDecl>(n->decl)->never_built {
                    // nothing builds it and nothing may name it: no storage,
                    // so no default construction and no destructor run
                    return
                } else {
                    self._var_decl(cast<VariableDecl>(n->decl))
                }
            }

            // A `fn`, class or enum the user wrote here was hoisted to
            // namespace scope (Speller::is_hoisted_local): emit_tu defines
            // it there, and nothing of it stays in the body.
            default {
                if Speller::is_hoisted_local(n->decl) {
                    return
                }

                // An alias has no C++ entity: every use is spelled through
                // its canonical, as a file-scope one's is (emit()).
                if n->decl->kind == DeclKind::TypeAliasDecl {
                    return
                }

                if n->decl->kind == DeclKind::StructDecl {
                    self._local_record(cast<StructDecl>(n->decl))
                } else {
                    var *sdc? = n->decl->semantic_dc
                    var scope_s = if (sdc == &null) => ("no semantic scope")
                                  else => f"semantic scope kind {((sdc->dc_kind as u8) as u32)}"
                    self._ice(
                        n->range,
                        f"EmitIR: a statement-scope {to_string(n->decl->kind)} that is neither hoisted nor a lowering's record ({scope_s}, implicit={n->decl->is_implicit})",
                    )
                }
            }
        }

        self._cg->out()->synth_at_end(n->range, clang::tok::semi)
    }

    /// `[const|static|constexpr] TYPE name [= init]`; no trailing `;`.
    /// After X `type_` is never null on a checked tree; `auto` is the
    /// pre-X fallback and is a bug if it ever prints for real code.
    prot fn _var_decl(self, n: *VariableDecl) {
        if n->kind == DeclKind::RecoveryDecl {
            self._ice(n->range, "EmitIR: poisoned VariableDecl reached codegen")
        }

        if n->frame_for != &null {
            self._frame_storage(n)
            return
        }

        // A `try`'s raw slot (PanicLowering): storage only, built by a
        // SlotPut and read once by a SlotTake. No initializer: nothing is
        // built until a failing site builds it.
        if n->raw_slot {
            if n->type_ == &null || n->init != &null {
                self._ice(
                    n->range,
                    "EmitIR: a raw slot with no type or with an initializer; PanicLowering mints neither",
                )
            }

            self._cg->out()->spell(
                n->name.range,
                "::" + LowerTargets::raw_slot() + "<" + self._spell._type(
                    n->type_,
                ) + ">",
            )

            self._local_ref(n, n->name)
            return
        }

        // A lowering's bound place (a forwarding reference to it) or a local
        // of a deduced type.
        if n->place_ref || n->auto_copy {
            if n->init == &null {
                self._ice(
                    n->range,
                    "EmitIR: a bound place with no initializer; SequenceLowering always gives one",
                )
            }

            var sc = if (n->storage == StorageClass::Static || n->is_thread) => ("static ")
                     else => ""
            if n->is_thread {
                sc += "thread_local "
            }

            self._cg->out()->spell(
                n->name.range,
                sc + if (n->place_ref) => ("auto&&") else => "auto",
            )

            self._local_ref(n, n->name)
            self._cg->out()->spell(n->name.range, " = (")
            self.emit(unwrap!(n->init))
            self._cg->out()->spell(n->name.range, ")")
            return
        }

        // A binder or a bound value whose mode its instance decides
        // (VariableDecl::borrow_inst, snap_inst): a copy or a reference to
        // const, per instance.
        if (n->borrow_inst || n->snap_inst) && n->init != &null && n->type_ != &null {
            // A binder that takes its payload (moves_payload) copies where it
            // can, and elsewhere is an rvalue reference to the payload, which
            // `return x` moves.
            var takes = n->borrow_inst && n->moves_payload
            var alias = if (takes) => (LowerTargets::take_type())
                        else => (LowerTargets::binder_type())
            var t = "::" + alias + "<" + self._spell._type(n->type_) + ">"
            self._cg->out()->spell(n->name.range, t.copy())
            self._local_ref(n, n->name)
            var open = if (takes) => (" = static_cast<" + t + ">(") else => (string(" = ("))
            self._cg->out()->spell(n->name.range, open)
            self.emit(unwrap!(n->init))
            self._cg->out()->spell(n->name.range, ")")
            return
        }

        if self._generic_closure_local(n) {
            return
        }

        if n->dtor_mode != LocalDtor::Scope && self._union_local_decl(n, self._for_init == n) {
            return
        }

        if n->dtor_mode == LocalDtor::Scope && self._direct_closure(n) {
            return
        }

        // `@align(N)` on a local: GNU `aligned` leads the declaration.
        var la = AttrFacts::decl_align_attr(
            n,
            self._cg->ctx->tcm->get_imm_table_for_fid(self._owning_fid()),
        )

        if la.size() > 0 {
            self._cg->out()->spell(n->name.range, la)
        }

        // `const p: *T` freezes the pointer: its `const` follows the `*`
        // (after the type, below); a leading one would be the pointee's.
        var ptr_const = n->storage == StorageClass::Const && Speller::is_pointer(n->type_)
        match n->storage {
            case StorageClass::Const {
                if !ptr_const {
                    self._cg->out()->kw_const(n->name)
                }
            } case StorageClass::Static {
                self._cg->out()->kw_static(n->name)
            } case StorageClass::Eval {
                self._cg->out()->kw_constexpr(n->name)
            }
            default { }
        }

        // A function-local `thread` is `static thread_local`: one instance
        // per thread that keeps its value across calls (variables.mdx).
        // Left as plain `static`, every thread would share it.
        if n->is_thread {
            self._cg->out()->kw_thread_local(n->name)
        }

        // `static const x` (either order): the const is the binding's, so
        // C++ gets `static const T x`, which is what a const local would add.
        if n->const_binding {
            self._cg->out()->kw_const(n->name)
        }

        var c: *Type? = null
        if n->type_ != &null && unwrap!(n->type_)->canonical != &null {
            c = canon_unqual(unwrap!(n->type_)->canonical)
        }

        // A pointer to an array is `T (*name)[N]` (SequenceLowering binds an
        // array place by address), and a reference to one `T (&name)[N]` (a
        // match binding of an array payload): the name is inside that
        // declarator too.
        var to: *Type? = null
        if c != &null && c->kind == TypeKind::PointerType {
            to = canon_unqual(cast<PointerType>(c)->pointee)
        } else if c != &null && c->kind == TypeKind::CXXLValueRefType {
            to = canon_unqual(cast<CXXLValueRefType>(c)->referee)
        }

        var to_array = to != &null && to->kind == TypeKind::FixedArrayType
        if c != &null && (c->kind == TypeKind::FixedArrayType || to_array) {
            // `T name[N]`: the name sits inside the declarator.
            var nm = self._local_name(n)
            var ds = if (ptr_const) => (self._spell.const_decl(n->type_, nm))
                     else => self._spell.decl(n->type_, nm)
            self._cg->out()->spell(n->name.range, ds)
        } else {
            // Deduced from a duck chain: `auto` is the type, the instance's.
            if Speller::is_unit(n->type_) {
                self._cg->out()->spell(n->name.range, Speller::unit_spelling())
            } else if n->type_ == &null && n->init != &null && self._duck_rooted_expr(n->init) {
                self._cg->out()->kw_auto(n->name)
            } else if n->type_ == &null {
                // A refused initializer is why there is no type
                if n->init != &null && unwrap!(n->init)->is_poisoned() {
                    self._refused(unwrap!(n->init))
                }

                var nm = self._cg->ctx->get_spelling(n->name)
                self._cg->ctx->diag_sink.report(
                    DiagCode(DiagID::I011W),
                    n->name.range.start,
                    f"internal: '{nm}' reached codegen with no inferred type; This is a compiler bug; please report it with the source that triggered it",
                ).first(n->name.range)->emit()
                self._cg->out()->kw_auto(n->name)
            } else if unwrap!(n->type_)->range.is_valid() && !self._spell.names_hidden_member(n->type_) {
                self.emit(unwrap!(n->type_))
            } else {
                // An inferred or written type that names a C++ class's
                // private/protected member type is spelled `auto` there.
                self._spell.auto_hidden = true
                var ts = self._spell._type(n->type_)
                self._spell.auto_hidden = false
                self._cg->out()->spell(n->name.range, ts)
            }

            if ptr_const {
                self._cg->out()->kw_const(n->name)
            }

            self._local_ref(n, n->name)
        }

        self._var_init(n, c)
    }

    /// A record declared in a function body: FinallyLowering's scope guard.
    /// `struct N { T* a; ~N() { body } }`, the destructor's body IN the
    /// class: a local class's members can be defined nowhere else
    /// ([class.local]), so invariant 12 does not reach here: the whole
    /// struct is body text already. Nothing is planned for it (EmitPlan
    /// skips function-scope records), Speller names it by leaf, and every
    /// member is public: Kairo visibility is AccessCheck's. Only the shape
    /// the lowering mints is accepted: plain fields and one `op delete`.
    priv fn _local_record(self, n: *StructDecl) {
        var d: *Decl = n
        var at       = Speller::at(d)
        var nm       = self._spell.leaf(d)
        self._cg->out()->spell(at, "struct " + nm + " {")
        for var i: usize = 0; i < n->fields.size(); ++i {
            var *f = n->fields[i]
            if is_null_addr(f) {
                continue
            }

            if f->is_static() || f->init != &null {
                self._ice(
                    f->range,
                    "EmitIR: a function-scope record with a static or initialized field; FinallyLowering mints neither",
                )
            }

            var fd = if (Speller::field_overlap(f)) => (self._spell.overlap_field_decl(
                         f,
                         i,
                         d,
                     ))
                     else => self._spell.decl(f->type_, self._spell.leaf(f))
            self._cg->out()->spell(f->name.range, fd + ";")
        }

        var zo = self._spell.field_offsets(d, n->fields)
        if zo.size() > 0 {
            self._cg->out()->spell(at, zo)
        }

        for var i: usize = 0; i < n->methods.size(); ++i {
            var *m = n->methods[i]
            if is_null_addr(m) {
                continue
            }

            if !m->is_operator
                || m->op_token.size() == 0
                || m->op_token[0].kind != TokenKind::KwFinally
                || m->body_kind != FnBodyKind::Block {
                self._ice(
                    m->range,
                    "EmitIR: a function-scope record with a member that is not a destructor with a body; FinallyLowering mints only that",
                )
            }

            self._cg->out()->spell(Speller::at(m), "~" + nm + "()")
            self._body(m, &null)
        }

        self._cg->out()->spell(at, "}")
    }

    /// `= init` for a variable whose declarator is already out; `c` is its
    /// unqualified canonical, or null.
    priv fn _var_init(self, n: *VariableDecl, c: *Type?) {
        // InitElision proved every element is written before any is read
        if n->init == &null && n->init_elided {
            return
        }

        // `var x: T` is default-constructed (InitCheck proved T has one):
        // `T x{}` value-initializes: a number or pointer to zero, an array
        // element-wise, a record through its default constructor. A bare
        // `T x;` would leave a local scalar indeterminate. A record `{}`
        // cannot build (an aggregate with an explicit-default member) takes
        // `= T()`, the same value-initialization.
        if n->init == &null {
            var vi = self._spell.default_init(n->type_)
            if vi.size() > 0 {
                self._cg->out()->spell(n->name.range, " = " + vi)
                return
            }

            self._cg->out()->synth_at_end(n->name.range, clang::tok::l_brace)
            self._cg->out()->synth_at_end(n->name.range, clang::tok::r_brace)
            return
        }

        self._cg->out()->synth_at_end(n->name.range, clang::tok::equal)
        var ev = n->is_eval() as u32
        self._eval_ctx += ev
        var *il? = dyn_cast_if_present<InitListExpr>(n->init)
        if il != &null && c != &null && c->kind == TypeKind::FixedArrayType {
            self._init_list(il, true) // a declarator's initializer: the one place bare braces are legal.
        } else {
            self._value(n->init, n->type_)
        }

        self._eval_ctx -= ev
    }

    /// A namespace-scope variable's definition, in its module's wrapper:
    /// `[constexpr] T const x = init;`. The declarator is Speller::global_var,
    /// the same text the interface's `extern` declaration used, so the two
    /// agree and a `const` keeps the external linkage that prior `extern`
    /// gave it. Definitions come in source order, which is C++'s dynamic
    /// initialization order within a TU: `B = A + 1` after `A` sees it set.
    prot fn _global_var(self, n: *VariableDecl) {
        if self._in_pch(n) { // an eval binding the PCH defines.
            return
        }

        var d:   *Decl = n
        var wrap       = self._open_ns(d, Speller::at(d))
        self._global_var_def(n)
        self._close_ns(n->range, wrap)
    }

    /// _global_var's definition, written into a wrapper the caller opened
    /// (_eval_vars shares one among a run of bindings).
    prot fn _global_var_def(self, n: *VariableDecl) {
        if n->type_ == &null {
            self._ice(
                n->range,
                "EmitIR: namespace-scope variable with no type reached codegen; X gate failure",
            )
        }

        var d: *Decl = n
        var at       = Speller::at(d)
        // `inline` (Compiler/Spec/Eval.md#eval-bindings): every TU that reads an eval binding
        // writes this same definition (EmitPlan::visible_eval_vars), since
        // an `extern const` is no constant expression to an importer.
        var head = if (n->is_eval()) => ("inline constexpr ")
                   else => (if (self._spell.header_copy(n)) => ("inline ") else => "")
        var c: *Type? = null
        if unwrap!(n->type_)->canonical != &null {
            c = canon_unqual(unwrap!(n->type_)->canonical)
        }

        var *saved? = self._cur_global
        self._cur_global = n
        // Built field by field (SequenceLowering::_raw_global): the thunk
        // builds the object as written in the storage's member, the
        // storage's constructor runs it as its dynamic initialization, at
        // this point of the file's order, and its destructor ends it as any
        // global's. The variable is a reference bound to the member, a
        // constant initializer, so a read before the build sees the
        // storage zeroed, as it would see any global:
        //   void __kairo_ginit_x(T &__k_go) { { bool __k_b[N]; (..); } }
        //   static ::__kairo_ug<T> __k_gs_x{&__kairo_ginit_x};
        //   T &x = __k_gs_x.v;
        if Speller::raw_global(n) {
            var leaf  = self._spell.leaf(d)
            var store = LowerTargets::union_global_store(leaf)
            self._cg->out()->spell(at, self._spell.ginit_decl(n) + " {")
            self._raw_build_stmt(
                unwrap!(n->init),
                LowerTargets::union_global_obj(),
            )

            self._cg->out()->spell(at, "}")
            self._cg->out()->brk()
            self._cg->out()->spell(
                at,
                // `@init_priority`'s mark goes on the storage: its
                // constructor is the dynamic initialization.
                AttrFacts::init_priority_attr(d) + "static ::" + LowerTargets::union_global() + "<" + self._spell._type(
                    n->type_,
                ) + "> " + store + AttrFacts::link_section_attr(d) + "{&" + LowerTargets::global_init_thunk(leaf) + "};",
            )

            self._cg->out()->brk()
            self._cg->out()->spell(
                at,
                self._spell.global_var(n) + " = " + store + "." + LowerTargets::union_local_obj(),
            )

            self._cur_global = saved
            self._cg->out()->synth_at_end(n->range, clang::tok::semi)
            return
        }

        // An initializer that reaches a private member is checked by C++ in
        // the variable's context, which no record can befriend: it becomes
        // the body of a thunk its file's records do befriend
        // (GlobalInitReach, FileFriends::globals), and the variable calls it.
        if GlobalInitReach::needs_thunk(&self._spell, n) {
            self._cg->out()->spell(at, self._spell.ginit_decl(n) + " { return")
            var ev = n->is_eval() as u32
            self._eval_ctx += ev
            if n->init != &null {
                self._value(n->init, n->type_)
            } else {
                self._cg->out()->spell(
                    at,
                    " " + self._spell.value_init(n->type_),
                )
            }

            self._eval_ctx -= ev
            self._cg->out()->spell(at, "; }")
            self._cg->out()->brk()
            self._cg->out()->spell(
                at,
                head + self._spell.global_var(n) + " = " + LowerTargets::global_init_thunk(
                    self._spell.leaf(d),
                ) + "()",
            )

            self._cur_global = saved
            self._cg->out()->synth_at_end(n->range, clang::tok::semi)
            return
        }

        self._cg->out()->spell(at, head + self._spell.global_var(n))
        var saved_ns = self._ns_init
        self._ns_init = true
        self._var_init(n, c)
        self._ns_init    = saved_ns
        self._cur_global = saved
        self._cg->out()->synth_at_end(n->range, clang::tok::semi)
        // Compiler/Spec/Eval.md#deferred-conditions: an `eval if` was decided on this constant's value as
        // Sema read it; clang computing another fails here, not silently.
        var pin = decl_fold_pin(d)
        if pin.size() > 0 {
            self._cg->out()->spell(
                at,
                "static_assert(" + self._spell.leaf(
                    d,
                ) + " == " + pin + ", \"EVAL.md 4.2b: an eval if was decided on this constant; Kairo's type facts and clang disagree on its value\");",
            )
        }
    }

    /// A local's C++ name: its own, or for one that shadows a visible local
    /// of the same name (VariableDecl::rebind) a name of its own, so C++
    /// neither sees a redefinition nor reads the new binding in the
    /// initializer that still names the old one.
    prot fn _local_name(self, d: *Decl?) -> string {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        if p != &null {
            return self._spell.param_name(unwrap!(p), self._owning_fid())
        }

        var nm  = self._spell.tok_name(decl_name_tok(d), self._owning_fid())
        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v != &null && v->rebind > 0 {
            return LowerTargets::rebound_local(nm, v->rebind)
        }

        return nm
    }

    /// `t`, a declaration or use of local `d`, spelled as _local_name. A
    /// use of a `_` parameter is one a lowering wrote (a where-dispatcher's
    /// forward): the source cannot read it.
    prot fn _local_ref(self, d: *Decl?, t: Token) {
        var *v? = dyn_cast_if_present<VariableDecl>(d)
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        var own = if (p != &null) => (self._spell.is_discard_param(unwrap!(p), self._owning_fid()))
                  else => (v != &null && v->rebind > 0)
        if !own {
            self._name(t)
            return
        }

        self._cg->out()->create_ident(t.range, self._local_name(d))
    }
}
