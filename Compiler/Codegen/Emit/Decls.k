/// --- The Kairo Project ------------------------- Codegen/Emit/Decls.k --- ///
///
///   EmitIR, part: definitions. A declaration's body and the out-of-line
///   head it hangs off: free functions and extension members, methods in their
///   record's scope, foreign template and `inline` bodies, the forwarders of a
///   split subscript, eval field thunks, and the namespace wrappers each sits in.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::DeclContext
import AST::DeclFacts::{
    decl_extension_of,
    decl_fields,
    decl_fold_pin,
    decl_generic_params,
    decl_methods,
    eval_assert_of,
    fn_body_is_template,
}
import AST::Kind::DeclKind::{
    DeclKind,
    to_string,
}
import AST::Kind::ExprKind::to_string
import AST::Kind::StmtKind::to_string
import AST::Kind::TypeKind::to_string
import AST::LangItems::{
    HandlerKind,
    LangMembers,
    LowerTargets,
    entry_point_name,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FFIBlockDecl,
    FieldDecl,
    FieldFold,
    FnBodyKind,
    FunctionDecl,
    InterfaceDecl,
    ModuleDecl,
    SpecKind,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
    VisibilityGroupDecl,
}
import AST::Node::Statements::CompoundStmt
import AST::OperatorFacts::OperatorFacts
import Codegen::Emit::Ctors
import Codegen::Emit::EmitIR::{
    BodyMark,
    EmitIR,
    EmitPass,
}
import Codegen::Emit::Exprs
import Codegen::Emit::Locals
import Codegen::Emit::Push
import Codegen::Emit::Stmts
import Codegen::Plan::Visitors::{
    EarlyNeeds,
    generator_yields_address,
}
import Codegen::Spell::Spell::Speller
import Diagnostic::Code::DiagCode
import Diagnostic::NoteText::declared_here
import Diagnostic::Registry::DiagID
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

extend EmitIR {
    /// For a body whose frame holds storage that may be 0 bytes
    /// (FunctionDecl::dynamic_frame, a closure's likewise): vla-bound is not
    /// checked in it, with or without a sanitizer on.
    prot static fn _frame_attr(dynamic: bool) -> string {
        if !dynamic {
            return ""
        }

        // GNU spelling: it follows fn_attrs' __attribute__ words, where a
        // [[...]] would attach to the return type
        return "__attribute__((no_sanitize(\"vla-bound\"))) "
    }

    /// # Declarations

    fn emit(self, d: *Decl?) {
        if d == &null {
            kairo::std::ice_fail("EmitIR: null decl reached codegen")
        }

        if d->kind == DeclKind::RecoveryDecl {
            self._ice(
                d->range,
                "EmitIR: poisoned decl reached codegen; sema gate failure",
            )
        }

        if d->is_poisoned() {
            return
        }

        // The eval pass reaches free functions and records' compile-time
        // methods (_record_bodies), through modules and visibility groups
        // (emit_tu): the eval bindings defined after it call them.
        if self._pass != EmitPass::Runtime {
            if d->kind == DeclKind::FunctionDecl {
                // An out-of-line `eval fn C::f` is C's: its record's pass
                // writes it (_record_bodies). Marked done on this path, that
                // pass skips it and nothing defines it.
                if self._compile_time(cast<FunctionDecl>(d))
                    && self._pass != EmitPass::EvalRecords
                    && !self._done(cast<FunctionDecl>(d))
                    && Speller::member_owner(cast<FunctionDecl>(d)) == &null {
                    self._mark_done(cast<FunctionDecl>(d))
                    self._needs_first(cast<FunctionDecl>(d))
                    self._free_fn(cast<FunctionDecl>(d), &null)
                }

                return
            }

            if d->kind == DeclKind::ExtensionDecl {
                if self._pass == EmitPass::EvalFree {
                    self._extension_bodies(cast<ExtensionDecl>(d))
                }

                return
            }

            var rec = d->kind == DeclKind::ClassDecl
                || d->kind == DeclKind::StructDecl
                || d->kind == DeclKind::UnionDecl
            if d->kind != DeclKind::ModuleDecl
                && d->kind != DeclKind::VisibilityGroupDecl
                && d->kind != DeclKind::FFIBlockDecl
                && !rec {
                return
            }

            if rec && self._pass != EmitPass::EvalRecords {
                return
            }
        } else if d->kind == DeclKind::FunctionDecl
            && self._compile_time(cast<FunctionDecl>(d))
            && self._done(cast<FunctionDecl>(d)) {
            return
        }

        match d->kind {
            case DeclKind::FunctionDecl {
                if Speller::defines_foreign(cast<FunctionDecl>(d)) {
                    self._foreign_def(cast<FunctionDecl>(d))
                    return
                }

                self._free_fn(cast<FunctionDecl>(d), &null)
            } case DeclKind::ClassDecl {
                self._record_bodies(d)
            } case DeclKind::StructDecl {
                self._record_bodies(d)
            } case DeclKind::UnionDecl {
                self._record_bodies(d)
            } case DeclKind::EnumDecl {
                return
            } case DeclKind::TypeAliasDecl {
                return
            } case DeclKind::InterfaceDecl {
                return
            } case DeclKind::ModuleDecl {
                var *dc = cast<ModuleDecl>(d)
                for var i: usize = 0; i < dc->dc_decls.size(); ++i {
                    self.emit(*dc->dc_decls.get(i))
                }
            } case DeclKind::VisibilityGroupDecl {
                var *g = cast<VisibilityGroupDecl>(d)
                for var i: usize = 0; i < g->members.size(); ++i {
                    self.emit(g->members[i])
                }
            } case DeclKind::FFIBlockDecl {
                // `ffi "c" { ... }` groups top-level declarations, each stamped
                // with the block's linkage (imports.mdx): emitted as if each
                // had been written with its own `ffi "c"`.
                var *fb = cast<FFIBlockDecl>(d)
                for var i: usize = 0; i < fb->body.size(); ++i {
                    if !is_null_addr(fb->body[i]) {
                        self.emit(fb->body[i])
                    }
                }
            } case DeclKind::EvalBlockDecl {
                // An `eval assert` at file scope or in a module: in its
                // namespace, among the bodies, so after every definition the
                // interface wrote and what it names is complete. A type
                // body's is the record's (InterfaceEmitter::_eval_asserts);
                // every other carrier is compile-time only.
                var *sa? = eval_assert_of(d)
                if sa == &null {
                    return
                }

                var at   = Speller::at(d)
                var wrap = self._open_ns(d, at)
                self.emit(unwrap!(sa) as *Stmt)
                self._close_ns(at, wrap)
            } case DeclKind::ProcedureMacroDecl {
                return // a use is refused in Sema (SC116E); an unused definition has no run-time form
            } case DeclKind::ExtensionDecl {
                self._extension_bodies(cast<ExtensionDecl>(d))
            } case DeclKind::VariableDecl {
                if self._marked(d, BodyMark::Hoisted) { // emit_tu wrote it, in dependency order.
                    return
                }

                self._global_var(cast<VariableDecl>(d))
            } default {
                self._ice(
                    d->range,
                    f"EmitIR: decl kind {to_string(d->kind)} has no body to emit",
                )
            }
        }
    }

    /// What compile-time body `f` needs DEFINED where it is written, written
    /// first, each with its own needs: the template bodies it calls (clang
    /// instantiates one only where its definition is already written, so
    /// `Box<i64>(4)` in an eval fn above Box's members leaves that instance
    /// without a body when a constant expression runs the fn), and what its
    /// eval locals evaluate (evaluated at f's definition). Each is marked
    /// done before its own needs are walked, so a cycle ends. Foreign bodies
    /// are already written (emit_tu); the rest keep their place.
    priv fn _needs_first(self, f: *FunctionDecl) {
        var n = EarlyNeeds()
        n.dispatch_decl(f)
        for var i: usize = 0; i < n.items.size(); ++i {
            var *g? = dyn_cast<FunctionDecl>(n.items[i])
            if g == &null || g == f || self._done(unwrap!(g)) {
                continue
            }

            var *gd    = unwrap!(g)
            var *ext?  = decl_extension_of(gd)
            var needed = fn_body_is_template(gd)
            for var k: usize = 0; k < n.const_items.size(); ++k {
                if n.const_items[k] == n.items[i] {
                    needed = true
                }
            }

            if !needed
                || !self._compile_time(gd)
                || self._eval_thunk(gd)
                || Speller::tu_of(gd) != self._cg->tu
                || (ext != &null && ext->gate != &null)
                || Speller::is_hoisted_local(gd)
                || Speller::ool_body_owner(gd) != &null {
                continue
            }

            self._mark_done(gd)
            self._needs_first(gd)
            var *owner? = Speller::member_owner(gd)
            if ext != &null || owner == &null {
                self._free_fn(gd, ext)
            } else {
                self._method(gd, owner)
            }
        }
    }

    /// The methods of an `extend` block: its compile-time ones in the eval
    /// pass, beside the free functions', since an eval binding or an eval
    /// field may call one; the rest in the runtime pass.
    priv fn _extension_bodies(self, x: *ExtensionDecl) {
        // A conditional block's bodies are emitted where a use brought its
        // scope into the plan (EmitPlan::visible_bodies), this file included;
        // never because the block is written here.
        if x->gate != &null {
            return
        }

        for var i: usize = 0; i < x->methods.size(); ++i {
            var *m = x->methods[i]
            if is_null_addr(m) || self._done(m) {
                continue
            }

            if self._pass != EmitPass::Runtime {
                if !self._compile_time(m) {
                    continue
                }

                self._mark_done(m)
                self._needs_first(m)
            }

            self._free_fn(m, x)
        }
    }

    /// The methods of a record, out of line, then its nested records'.
    priv fn _record_bodies(self, d: *Decl) {
        var methods = decl_methods(d)
        for var i: usize = 0; i < methods.size(); ++i {
            var *m = methods[i]
            if is_null_addr(m) {
                continue
            }

            // An out-of-line definition is in no member list: the in-class
            // declaration is, and the chain leads to the body.
            if !m->has_body() {
                var unsafe *def = m->definition()
                if def != &null && !def->is_poisoned() {
                    m = unsafe (def as *FunctionDecl)
                }
            }

            // Written in another file: that file's TU writes it (_free_fn).
            if Speller::ool_body_owner(m) != &null {
                continue
            }

            // The eval pass writes the compile-time ones; the second pass
            // the rest (emit).
            if self._done(m) {
                continue
            }

            if self._pass != EmitPass::Runtime {
                if !self._compile_time(m) {
                    continue
                }

                self._mark_done(m)
                self._needs_first(m)
            }

            self._method(m, d)
        }

        var *dc? = Speller::dc_of(d)
        if dc == &null {
            return
        }

        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if is_null_addr(nd) {
                continue
            }

            if isa<ClassDecl>(nd) || isa<StructDecl>(nd) || isa<UnionDecl>(nd) {
                self._record_bodies(nd)
            }
        }
    }

    /// One foreign template or inline body, in its owner's wrapper. The tokens live in
    /// the template's file; the sink maps every registered fid. A member
    /// goes out of line on its record (`f` is already the defining link);
    /// an extension member still needs its extension (the receiver
    /// parameter and the extension's template parameters).
    priv fn _visible_body(self, f: *FunctionDecl) {
        var *x? = decl_extension_of(f)
        if x != &null {
            self._free_fn(f, x)
            return
        }

        var *owner? = Speller::member_owner(f)
        if owner != &null {
            self._method(f, owner)
            return
        }

        self._free_fn(f, &null)
    }

    /// Open the wrapper InterfaceEmitter declared `d` in.
    /// The named namespace, plus an unnamed one nested in it for a decl with
    /// no linkage outside its file, never for an extension member, whose
    /// scope struct lives in the named one whatever its visibility. Returns
    /// how many braces to close.
    prot fn _open_ns(self, d: *Decl?, at: SourceRange) -> u32 {
        var n: u32 = 0
        var ns     = self._spell.ns_segments(d)
        if ns.size() > 0 {
            self._cg->out()->spell(
                at,
                "namespace " + self._spell.ns_join(ns) + " {",
            )

            n += 1
        }

        if Speller::is_anon(d) && decl_extension_of(d) == &null {
            self._cg->out()->spell(at, "namespace {")
            n += 1
        }

        return n
    }

    prot fn _close_ns(self, at: SourceRange, n: u32) {
        for var i: u32 = 0; i < n; ++i {
            self._cg->out()->spell(at, "}")
        }

        if n > 0 {
            self._cg->out()->brk()
        }
    }

    /// Whether a definition under template head `head` is spelled C++
    /// `inline`: every one is. An instance named in its home TU is an
    /// explicit instantiation there and `extern template` in every other
    /// TU, and an explicit instantiation declaration suppresses the implicit
    /// instantiation of a non-inline function only ([temp.explicit]/12).
    /// Inline, the importing TU still instantiates the body for its
    /// optimizer (an `available_externally` definition at -O1 and above)
    /// while the home TU's instantiation remains the one definition, so a
    /// generic called from another module is inlinable as a C++ template
    /// in a header is. An explicit specialization (`template <> `) is an
    /// ordinary function with one definition, which inline would let its
    /// home TU drop when nothing there calls it.
    fn _templated_inline(self, const head: string) -> bool {
        return !head.is_empty() && !head.starts_with("template <>")
    }

    /// A free function, or an extension member (`ext` non-null): the
    /// out-of-line definition of its scope's static member, receiver first
    /// (`void __kairo_ext_Vec::push(Vec* self, ...)`; no `static` out of line).
    priv fn _free_fn(self, n: *FunctionDecl, ext: *ExtensionDecl?) {
        // a member goes on to _method, which writes its own forms
        if ext == &null && Speller::member_owner(n) != &null {
            self._free_fn_form(n, ext)
            return
        }

        self._spell.each_form(&null, n, fn () { self._free_fn_form(n, ext) })
    }

    priv fn _free_fn_form(self, n: *FunctionDecl, ext: *ExtensionDecl?) {
        if !n->has_body() || AttrFacts::is_unavailable(n) {
            return
        }

        // Only in the function's own TU: an `inline` body is written into
        // every TU that imports it, and the C symbol must be defined once.
        var own      = Speller::tu_of(n) == self._cg->tu
        var c_symbol = ext == &null && own && self._spell.c_carried(n)
        if self._in_pch(n) {
            if c_symbol {
                self._c_symbol_def(n, Speller::at(n))
            }

            return
        }

        if n->body_kind != FnBodyKind::Block {
            self._unsupported_body(n)
            return
        }

        // A member reached the free path, a static one too: its record's TU
        // writes it (_record_bodies). Written here too, it is a second `make`
        // beside a free `fn make` of this file (redefinition). One written
        // in another file than its record's is this file's to write
        // (Speller::ool_body_owner).
        if ext == &null {
            var *owner? = Speller::member_owner(n)
            if owner != &null || n->is_method() {
                if owner != &null
                    && Speller::ool_body_owner(n) != &null
                    && Speller::tu_of(n) == self._cg->tu {
                    self._method(n, owner)
                }

                return
            }
        }

        var at        = Speller::at(n)
        var wrap: u32 = self._open_ns(n, at)

        // One merged list: the extension's parameters, then the member's.
        var head  = self._spell.template_head(n)
        var templ = self._templated_inline(head)
        // Spelled on the definition too, not left to the interface's
        // declaration: the definition alone must say what symbol it is.
        if ext == &null {
            head += self._spell.own_linkage(n)
        }

        // As the interface's declaration (a definition with no earlier
        // declaration is the function's first).
        head += self._spell.fn_attrs(n)
        self._cc_mark(n)

        head += EmitIR::_frame_attr(n->dynamic_frame)

        // `@export`: an `ffi "c"` function exported under its own name is
        // that symbol already, so the attributes go on it; any other gets a
        // forwarding definition after it (_export_def).
        var xname = if (ext == &null && own) => (AttrFacts::export_name(n)) else => ""
        var x_self = !xname.is_empty()
            && Speller::c_linkage(n).size() > 0
            && xname == self._spell.leaf(n)
        if x_self {
            head += LowerTargets::attr_export(xname, self._cg->opts.wasm)
        }

        // `inline` puts the body in the interface (EmitPlan::visible_bodies):
        // every TU that declares it defines it, its own TU included, with the
        // same text, and the linker keeps one. A template is C++ `inline`
        // too (_templated_inline).
        if n->is_inline() || templ {
            head += "inline "
        }

        // the definition repeats the interface's `consteval` / `constexpr`
        head += Speller::compile_time_kw(n)

        head += self._spell.declared_return(n)
        head += " "
        if ext != &null {
            head += self._spell.ext_scope_name(ext) + "::"
        }

        head += self._spell.decl_leaf(n)
        head += self._spell.spec_suffix(n) // `p<int>`: the specialization defined.
        head += "("
        head += self._params_text(n, ext)
        head += ")"
        if n->no_unwind {
            head += " noexcept"
        }

        if self._spell.line_body_elided(n) {
            self._cg->out()->spell(at, head + ";")
            self._close_ns(n->range, wrap)
            return
        }

        self._cg->out()->spell(at, head)

        self._terminating_body(n, ext, at)
        self._push_twin_free(n, ext, at)
        self._close_ns(n->range, wrap)
        if ext == &null && own && self._spell.is_entry(n) {
            self._entry_thunk(n, at)
        }

        self._deducing_def(
            n,
            ext,
            &null,
            n,
            (if (ext != &null) => (self._spell.ext_scope_name(unwrap!(ext))) else => ""),
            at,
        )

        if !xname.is_empty() && !x_self {
            self._export_def(n, xname, at)
        }

        if c_symbol {
            self._c_symbol_def(n, at)
        }
    }

    /// The C symbol of `n`, a carried `ffi "c"` function (Speller::
    /// c_carried) with a body: it takes and returns the records as C does
    /// and calls `n`. In the namespace the interface declares it in.
    priv fn _c_symbol_def(self, n: *FunctionDecl, at: SourceRange) {
        var wrap = self._open_ns(n, at)
        var rc   = self._spell.c_result_carrier(n)
        var s = "namespace " + LowerTargets::c_ns() + " { " + Speller::c_linkage(
            n,
        )

        s += if (n->is_noreturn) => ("[[noreturn]] ") else => ""
        s += self._spell.fn_attrs(n)
        s += if (rc.size() > 0) => (rc) else => self._spell.declared_return(n)
        s += " " + self._spell.decl_leaf(n) + "(" + self._params_text(
            n,
            &null,
            true,
        ) + ")"
        s += if (n->no_unwind) => (" noexcept ") else => " "
        s += self._spell.c_forward(n, self._spell.ns_qual(n), false) + " }"
        self._cg->out()->spell(at, s)
        self._close_ns(n->range, wrap)
        self._cg->out()->brk()
    }

    /// `n`'s parameters by name, as arguments.
    priv fn _param_args(self, n: *FunctionDecl) -> string {
        var args  = ""
        var first = true
        for var i: usize = 0; i < n->params.size(); ++i {
            var *p = n->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            if !first {
                args += ", "
            }

            first = false
            args += self._spell.param_name(p, Speller::fid_of(n))
        }

        return args
    }

    /// `f`'s body. A definition of a C function a header declares with no
    /// exception specification cannot say `noexcept` (C++ rejects the
    /// redeclaration), and inherits the header's nounwind, so a C++ exception
    /// reaching it would be undefined. The body runs in a `noexcept` lambda
    /// instead: the exception ends in std::terminate at this frame.
    priv fn _terminating_body(self, f: *FunctionDecl, ext: *ExtensionDecl?, at: SourceRange) {
        if !f->ffi_header_twin || f->no_unwind {
            self._body(f, ext)
            return
        }

        self._cg->out()->spell(
            at,
            "{ return [&]() noexcept -> " + self._spell.declared_return(f),
        )

        self._body(f, ext)
        self._cg->out()->spell(at, "(); }")
    }

    /// The definition of `f`'s deducing overload (Speller::
    /// deducing_overloads), after `f`'s own: every TU that has `f`'s body
    /// has the overload's. In namespaces of its own (`ns` names them): a
    /// header layout leaves out a chunk holding one definition whose
    /// declaration holds its line (TextSink::_mark_drops_), and two
    /// definitions in one chunk would keep both. One block each.
    priv fn _deducing_def(self,
                          f:          *FunctionDecl,
                          ext:        *ExtensionDecl?,
                          owner:      *Decl?,
                          ns:         *Decl?,
                          const qual: string,
                          at:         SourceRange) {
        var all = self._spell.deducing_overloads(f, ext, owner, qual, true)
        for var i: usize = 0; i < all.size(); ++i {
            var wrap = self._open_ns(ns, at)
            self._cg->out()->spell(at, all[i])
            self._close_ns(f->range, wrap)
        }
    }

    /// The program's entry, written in the TU of a file the command line
    /// names (Speller::is_entry): the global `int main` takes the arguments
    /// the file's `main` takes and calls it, `::ns::main`, which is an
    /// ordinary function of its module. A `main` with no result returns 0.
    priv fn _entry_thunk(self, n: *FunctionDecl, at: SourceRange) {
        var call = self._spell.ns_qual(n) + "(" + self._param_args(n) + ")"
        var body = "return static_cast<int>(" + call + ");"
        if self._spell.declared_return(n) == "void" {
            body = call + "; return 0;"
        }

        var head = "int " + entry_point_name() + "(" + self._params_text(
            n,
            &null,
        ) + ")"
        if n->no_unwind {
            head += " noexcept"
        }

        self._cg->out()->spell(at, head + " { " + body + " }")
        self._cg->out()->brk()
    }

    /// The C function `@export(xname)` asks for: `extern "C"`, so its
    /// symbol is `xname` unmangled (with the target's C prefix, where it has
    /// one), forwarding to `n` by its qualified name. Outside `n`'s
    /// namespaces: in an unnamed one the definition would have internal
    /// linkage. AttributeCheck admits only C parameter and return types,
    /// passed by value, so the parameters forward as they are.
    priv fn _export_def(self, n: *FunctionDecl, const xname: string, at: SourceRange) {
        var call = self._spell.ns_qual(n) + "(" + self._param_args(n) + ")"

        // An out-of-memory handler is one C function, `bool (size, align)`,
        // whichever of its two results the user's has: one that never
        // returns is called and nothing follows. No `return` of any `-> !`
        // callee: the forwarder is noreturn after a C declaration that says
        // so, and clang warns on a return statement in one.
        var ret = self._spell.declared_return(n)
        if n->is_noreturn && AttrFacts::handler_of(n) == HandlerKind::Oom {
            ret = "bool"
        }

        var s = "namespace " + LowerTargets::export_ns() + " { extern \"C\" "
        s += LowerTargets::attr_export(xname, self._cg->opts.wasm)
        s += ret + " " + xname + "("
        // No `noexcept`: a C declaration of the same function (an `ffi "c"`
        // one, a header's) has none, and the two must agree.
        s += self._params_text(n, &null) + ") { "
        s += if (n->is_noreturn) => ("") else => "return "
        s += call + "; } }"
        self._cg->out()->spell(at, s)
        self._cg->out()->brk()
    }

    /// `RET Owner::name(params) [const|noexcept] { body }`, inside the owner's wrapper.
    priv fn _method(self, m: *FunctionDecl, owner: *Decl?) {
        self._spell.each_form(owner, m, fn () { self._method_form(m, owner) })
    }

    priv fn _method_form(self, m: *FunctionDecl, owner: *Decl?) {
        // body-less method whose member specs are all its instances get:
        // the definition is the dispatch alone
        var only = !m->has_body() && Speller::dispatch_only(m, self._cg->instances)
        if !m->has_body() && !only {
            return
        }

        if AttrFacts::is_unavailable(m) {
            return
        }

        // With its eval field's definition (_eval_field_def), as the PCH's
        // stream wrote them.
        if self._in_pch(m) {
            return
        }

        if !only && m->body_kind != FnBodyKind::Block {
            self._unsupported_body(m)
            return
        }

        // The class declares it; a line file's companion defines none of
        // the file's own (Speller::line_body_elided).
        if self._spell.line_body_elided(m) {
            return
        }

        if m->ci_split > 0 {
            self._split_ctor(m, owner)
            return
        }

        var at   = Speller::at(m)
        var wrap = self._open_ns(owner, at)

        var head = self._spell.owner_template_head(owner)
        head += self._spell.template_head(m)
        var inl = m->is_inline() || self._templated_inline(head)
        head += self._spell.fn_attrs(m)
        head += EmitIR::_frame_attr(m->dynamic_frame)
        self._cc_mark(m)
        // Out of line, so the class definition stays the same bytes in every
        // TU (invariant 11); see _free_fn.
        if inl {
            head += "inline "
        }

        if m->is_eval() {
            head += "consteval "
        } // Compiler/Spec/Eval.md#eval-fn
        else if m->is_constexpr() {
            head += "constexpr "
        } // an eval class's field default (7b).

        var is_ctor = self._spell.leaf(m) == self._spell.leaf(owner)
        var nm      = self._spell.decl_leaf(m)
        // `op as` spells `operator T`; C++ gives a conversion no return type.
        // An extension's is a named static member with an ordinary one.
        var is_conv = m->is_operator
            && OperatorFacts::single_kind(m) == TokenKind::KwAs
            && decl_extension_of(m) == &null
        var qual = self._spell.owner_qual(owner)
        if is_ctor {
            // The qualifier spells the class's name, which is the
            // constructor's too: on the name it would take the byte the
            // constructor's own name is anchored on (TokenSink::_claim, one
            // exact token per byte), so the head up to it goes on the decl's
            // first byte, as the in-class declaration does
            // (InterfaceEmitter::_record_def). Clang's "constructor for 'X'
            // must explicitly initialize" lands on the name.
            head += qual + "::"
            var hat = at
            if m->range.is_valid() {
                hat = SourceRange::from_bounds(m->range.start, 1 as u32)
            }

            self._cg->out()->spell(hat, head)
            head = self._spell.leaf(owner)
        } else if nm.data()[0] == ('~' as u8) || is_conv {
            // A destructor or conversion definition takes no return type, and
            // leaf() has already spelled the `~` / `operator T`.
            head += qual + "::" + nm
        } else {
            head += self._spell.declared_return(m)
            head += " "
            head += qual + "::" + nm + self._spell.spec_suffix(m)
        }

        head += "("
        // The constructor that holds the body of a tagged transfer
        // constructor; the class defines the one callers name.
        if is_ctor && self._spell.tagged_transfer(m, owner) {
            head += Speller::transfer_tag() + ", "
        }

        head += self._params_text(m, &null)
        head += ")"
        if m->is_method() && m->is_const() {
            head += " const"
        }

        if m->no_unwind {
            head += " noexcept"
        }

        // The same clause as the in-class declaration's (InterfaceEmitter::
        // _method_decl), which C++ requires of an out-of-line definition.
        var mreq = self._spell.member_requires(m, owner)
        head += mreq
        self._cg->out()->spell(at, head)
        if is_ctor {
            self._mem_inits(m, owner, &unwrap!(m->body_block)->body, true)
        }

        self._req_in_head = mreq.size() > 0
        if only {
            self._cg->out()->spell(at, "{")
            self._member_spec_dispatch(m, at, true)
            self._cg->out()->spell(at, "}")
        } else {
            self._body(m, &null)
        }

        if !is_ctor {
            var tail = if (m->is_method() && m->is_const()) => (" const") else => ""
            self._push_twin_method(
                m,
                owner,
                at,
                self._spell.owner_qual(owner),
                tail + " noexcept" + mreq,
            )
        }

        self._req_in_head = false
        self._eval_field_def(m, owner, at)
        self._subscript_forwarder_def(m, owner, at)
        self._protocol_member_def(m, owner, at)
        self._close_ns(m->range, wrap)
        self._deducing_def(
            m,
            &null,
            owner,
            owner,
            self._spell.owner_qual(owner),
            at,
        )
    }

    /// The member specializations of class method `f`
    /// (Compiler/Spec/Generics.md#member-specializations), ahead of its own
    /// body: `if constexpr (<its arguments>) { return <its function>(this,
    /// args...); }` each, chained with `else`, the ones that fix both the
    /// class's and the method's arguments first. C++ cannot specialize a
    /// member template of a class template for every instance, so the method
    /// itself picks the body per instance; a C++ caller of `g.m<int>()` gets
    /// the same one.
    /// Two that both apply where neither fixes both (one fixes the method's
    /// arguments, the other the class's) are SC333E in the method's own TU.
    /// True when it wrote a branch: `f`'s own body then goes in the last
    /// `else`, since an instance a branch covers must not instantiate it.
    /// `only`: `f` has no body (Speller::dispatch_only), so that `else` is a
    /// static_assert, which an argument list no specialization covers
    /// instantiates.
    priv fn _member_spec_dispatch(self,
                                  f:    *FunctionDecl,
                                  at:   SourceRange,
                                  only: bool = false) -> bool {
        var specs: [*Decl]
        Speller::member_specs_of(f, &specs, self._cg->instances)

        if specs.is_empty() || f->semantic_dc == &null || unwrap!(f->semantic_dc)->dc_owner == &null {
            return false
        }

        var *cls?  = Speller::rep(unwrap!(f->semantic_dc)->dc_owner)
        var cgs    = decl_generic_params(cls)
        var fgs    = f->generic_params
        var cond_t = llvm::SmallVector<string, 8>()
        var cond_u = llvm::SmallVector<string, 8>()
        var calls  = llvm::SmallVector<string, 8>()
        for var i: usize = 0; i < specs.size(); ++i {
            var *s    = cast<FunctionDecl>(specs[i])
            var *ext? = decl_extension_of(specs[i])
            var *rt? = if (ext != &null
                                 && ext->target != &null
                                 && unwrap!(ext->target)->canonical != &null) => (dyn_cast_if_present<RecordType>(
                                 canon_unqual(unwrap!(ext->target)->canonical),
                             ))
                             else => (&null)
            if rt == &null {
                self._ice(
                    s->range,
                    "EmitIR: a member specialization whose extension has no record target",
                )
            }

            var fixed_t = decl_generic_params(ext).size() == 0
            var ct      = ""
            for var k: usize = 0; fixed_t && k < cgs.size() && k < unwrap!(rt)->args.size(); ++k {
                if ct.size() > 0 {
                    ct += " && "
                }

                ct += "__is_same(" + self._spell.tparam_name(
                    cgs[k],
                    cls,
                ) + ", " + self._spell.type_specifier(unwrap!(rt)->args[k]) + ")"
            }

            var cu = ""
            if s->spec_kind == SpecKind::Explicit {
                for var k: usize = 0; k < fgs.size() && k < s->spec_args.size(); ++k {
                    if cu.size() > 0 {
                        cu += " && "
                    }

                    cu += "__is_same(" + self._spell.tparam_name(
                        fgs[k],
                        f,
                    ) + ", " + self._spell.type_specifier(
                        s->spec_args[k]->canonical,
                    ) + ")"
                }
            }

            // Its template arguments: the extension's parameters are the
            // class's (`extend <T> G<T>`), its own the method's.
            var ta  = ""
            var tps = Speller::template_params(specs[i])
            if tps.size() > 0 {
                var names = llvm::SmallVector<string, 8>()
                if !fixed_t {
                    for var k: usize = 0; k < cgs.size(); ++k {
                        names.push_back(self._spell.tparam_name(cgs[k], cls))
                    }
                }

                if s->spec_kind != SpecKind::Explicit {
                    for var k: usize = 0; k < fgs.size(); ++k {
                        names.push_back(self._spell.tparam_name(fgs[k], f))
                    }
                }

                ta = "<"
                for var k: usize = 0; k < names.size(); ++k {
                    if k > 0 {
                        ta += ", "
                    }

                    ta += names[k]
                }

                ta += ">"
            }

            var args = ""
            if f->is_method() {
                args = "this"
            }

            var fid = Speller::fid_of(f)
            for var k: usize = 0; k < f->params.size(); ++k {
                var *p = f->params[k]
                if is_null_addr(p) || p->is_self {
                    continue
                }

                var nm = self._spell.param_name(p, fid)
                if args.size() > 0 {
                    args += ", "
                }

                args += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
            }

            cond_t.push_back(ct)
            cond_u.push_back(cu)
            calls.push_back(
                self._spell.qual_name(specs[i]) + ta + "(" + args + ")",
            )
        }

        // Overlap: one fixing only the method's arguments beside one fixing
        // only the class's, with none fixing both of theirs; or two alike.
        var home = Speller::fid_of(f) == self._cg->ctx->fid
        for var i: usize = 0; home && i < specs.size(); ++i {
            for var j: usize = 0; j < specs.size(); ++j {
                if i == j {
                    continue
                }

                var same = j > i && cond_t[i] == cond_t[j] && cond_u[i] == cond_u[j]
                var cross = cond_t[i].size() == 0
                    && cond_u[i].size() > 0
                    && cond_t[j].size() > 0
                    && cond_u[j].size() == 0
                if cross {
                    for var k: usize = 0; k < specs.size(); ++k {
                        if cond_t[k] == cond_t[j] && cond_u[k] == cond_u[i] {
                            cross = false
                        }
                    }
                }

                if !same && !cross {
                    continue
                }

                var nm = self._spell.tok_name(f->name, Speller::fid_of(f))

                self._cg->ctx->diag_sink.report(
                    DiagCode(DiagID::SC333E),
                    specs[j]->range.start,
                    f"two specializations of '{nm}' both apply to one instance and argument list, and neither fixes both: specialize that combination itself, with `fn <> {nm}<...>` in an extension of the instance",
                ).first(specs[j]->range)->note(
                    DiagCode(DiagID::SC333N),
                    specs[i]->range.start,
                    "the other specialization is here",
                )->child_first(specs[i]->range)->emit()
            }
        }

        var chained = false
        for var pass: usize = 0; pass < 2; ++pass {
            for var i: usize = 0; i < specs.size(); ++i {
                var full = cond_t[i].size() > 0 && cond_u[i].size() > 0
                if full != (pass == 0) {
                    continue
                }

                var cond = cond_t[i].copy()
                if cond_u[i].size() > 0 {
                    cond = if (cond.size() > 0) => (cond + " && " + cond_u[i])
                           else => cond_u[i].copy()
                }

                var kw = if (chained) => ("else if constexpr (") else => "if constexpr ("
                chained = true
                self._cg->out()->spell(
                    at,
                    kw + cond + ") { return " + calls[i] + "; }",
                )
            }
        }

        if !only {
            return chained
        }

        // dependent on a template param so only an uncovered instance trips it
        var dep = if (fgs.size() > 0) => (self._spell.tparam_name(fgs[0], f))
                  else => self._spell.tparam_name(cgs[0], cls)
        var nm = self._spell.tok_name(f->name, Speller::fid_of(f))
        self._cg->out()->spell(
            at,
            "else { static_assert(!__is_same(" + dep + ", " + dep + "), \"'" + nm + "' has no body and no specialization covers these arguments\"); }",
        )

        return chained
    }

    /// The `operator[]` forwarder to split subscript form `m`'s named member
    /// (Speller::subscript_forwarded; InterfaceEmitter declares it), here,
    /// beside `m`'s own definition: out of the class, where a by-value
    /// result or operand (`Slice<T>`, `Range<usize>`) is complete, and with
    /// `m`'s own inline-ness and owner template head, so it is wherever
    /// `m`'s definition is.
    priv fn _subscript_forwarder_def(self, m: *FunctionDecl, owner: *Decl?, at: SourceRange) {
        if !self._spell.subscript_forwarded(m) {
            return
        }

        var head = self._spell.owner_template_head(owner)
        if m->is_inline() || self._templated_inline(head) {
            head += "inline "
        }

        if m->is_constexpr() {
            head += "constexpr "
        }

        head += self._spell.declared_return(m) + " " + self._spell.owner_qual(
            owner,
        ) + "::operator[]("
        head += self._params_text(m, &null)
        head += ")"
        if m->is_const() {
            head += " const"
        }

        if m->no_unwind {
            head += " noexcept"
        }

        head += self._spell.member_requires(m, owner)
        var args = ""
        var fid  = Speller::fid_of(m)
        for var i: usize = 0; i < m->params.size(); ++i {
            var *p = m->params[i]
            if is_null_addr(p) || p->is_self {
                continue
            }

            var nm = self._spell.param_name(p, fid)
            if args.size() > 0 {
                args += ", "
            }

            args += "static_cast<decltype(" + nm + ")&&>(" + nm + ")"
        }

        self._cg->out()->spell(
            at,
            head + " { return " + self._spell.leaf(m) + "(" + args + "); }",
        )
    }

    /// The C++ protocol member over `m` (InterfaceEmitter::
    /// _protocol_members declares it): `begin()` over an iteration
    /// `op in` (Speller::range_begin_of), `data()` over a `c_ptr`
    /// (Speller::data_forwarded). Placed as _subscript_forwarder_def
    /// places its forwarder: beside `m`'s definition, where the generator
    /// type `begin()` keeps is complete.
    priv fn _protocol_member_def(self, m: *FunctionDecl, owner: *Decl?, at: SourceRange) {
        var begin = self._spell.range_begin_of(m)
        if !begin && !self._spell.data_forwarded(m) {
            return
        }

        var head = self._spell.owner_template_head(owner)
        if m->is_inline() || self._templated_inline(head) {
            head += "inline "
        }

        var cq   = if (m->is_const()) => (" const") else => ""
        var tail = "()" + cq + " noexcept { return "
        var q    = self._spell.owner_qual(owner) + "::"
        var call = "this->" + self._spell.leaf(m) + "()"
        if begin {
            var it = self._spell.range_iter_type(m, generator_yields_address(m))
            self._cg->out()->spell(
                at,
                head + it + " " + q + LangMembers::cxx_begin() + tail + it + "(" + call + "); }",
            )

            return
        }

        self._cg->out()->spell(
            at,
            head + self._spell.declared_return(
                m,
            ) + " " + q + LangMembers::cxx_data() + tail + call + "; }",
        )
    }

    /// A Kairo definition of a function C++ declares (`fn W::at`, `fn
    /// ns::f`; Speller::defines_foreign), at global scope in the C++
    /// declaration's own signature (Speller::foreign_head). Anything else
    /// would declare a second function beside the one C++ calls, and the C++
    /// declaration would stay undefined. The names are the definition's
    /// own, so the body reads them as written.
    priv fn _foreign_def(self, f: *FunctionDecl) {
        if !f->has_body() || self._in_pch(f) {
            return
        }

        var unsafe *cxx = f->first_decl()
        var        at   = Speller::at(f)
        var        nm   = Speller::foreign_name(f)

        // Nothing below can write these, and C++'s declaration would stay
        // undefined: the link fails naming a symbol, never this line.
        var gap = Speller::foreign_gap(f)
        if !gap.is_empty() {
            var b = self._cg->ctx->diag_sink.report(
                DiagCode(DiagID::SC116E),
                f->range.start,
                f"defining '{nm}' in Kairo is not yet supported: it is {gap}",
            )

            b.first(f->range, "write this definition in C++")
            b.note(DiagCode(DiagID::SC116N), cxx->range.start, declared_here())->child_first(
                cxx->range,
            )

            b.emit()
            return
        }

        if f->body_kind != FnBodyKind::Block {
            self._unsupported_body(f)
            return
        }

        self._cg->out()->spell(at, self._spell.foreign_head(f, nm))
        self._terminating_body(f, &null, at)
        self._cg->out()->brk()
    }

    /// `inline constexpr T const R::k = R::__kairo_init_k();` for the eval
    /// field whose consteval thunk `m` is, right after the thunk's body: a
    /// constant expression may call a consteval function only once it is
    /// defined, so InterfaceEmitter, which writes the other statics after
    /// the class, leaves this one here. The thunk is an eval fn, so its body
    /// (and with it this definition) is in every TU that sees the class.
    priv fn _eval_field_def(self, m: *FunctionDecl, owner: *Decl?, at: SourceRange) {
        if !m->is_eval() || !m->is_implicit {
            return
        }

        var fields = decl_fields(owner)
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || !f->is_eval() || f->init_fold != FieldFold::Thunk {
                continue
            }

            if f->init_thunk != m {
                continue
            }

            var q  = self._spell.owner_qual(owner)
            var nm = q.copy() + "::" + self._spell.leaf(f)

            var s = self._spell.owner_template_head(owner) + "inline constexpr const "
            s += self._spell.decl(f->type_, nm)
            s += " = " + q + "::" + self._spell.leaf(m) + "();"
            self._cg->out()->spell(at, s)
            // Compiler/Spec/Eval.md#deferred-conditions: the value an `eval if` was decided on (_global_var).
            var pin = decl_fold_pin(f)
            if pin.size() > 0 {
                self._cg->out()->spell(
                    at,
                    "static_assert(" + nm + " == " + pin + ", \"EVAL.md 4.2b: an eval if was decided on this constant; Kairo's type facts and clang disagree on its value\");",
                )
            }

            return
        }
    }

    /// Parameter text for a DEFINITION: names always, `self` only for an
    /// extension member (as the receiver pointer).
    prot fn _params_text(self,
                         f:        *FunctionDecl,
                         ext:      *ExtensionDecl?,
                         c_symbol: bool = false) -> string {
        var s     = ""
        var first = true
        for var i: usize = 0; i < f->params.size(); ++i {
            var *p = f->params[i]
            if is_null_addr(p) {
                continue
            }

            if p->is_self {
                if ext == &null {
                    continue
                }

                if !first {
                    s += ", "
                }

                first = false
                // An extension operator takes its receiver by reference (see
                // InterfaceEmitter::_params); _body rebinds `self` from it.
                s += self._spell.ext_receiver(f, ext)
                s += if (f->is_operator) => (" " + LowerTargets::ext_self())
                     else => " " + LowerTargets::ext_receiver_name()
                continue
            }

            if !first {
                s += ", "
            }

            first = false
            var carrier = if c_symbol => (self._spell.c_param_carrier(f, p)) else => ""
            if carrier.size() > 0 {
                s += carrier + " " + self._spell.param_name(
                    p,
                    Speller::fid_of(f),
                )

                continue
            }

            s += self._spell.param_decl(
                p,
                self._spell.param_name(p, Speller::fid_of(f)),
                &null,
                &null,
                f,
            )

            s += self._align_attr(f, p)
        }

        // The postfix `int` dummy, same rule as the declaration side.
        if Speller::op_is_postfix(f) {
            if !first {
                s += ", "
            }

            s += "int"
        }

        return s
    }

    prot fn _body(self, f: *FunctionDecl, ext: *ExtensionDecl?) {
        var *saved_fn?  = self._cur_fn
        var *saved_ext? = self._cur_ext
        var ul_mark     = self._ul_decl.size()
        self._cur_fn  = f
        self._cur_ext = ext
        // Opened here rather than through emit_block: an extension operator's
        // body starts with `X* self = &__kairo_self;`, so everything below it
        // (`self->v`, the receiver passed on) is the pointer form every
        // other extension member uses, and the body emits unchanged.
        var *b? = f->body_block
        if b == &null {
            self._ice(f->range, "EmitIR: null block reached codegen")
        }

        var blk: *CompoundStmt = unwrap!(b)

        self._cg->out()->open_block(blk->range)
        self._param_guards(f, blk->range)
        self._nonnull_params(f, blk->range)
        if ext != &null && f->is_operator {
            var pro = if (f->is_const()) => ("const ") else => ""
            // `[i32; 2]`'s pointer is `int (*self)[2]`: one type-specifier.
            pro += self._spell.type_specifier(
                ext->target,
            ) + "* " + LowerTargets::ext_receiver_name() + " = " + Speller::address_of(
                ext->target,
                LowerTargets::ext_self(),
            ) + ";"
            self._cg->out()->spell(blk->range, pro)
        }

        // The value predicates of the function's `requires` (Compiler/Spec/Eval.md#evaluation-model,
        // E10): asserted where C++ can evaluate them, per instance in a
        // template. EvalUsageChecking already refused a run-time one.
        var vps: [*Expr]
        if !self._req_in_head {
            if !self._spell.ext_preds_in_head(f) {
                Speller::extension_predicates(f, &vps)
            }

            if !self._spell.fn_preds_in_head(f) {
                Speller::value_predicates(f->requires_clause, &vps)
            }
        }

        for var i: usize = 0; i < vps.size(); ++i {
            self._cg->out()->spell(vps[i]->range, "static_assert(")
            self._eval_ctx += 1
            self.emit(vps[i])
            self._eval_ctx -= 1
            self._cg->out()->spell(
                vps[i]->range,
                ", \"requires clause of '" + self._spell.leaf(f) + "' not satisfied\");",
            )
        }

        // A bounded generic record's bounds, which its head cannot carry,
        // asserted where a value is made (Speller::ctor_bound_asserts).
        if self._is_ctor(f) {
            var cba = self._spell.ctor_bound_asserts(f)
            for var i: usize = 0; i < cba.size(); ++i {
                self._cg->out()->spell(blk->range, cba[i])
            }
        }

        var dispatched = ext == &null && self._member_spec_dispatch(f, blk->range)
        if dispatched {
            self._cg->out()->spell(blk->range, "else {")
        }

        var egen       = f->is_generator && f->is_eval()
        var saved_gens = self._ef_gens
        self._ef_gens = 0
        if egen {
            var *et? = self._yield_elem(f)
            if et == &null {
                self._ice(
                    f->range,
                    "EmitIR: an eval generator with no element type",
                )
            }

            self._cg->out()->spell(
                blk->range,
                "::" + LowerTargets::eval_buf() + "<" + self._spell._type(
                    et,
                ) + "> " + LowerTargets::eval_yield_buf() + ";",
            )
        }

        // A constructor's leading `Base::Base(self, ...)` calls went out as
        // its mem-initializers (_mem_inits).
        var from: usize = 0
        if self._is_ctor(f) {
            from = self._lead_base_inits(blk->body)
        }

        var dl = self._dynamic_layout_of(f)
        if dl != 0 {
            self._dynamic_layout_body(f, dl, blk)
            from = blk->body.size()
        }

        var saved_seq = self._pf_seq
        var saved_dc  = self._dc_decl.size()
        self._pf_seq = 0
        self._stmts(blk, from)
        self._pf_seq = saved_seq
        self._dc_leave(saved_dc)

        // A function is a coroutine only when its body holds a coroutine
        // keyword, and a generator with no `yield` (or only a bare `return`
        // the emitter already spelled `co_return`) may have none. X's
        // has_yield says which; EmitIR does not walk the body to find out.
        // A push form (Emit/Push.k) that reaches its end ran the whole
        // sequence.
        if self._twin {
            self._cg->out()->spell(blk->range, "return true;")
        } else if egen {
            self._cg->out()->spell(
                blk->range,
                "return " + LowerTargets::eval_yield_buf() + ";",
            )
        } else if f->is_generator && !f->has_yield {
            self._cg->out()->spell(blk->range, "co_return;")
        }

        if dispatched {
            self._cg->out()->spell(blk->range, "}")
        }

        self._ef_gens = saved_gens
        self._cg->out()->synth_at_end(blk->range, clang::tok::r_brace)
        self._ul_leave(ul_mark)
        self._cur_fn  = saved_fn
        self._cur_ext = saved_ext
    }

    /// 1 for the DynamicSize lang item, 2 for DynamicAlign, else 0
    /// (FunctionDecl::dynamic_layout, on the decl or its representative).
    priv fn _dynamic_layout_of(self, f: *FunctionDecl?) -> u8 {
        if f == &null {
            return 0
        }

        if f->dynamic_layout != 0 {
            return f->dynamic_layout
        }

        var *xf? = dyn_cast_if_present<FunctionDecl>(Speller::rep(f))
        if xf != &null {
            return xf->dynamic_layout
        }

        return 0
    }

    /// `__builtin_dynamic_size<T>(p)` / `_align`'s body, in place of the
    /// library's `sizeof T` / `alignof T`: the dynamic type's {size, align}
    /// through T's hidden `__kairo_layout()` when it has one (a Kairo class
    /// with a virtual destructor, InterfaceEmitter::_layout_virtual), else
    /// T's own. A polymorphic T without one would answer for the base, as a
    /// delete through it already destroys only the base: refused, here as
    /// in ConformanceChecking.
    priv fn _dynamic_layout_body(self, f: *FunctionDecl, which: u8, b: *CompoundStmt) {
        if f->params.size() != 1 || f->generic_params.size() != 1 || is_null_addr(f->params[0]) {
            self._ice(
                f->range,
                "EmitIR: a dynamic-layout intrinsic is not fn <T>(p: *T)",
            )
        }

        var p = self._spell.param_name(f->params[0], Speller::fid_of(f))

        var t = self._spell.tparam_name(f->generic_params[0], Speller::rep(f))

        var lv = LowerTargets::layout_virtual()
        var k  = if (which == 1) => ("0") else => "1"
        var kw = if (which == 1) => ("sizeof") else => "alignof"
        var nm = self._spell.leaf(f)
        self._cg->out()->spell(
            b->range,
            "if constexpr (requires { " + p + "->" + lv + "(); }) { return " + p + "->" + lv + "()[" + k + "]; }" + " else { static_assert(!__is_polymorphic(" + t + "), \"" + nm + ": T is polymorphic but has no virtual destructor, so the size of what p points at is unknown\");" + " return " + kw + "(" + t + "); }",
        )
    }

    priv fn _unsupported_body(self, f: *FunctionDecl) {
        match f->body_kind {
            case FnBodyKind::Expr {
                self._ice(
                    f->range,
                    "EmitIR: expression-bodied function; Lower/ must wrap it in a return block",
                )
            } case FnBodyKind::Default { // declared `= default`; nothing to define.
                return
            } case FnBodyKind::Delete {
                return
            } case FnBodyKind::Virtual {
                return
            } default {
                return
            }
        }
    }
}
