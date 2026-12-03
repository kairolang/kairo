/// --- The Kairo Project ----------------------- Codegen/Debug/NameMap.k --- ///
///
///   The Kairo names of what a unit's debug info describes, and the rewrite
///   that writes them into it (rename_debug_info, called by the debug-info
///   pass, Optimize/DebugRename.k).
///
///   A debugger completes a type one unit only declares from the unit that
///   defines it, by name. So a type's name is a function of the type alone,
///   never of the unit: it is computed from the type's mangled name, which
///   every unit's debug info carries as the type's identifier, forward
///   declarations included. The mangled name is parsed (NameTree,
///   Optimize/DebugInfoEdit.hh), each record segment is joined to its Kairo
///   declaration through the C++ name the Speller gives that declaration
///   (DebugNameIndex), the canonical Kairo type is formed, and TypeUtil::str
///   spells it: `i32?`, `[i32]`, `{string: i32}`, `(i32, string)`,
///   `s1::Box<i32>`. A record a program declares is spelled with its
///   module path wherever it is named, `[left::Circle]` too: two modules
///   may each declare a `Circle`, and with one name for both a debugger
///   reads one's values through the other's layout. The library's own
///   records have no path. A function's name is read off its linkage name
///   the same way: the module path for a free function (`s1::outer::deep`),
///   the type for a member or an extension member (`Circle::area`,
///   `Point::op +`, `[i32]::push`), its own generic arguments after it
///   (`s1::ident<i32>`).
///
///   Two Kairo types that are one C++ type (`usize` and `u64` where the
///   target folds them, a safe and an unsafe pointer, `c_int` and `i32`)
///   have one mangled name, so one debug name: the fixed-width, safe one.
///
///   What has no Kairo declaration keeps its name: C++ types and functions,
///   and the compiler's own helpers.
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
ffi "c++" import "llvm/ADT/StringMap.h"
ffi "c++" import "llvm/IR/DebugInfoMetadata.h"
ffi "c++" import "llvm/IR/Module.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Optimize/DebugInfoEdit.hh"

import AST::Context::ASTContext::ASTContext
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::GlobalDisambigTable::GlobalDisambigTable
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::DeclFacts
import AST::LangItems::{
    LowerTargets,
    WellKnownType,
    builtin_root_name,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    QUAL_CONST,
    RecordType,
    builtin_info,
}
import AST::Node::Casting::{
    cast,
    isa,
}
import AST::Node::Declarations
import AST::ParamMode::ParamMode
import Codegen::CodegenContext::CodegenContext
import Codegen::Plan::Visitors::HoistedLocals
import Codegen::Spell::Facts
import Codegen::Spell::Records
import Codegen::Spell::Scopes
import Codegen::Spell::Spell::Speller
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Sema::Resolve::NameLookup::NameLookup
import Sema::SemaContext::SemaContext
import Sema::Type::TypeUtil::{
    RecordPaths,
    TypeUtil,
}

/// Every record a Kairo file of the build declares, by the C++ name the
/// Speller gives it (`::builtin::containers::vector::Vector`): the join
/// from a segment of a mangled name to its Kairo declaration. And each
/// one's Kairo path, which is what RecordPaths answers. Built once, on the
/// driver thread before the codegen fan-out, and only read after.
pub class DebugNameIndex derives RecordPaths {
    pub var  g:        *GlobalDisambigTable
    priv var _records: llvm::StringMap<*Decl>
    /// By a record's address: where its two paths are in _paths, plus one.
    /// The first is its modules (`left::`), the second its modules and the
    /// records around it (`left::Outer::`).
    priv var _path_at: llvm::DenseMap<u64, u32>
    priv var _paths:   [string]

    pub fn DebugNameIndex(self, g: *GlobalDisambigTable) {
        self.g = g
    }

    // Not transferable: every TU's pass holds a pointer to the one index.
    @copy fn DebugNameIndex(self, const other: Self) = delete

    /// `d`'s modules and the records around it, each followed by `::`.
    override fn prefix(self, d: *Decl?) -> string {
        return self._path(d, 1)
    }

    /// `d`'s modules, each followed by `::`.
    pub fn module_prefix(self, d: *Decl?) -> string {
        return self._path(d, 0)
    }

    priv fn _path(self, d: *Decl?, which: u32) -> string {
        var *r? = NameLookup::representative(d)
        if r == &null {
            return ""
        }

        var at = self._path_at.lookup((r as usize) as u64)
        if at == 0 {
            return ""
        }

        return self._paths[(at - 1 + which) as usize].copy()
    }

    /// Walks every loaded file's declarations. `ctx` is any TU's: the
    /// Speller names a declaration of any file from it.
    pub fn build(self,
                 ctx:       *ASTContext,
                 psym:      *PreprocessorSymbolTable,
                 instances: *InstantiationRegistry) {
        var cg   = CodegenContext(ctx, &null, psym, instances)
        var sp   = Speller(&cg)
        var fids = self.g->all_fids()
        for var i: usize = 0; i < fids.size(); ++i {
            var *c? = self.g->get_context(fids[i])
            if c == &null || c->tu == &null {
                continue
            }

            self._walk(&sp, unwrap!(c->tu))
            // A record declared in a function body is in no context's
            // declarations: the file's hoisted locals list it.
            var walked: [*Decl]
            var *locals         = HoistedLocals::of(c->tu, &walked)
            for var k: usize = 0; k < locals->size(); ++k {
                self._add(&sp, (*locals)[k])
            }
        }
    }

    /// The record spelled `key` in C++, or null.
    pub fn record(self, const key: string) -> *Decl? {
        var it = self._records.find(kairo::sref(key))
        if it == self._records.end() {
            return &null
        }

        return it->second
    }

    priv fn _walk(self, sp: *Speller, dc: *DeclContext) {
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            self._add(sp, *dc->dc_decls.get(i))
        }
    }

    /// Enters `d` when it is a record, and what is declared in it.
    priv fn _add(self, sp: *Speller, d: *Decl?) {
        if d == &null || DeclFacts::decl_is_imported(d) {
            return
        }

        if DebugNameIndex::_is_record(unwrap!(d)) && !Speller::is_record_spec(d) {
            var *r? = NameLookup::representative(d)
            if r != &null && !Speller::is_anon(r) {
                // The first declaration wins: a redeclaration names the same record.
                var key = sp->qual_name(r)
                if self._records.try_emplace(kairo::sref(key), unwrap!(r)).second {
                    self._add_path(sp, unwrap!(r))
                }
            }
        }

        var *sub? = DeclFacts::dc_of(d)
        if sub != &null {
            self._walk(sp, unwrap!(sub))
        }
    }

    /// A lowered leaf name as the source wrote it.
    priv static fn _source_leaf(const leaf: string) -> string {
        var src = LowerTargets::source_name(leaf)
        if !src.is_empty() {
            return src
        }

        var sym = LowerTargets::source_op(leaf)
        if !sym.is_empty() {
            return "op " + sym
        }

        return leaf.copy()
    }

    /// The functions and records around `r`, outermost first, each followed
    /// by `::`, when a function is among them; "" otherwise. Two functions
    /// may each declare a record of one name, so the function is in the path.
    priv fn _body_path(self, sp: *Speller, r: *Decl) -> string {
        var rev:    [string]
        var in_body          = false
        var *dc?             = r->semantic_dc
        while dc != &null && !dc->is_translation_unit() && dc->dc_kind != DeclContextKind::Module {
            var *owner? = dc->dc_owner
            if owner != &null
                && dc->dc_kind != DeclContextKind::Extension
                && (dc->is_function() || dc->is_type_scope()) {
                in_body = in_body || dc->is_function()
                rev.push(
                    DebugNameIndex::_source_leaf(sp->leaf(Speller::rep(owner))),
                )
            }

            dc = dc->dc_parent
        }

        var out = ""
        if in_body {
            for var i: usize = 0; i < rev.size(); ++i {
                out += rev[rev.size() - 1 - i]
                out += "::"
            }
        }

        return out
    }

    /// Records `r`'s Kairo path. A record of the builtin library has no
    /// modules; one hoisted out of a function body has that function in
    /// its path.
    priv fn _add_path(self, sp: *Speller, r: *Decl) {
        var mods = ""
        var full = ""
        if !Speller::in_function_scope(r) {
            if !self.g->is_builtin_fid(Speller::fid_of(r)) {
                var ns = sp->ns_segments(r)
                for var i: usize = 0; i < ns.size(); ++i {
                    if i == 0 {
                        mods += Speller::kairo_top_of(ns[i])
                    } else {
                        mods += ns[i]
                    }

                    mods += "::"
                }
            }

            full = mods.copy()
            var body = self._body_path(sp, r)
            if !body.is_empty() {
                full += body
            } else {
                var owners = sp->owner_types(r)
                for var i: usize = 0; i < owners.size(); ++i {
                    full += owners[i]
                    full += "::"
                }
            }
        }

        self._paths.push(mods)
        self._paths.push(full)
        self._path_at[(r as usize) as u64] = (self._paths.size() - 1) as u32
    }

    /// A declaration C++ sees as a record or an enumeration of its own. An
    /// ADT's layout struct and its payload structs are parts of the enum.
    priv static fn _is_record(d: *Decl) -> bool {
        if isa<Declarations::StructDecl>(d) {
            var *s = cast<Declarations::StructDecl>(d)
            return s->adt_of == &null && !s->is_adt_payload
        }

        return isa<Declarations::ClassDecl>(d)
            || isa<Declarations::EnumDecl>(d)
            || isa<Declarations::UnionDecl>(d)
            || isa<Declarations::InterfaceDecl>(d)
    }
}

/// One run of the rewrite over one module.
class DebugNamer {
    priv var _index: *DebugNameIndex
    priv var _ed:    unsafe *kairo::dbg::Edit
    priv var _sc:    *SemaContext
    priv var _tu:    TypeUtil
    /// A function's name once computed, by its node's address: an index
    /// into _fn_names, whose "" entry means "left as it is".
    priv var _fn_at:    llvm::DenseMap<u64, u32>
    priv var _fn_names: [string]
    /// Set by _scope_path when a scope is one of the compiler's own helper
    /// records: what is declared in it keeps its name.
    priv var _helper_scope: bool = false

    fn DebugNamer(self, ctx: *ASTContext, index: *DebugNameIndex, ed: unsafe *kairo::dbg::Edit) {
        self._index    = index
        self._ed       = ed
        self._sc       = @create SemaContext(ctx, index->g)
        self._tu       = TypeUtil(self._sc)
        self._tu.paths = index
    }

    fn op finally(self) {
        @destroy self._sc
    }

    /// # Types

    /// The builtin whose C++ spelling is `cxx`, or COUNT. The pointer-width
    /// pair is skipped: where it is a C++ type of its own nothing folds it,
    /// and where it is not, the fixed-width kind of the same spelling is
    /// the one name every unit can agree on.
    priv fn _builtin(self, const cxx: string) -> BuiltinKind {
        var n = (BuiltinKind::COUNT as u8 as usize)
        for var i: usize = 0; i < n; ++i {
            var k = ((i as u8) as BuiltinKind)
            if k == BuiltinKind::USize || k == BuiltinKind::ISize || k == BuiltinKind::Never {
                continue
            }

            // The table says `signed int` where a mangled name and the
            // debug info say `int`; `signed char` is a type of its own.
            var c = builtin_info(k)->cxx.copy()
            if c.starts_with("signed ") && c != "signed char" {
                c = c.subslice(7, c.size() - 7)
            }

            if c == cxx {
                return k
            }
        }

        return BuiltinKind::COUNT
    }

    /// The C++ name of segment `i` and the scopes around it: `::a::b::C`.
    /// "" when a scope is not a plain name (a function, a closure).
    priv fn _key(self, t: unsafe *kairo::dbg::NameTree, i: i32) -> string {
        if t->kind(i) != kairo::dbg::NK_Name {
            return ""
        }

        var p    = t->parent(i)
        var head = ""
        if p >= 0 {
            head = self._key(t, p)
            if head.is_empty() {
                return ""
            }
        }

        return head + "::" + kairo::std::from_std_string<string>(t->text(i))
    }

    /// The Kairo record segment `i` names, or null.
    priv fn _record(self, t: unsafe *kairo::dbg::NameTree, i: i32) -> *Decl? {
        var key = self._key(t, i)
        if key.is_empty() {
            return &null
        }

        var *d? = self._index->record(key)
        if d != &null {
            return d
        }

        // A tuple's record is minted into the builtin root on first use
        // and is in no file's declarations: `::builtin::Tuple<N>`.
        var stem = "::" + builtin_root_name() + "::Tuple"
        if !key.starts_with(stem) || key.size() == stem.size() {
            return &null
        }

        var arity: usize = 0
        for var j: usize = stem.size(); j < key.size(); ++j {
            var c = key.data()[j]
            if c < ('0' as u8) || c > ('9' as u8) {
                return &null
            }

            arity = arity * 10 + ((c - ('0' as u8)) as usize)
        }

        var *root? = self._index->g->get_context(self._index->g->builtin_fid())
        if root == &null || root->tu == &null {
            return &null
        }

        var *tp? = self._index->g->tuple_pattern(arity, unwrap!(root->tu))
        if tp == &null || !self._tu.is_tuple_decl(tp) {
            return &null
        }

        return tp
    }

    /// Whether `d` is lang item `k`.
    priv fn _is_lang(self, d: *Decl?, k: WellKnownType) -> bool {
        var *w? = self._sc->well_known->get(k)
        return w != &null
            && d != &null
            && NameLookup::representative(w) == NameLookup::representative(d)
    }

    /// The template arguments of segment `i` as Kairo types. False when one
    /// has no Kairo type.
    priv fn _args(self, t: unsafe *kairo::dbg::NameTree, i: i32, @inout out: [*Type]) -> bool {
        var n = t->arg_count(i)
        for var k: usize = 0; k < n; ++k {
            var *a? = self.type_of(t, t->arg(i, k))
            if a == &null {
                return false
            }

            out.push(unwrap!(a))
        }

        return true
    }

    /// The canonical Kairo type node `i` of a mangled name stands for, or
    /// null when it is not a Kairo type (a C++ record, a helper template, a
    /// form with no rule here).
    fn type_of(self, t: unsafe *kairo::dbg::NameTree, i: i32) -> *Type? {
        if i < 0 {
            return &null
        }

        var k = t->kind(i)
        if k == kairo::dbg::NK_Pointer {
            var *c? = self.type_of(t, t->child(i))
            if c == &null {
                return &null
            }

            return self._sc->types->pointer(c, false)
        }

        if k == kairo::dbg::NK_Qual {
            var *c? = self.type_of(t, t->child(i))
            if c == &null || (t->quals(i) & (1 as u8)) == 0 {
                return c
            }

            return self._sc->types->qualified(c, QUAL_CONST)
        }

        if k == kairo::dbg::NK_Array {
            var *c? = self.type_of(t, t->child(i))
            if c == &null || t->count(i) < 0 {
                return &null
            }

            return self._sc->types->array(c, t->count(i) as u64)
        }

        if k == kairo::dbg::NK_Value {
            var text         = kairo::std::from_std_string<string>(t->text(i))
            var neg          = text.starts_with("-")
            var mag:   u64   = 0
            var first: usize = 0
            if neg {
                first = 1
            }

            for var j: usize = first; j < text.size(); ++j {
                var c = text.data()[j]
                if c < ('0' as u8) || c > ('9' as u8) {
                    return &null
                }

                mag = mag * 10 + ((c - ('0' as u8)) as u64)
            }

            return self._sc->types->value_arg(neg, mag)
        }

        if k == kairo::dbg::NK_Function {
            return self._fn_type(t, i)
        }

        if k != kairo::dbg::NK_Name {
            return &null
        }

        var text = kairo::std::from_std_string<string>(t->text(i))
        if t->parent(i) < 0 && !t->has_args(i) {
            var b = self._builtin(text)
            if b != BuiltinKind::COUNT {
                return self._sc->types->builtin(b)
            }
        }

        // `__kairo_fn<R (A...)>` is how a fn value is laid out.
        if t->parent(i) < 0
            && text == LowerTargets::fn_value()
            && t->arg_count(i) == 1
            && t->kind(t->arg(i, 0)) == kairo::dbg::NK_Function {
            return self._fn_type(t, t->arg(i, 0))
        }

        var *d? = self._record(t, i)
        if d == &null {
            return &null
        }

        var args: [*Type]
        if !self._args(t, i, &args) {
            return &null
        }

        if self._is_lang(d, WellKnownType::Null) && args.size() == 1 {
            return self._sc->types->nullable(args[0])
        }

        // `L<i32>::P`: a member of a generic record's instance is named through it.
        var p = t->parent(i)
        if p >= 0 && t->has_args(p) {
            var *outer? = self.type_of(t, p)
            if outer == &null {
                return &null
            }

            return self._sc->types->record_in(d, unsafe &args, outer)
        }

        return self._sc->types->record(d, unsafe &args)
    }

    /// The fn type NK_Function node `i` spells: `T&` is an `@inout`
    /// parameter, `T&&` a `@move` one, `const T&` a value.
    priv fn _fn_type(self, t: unsafe *kairo::dbg::NameTree, i: i32) -> *Type? {
        var n = t->arg_count(i)
        if n == 0 {
            return &null
        }

        var *ret? = self.type_of(t, t->arg(i, 0))
        if ret == &null {
            return &null
        }

        var params: [*Type]
        var modes:  [ParamMode]
        for var k: usize = 1; k < n; ++k {
            var a    = t->arg(i, k)
            var mode = ParamMode::Value
            if t->kind(a) == kairo::dbg::NK_LRef {
                a = t->child(a)
                if t->kind(a) == kairo::dbg::NK_Qual {
                    a = t->child(a)
                } else {
                    mode = ParamMode::Inout
                }
            } else if t->kind(a) == kairo::dbg::NK_RRef {
                a    = t->child(a)
                mode = ParamMode::Move
            }

            var *p? = self.type_of(t, a)
            if p == &null {
                return &null
            }

            // `f(void)`: no parameters.
            if n == 2 && self._tu.is_void(p) {
                break
            }

            params.push(unwrap!(p))
            modes.push(mode)
        }

        return self._sc->types->func(unsafe &params, unsafe &modes, ret)
    }

    /// The Kairo type of debug-info type `ty` where a typedef can say it:
    /// a pointer or an array over named types. Null otherwise.
    priv fn _di_type(self, ty: unsafe *llvm::DIType) -> *Type? {
        if ty == &null {
            return &null
        }

        if kairo::dbg::Edit::is_basic(ty) {
            var b = self._builtin(
                kairo::std::from_std_string<string>(
                    kairo::dbg::Edit::name_of(ty),
                ),
            )

            if b == BuiltinKind::COUNT {
                return &null
            }

            return self._sc->types->builtin(b)
        }

        var unsafe *base = kairo::dbg::Edit::base_of(ty)
        if kairo::dbg::Edit::is_pointer(ty) {
            if base == &null {
                return self._sc->types->pointer(
                    self._sc->types->builtin(BuiltinKind::Void),
                    false,
                )
            }

            // `unsafe *T` points at the may_alias member typedef of T.
            var        raw     = false
            var unsafe *holder = kairo::dbg::Edit::owner_of(base)
            if kairo::dbg::Edit::is_typedef(base) && holder != &null {
                var hn = kairo::std::from_std_string<string>(
                    kairo::dbg::Edit::name_of(holder),
                )

                if hn.starts_with(LowerTargets::may_alias() + "<") {
                    raw  = true
                    base = kairo::dbg::Edit::base_of(base)
                }
            }

            var *c? = self._di_type(base)
            if c == &null {
                return &null
            }

            return self._sc->types->pointer(c, raw)
        }

        if kairo::dbg::Edit::is_const(ty) {
            var *c? = self._di_type(base)
            if c == &null {
                return &null
            }

            return self._sc->types->qualified(c, QUAL_CONST)
        }

        if kairo::dbg::Edit::is_array(ty) {
            var n   = kairo::dbg::Edit::array_count(ty)
            var *c? = self._di_type(base)
            if c == &null || n < 0 {
                return &null
            }

            return self._sc->types->array(c, n as u64)
        }

        if kairo::dbg::Edit::is_record(ty) {
            var unsafe *ct  = kairo::dbg::Edit::as_composite(ty)
            var        tree = kairo::dbg::NameTree()
            tree.parse(
                kairo::sref(
                    kairo::std::from_std_string<string>(
                        kairo::dbg::Edit::identifier_of(ct),
                    ),
                ),
            )

            if !tree.ok() {
                return &null
            }

            return self.type_of(unsafe &tree, tree.root)
        }

        return &null
    }

    /// # Functions

    /// The path a scope segment `i` of a function's name reads as in Kairo.
    /// `recv`, when not null, is the receiver's type: what an extension's
    /// scope stands for.
    priv fn _scope_path(self, t: unsafe *kairo::dbg::NameTree, i: i32, recv: *Type?) -> string {
        if t->kind(i) != kairo::dbg::NK_Name {
            return ""
        }

        var text = kairo::std::from_std_string<string>(t->text(i))
        var p    = t->parent(i)
        // A record: its type's name.
        var ty: *Type? = null
        if text != LowerTargets::fn_value() {
            ty = self.type_of(t, i)
        }

        if ty != &null {
            return self._member_scope(unwrap!(ty))
        }

        if text.starts_with(LowerTargets::ext_scope_prefix()) {
            if recv != &null {
                return self._member_scope(unwrap!(recv))
            }

            return text.subslice(
                LowerTargets::ext_scope_prefix().size(),
                text.size() - LowerTargets::ext_scope_prefix().size(),
            )
        }

        // A helper record of the compiler's, or an interface's witness.
        if text.starts_with(LowerTargets::reserved_prefix())
            || text.ends_with(LowerTargets::witness_suffix()) {
            self._helper_scope = true
            return ""
        }

        if p < 0 {
            // The builtin library is not a module a program names.
            if text == builtin_root_name() {
                return ""
            }

            return Speller::kairo_top_of(text)
        }

        var head = self._scope_path(t, p, recv)
        // Under the builtin root no module segment is kept.
        if head.is_empty() && self._under_builtin(t, p) {
            return ""
        }

        if head.is_empty() {
            return text
        }

        return head + "::" + text
    }

    /// `ty` as the scope of its members' names: its spelling without its
    /// own modules (`Circle::area`, `Box<left::Circle>::get`), which is how
    /// a member is named in the source.
    priv fn _member_scope(self, ty: *Type) -> string {
        var s = self._tu.str(ty)
        if !isa<RecordType>(ty) {
            return s
        }

        var *r      = cast<RecordType>(ty)
        var *outer? = r->outer
        while outer != &null && isa<RecordType>(outer) {
            r     = cast<RecordType>(outer)
            outer = r->outer
        }

        var mods = self._index->module_prefix(r->decl)
        if !mods.is_empty() && s.starts_with(mods) {
            return s.subslice(mods.size(), s.size() - mods.size())
        }

        return s
    }

    /// Whether segment `i` is the builtin root or a namespace under it.
    priv fn _under_builtin(self, t: unsafe *kairo::dbg::NameTree, i: i32) -> bool {
        var at = i
        while t->parent(at) >= 0 {
            at = t->parent(at)
        }

        return t->kind(at) == kairo::dbg::NK_Name
            && kairo::std::from_std_string<string>(t->text(at)) == builtin_root_name()
            && self.type_of(t, i) == &null
    }

    /// `p`, a parameter node, without the reference, pointer and qualifier
    /// around the type it passes.
    priv fn _passed(self, t: unsafe *kairo::dbg::NameTree, p: i32) -> i32 {
        var at = p
        while at >= 0 {
            var k = t->kind(at)
            if k != kairo::dbg::NK_Pointer
                && k != kairo::dbg::NK_LRef
                && k != kairo::dbg::NK_RRef
                && k != kairo::dbg::NK_Qual {
                break
            }

            at = t->child(at)
        }

        return at
    }

    /// The Kairo name of the function mangled `link`, or "" to leave it.
    priv fn _linked_name(self, const link: string) -> string {
        var tree = kairo::dbg::NameTree()
        tree.parse(kairo::sref(link))
        if !tree.ok() {
            return ""
        }

        var unsafe *t   = unsafe &tree
        var        enc  = t->root
        var        leaf = enc
        if t->kind(enc) == kairo::dbg::NK_Encoding {
            leaf = t->child(enc)
        }

        var k = t->kind(leaf)
        if leaf < 0 || k == kairo::dbg::NK_Unknown || k == kairo::dbg::NK_Closure {
            return ""
        }

        var scope = t->parent(leaf)
        // A helper the compiler wrote keeps its name; so does anything
        // declared inside a function, whose name the scopes do not spell.
        if scope >= 0 && t->kind(scope) != kairo::dbg::NK_Name {
            return ""
        }

        // The receiver of an extension member is its first parameter.
        var recv:  *Type? = null
        var in_ext        = false
        if scope >= 0 {
            var st = kairo::std::from_std_string<string>(t->text(scope))
            in_ext = st.starts_with(LowerTargets::ext_scope_prefix())
                && self.type_of(t, scope) == &null
        }

        if in_ext && t->kind(enc) == kairo::dbg::NK_Encoding && t->arg_count(enc) > 0 {
            recv = self.type_of(t, self._passed(t, t->arg(enc, 0)))
        }

        var head = ""
        if scope >= 0 {
            self._helper_scope = false
            head               = self._scope_path(t, scope, recv)
            if self._helper_scope {
                return ""
            }
        }

        var name = ""
        if k == kairo::dbg::NK_Ctor {
            // `Circle::Circle`: the constructor is spelled as its type's own name.
            var *d? = self._record(t, scope)
            if d == &null {
                return ""
            }

            name = self._tu.decl_name(d)
        } else if k == kairo::dbg::NK_Dtor {
            name = "op finally"
        } else if k == kairo::dbg::NK_Conversion {
            var *to? = self.type_of(t, t->child(leaf))
            if to == &null {
                return ""
            }

            name = "op as " + self._tu.str(to)
        } else {
            name = self._leaf(
                kairo::std::from_std_string<string>(t->text(leaf)),
            )

            if name.is_empty() {
                return ""
            }
        }

        // Its own generic arguments. An extension's come first and are the
        // receiver's, which the path already says.
        if t->has_args(leaf) {
            var args: [*Type]
            if !self._args(t, leaf, &args) {
                return ""
            }

            var from: usize = 0
            if recv != &null {
                var ra = self._tu.record_args(recv)
                while from < args.size() && from < ra.size() && args[from] == ra[from] {
                    from += 1
                }
            }

            if from < args.size() {
                name += "<"
                for var a: usize = from; a < args.size(); ++a {
                    if a > from {
                        name += ", "
                    }

                    name += self._tu.str(args[a])
                }

                name += ">"
            }
        }

        if head.is_empty() {
            return name
        }

        return head + "::" + name
    }

    /// A function's own name as the source wrote it: an operator after
    /// `op`, a hoisted or specialized member by its source name. "" for a
    /// name the compiler made up.
    priv fn _leaf(self, const cxx: string) -> string {
        var sym = LowerTargets::source_op(cxx)
        if !sym.is_empty() {
            return "op " + sym
        }

        var word = "operator"
        if cxx.starts_with(word) && cxx.size() > word.size() {
            var c = cxx.data()[word.size()]
            var ident = c == ('_' as u8)
                || (c >= ('a' as u8) && c <= ('z' as u8))
                || (c >= ('A' as u8) && c <= ('Z' as u8))
                || (c >= ('0' as u8) && c <= ('9' as u8))
            if !ident {
                var at = word.size()
                while at < cxx.size() && cxx.data()[at] == (' ' as u8) {
                    at += 1
                }

                return "op " + cxx.subslice(at, cxx.size() - at)
            }
        }

        var src = LowerTargets::source_name(cxx)
        if !src.is_empty() {
            return src
        }

        if cxx.starts_with(LowerTargets::reserved_prefix()) {
            return ""
        }

        return cxx.copy()
    }

    /// `{closure#N}` / `{for body#N}` for a numbered closure type.
    priv fn _closure_label(self, c: unsafe *llvm::DICompositeType) -> string {
        var n    = self._ed->closure_number(c)
        var what = "{closure#"
        if self._ed->closure_is_body(c) {
            what = "{for body#"
        }

        return what + f"{n}" + "}"
    }

    /// The Kairo name of `s`, or "" to leave it as it is.
    fn fn_name(self, s: unsafe *llvm::DISubprogram) -> string {
        var key = (s as usize as u64)
        var hit = self._fn_at.find(key)
        if hit != self._fn_at.end() {
            return self._fn_names[hit->second as usize].copy()
        }

        // Entered before it is computed: a cycle of scopes ends in "".
        var slot = self._fn_names.size() as u32
        self._fn_at.try_emplace(key, slot)
        self._fn_names.push("")

        var        name   = ""
        var unsafe *owner = kairo::dbg::Edit::scope_record(s)
        if owner != &null && self._ed->is_closure(owner) {
            // A closure's call operator is the closure, in its function.
            // Its other members are the backend's and keep their names.
            var unsafe *outer = kairo::dbg::Edit::enclosing(owner)
            var own = kairo::std::from_std_string<string>(
                kairo::dbg::Edit::name_of(s),
            )

            if outer != &null && own.starts_with("operator()") {
                var on = self.fn_name(outer)
                if on.is_empty() {
                    on = kairo::std::from_std_string<string>(
                        kairo::dbg::Edit::name_of(outer),
                    )
                }

                name = on + "::" + self._closure_label(owner)
            }
        } else {
            var link = kairo::std::from_std_string<string>(
                kairo::dbg::Edit::linkage_of(s),
            )

            if !link.is_empty() {
                name = self._linked_name(link)
            }
        }

        self._fn_names[slot as usize] = name.copy()
        return name
    }

    /// # The rewrite

    /// What `ct` is renamed, or "" to leave it. `whole` is set when the
    /// name is the type's whole path, which then has no scope to stand in.
    priv fn _composite_name(self, ct: unsafe *llvm::DICompositeType, @inout whole: bool) -> string {
        whole = false
        if self._ed->is_closure(ct) {
            return self._closure_label(ct)
        }

        var id = kairo::std::from_std_string<string>(
            kairo::dbg::Edit::identifier_of(ct),
        )

        if id.is_empty() {
            return ""
        }

        var tree = kairo::dbg::NameTree()
        tree.parse(kairo::sref(id))
        if !tree.ok() {
            return ""
        }

        var unsafe *t   = unsafe &tree
        var        root = t->root
        var        *ty? = self.type_of(t, root)
        if ty != &null {
            whole = true
            return self._tu.str(ty)
        }

        if t->kind(root) != kairo::dbg::NK_Name {
            return ""
        }

        var text = kairo::std::from_std_string<string>(t->text(root))
        var p    = t->parent(root)
        // The parts of an ADT enum: its tag's type and each variant's payload.
        if p >= 0 {
            var *pd? = self._record(t, p)
            var *pt? = self.type_of(t, p)
            if pd != &null && pt != &null && isa<Declarations::EnumDecl>(pd) {
                var en = self._tu.str(pt)
                if text == LowerTargets::adt_tag_type() {
                    whole = true
                    return en + "::{tag}"
                }

                var v = self._variant_of_type(text)
                if !v.is_empty() {
                    whole = true
                    return en + "::" + v
                }
            }
        }

        return ""
    }

    /// The variant whose payload type is named `type_name`, or "".
    priv fn _variant_of_type(self, const type_name: string) -> string {
        if type_name == LowerTargets::adt_tag_only_type() {
            return ""
        }

        var probe = LowerTargets::adt_payload_type("")
        // `__kairo_<V>_t`, or `__kairo_t_<V>` for an escaped name: try both cuts.
        var stem = LowerTargets::adt_payload_field("")
        if type_name.starts_with(stem) && type_name.size() > probe.size() {
            var v = type_name.subslice(
                stem.size(),
                type_name.size() - probe.size(),
            )

            if LowerTargets::adt_payload_type(v) == type_name {
                return v
            }
        }

        var esc = LowerTargets::adt_payload_type("Tag")
        var cut = esc.size() - 3
        if type_name.size() > cut {
            var v = type_name.subslice(cut, type_name.size() - cut)
            if LowerTargets::adt_payload_type(v) == type_name {
                return v
            }
        }

        return ""
    }

    /// The type of `ct`'s member named `name`, or null.
    priv fn _field_type(self, ct: unsafe *llvm::DICompositeType, const name: string)
        -> unsafe *llvm::DIType {
        var n = self._ed->member_count(ct)
        for var i: usize = 0; i < n; ++i {
            var unsafe *m = self._ed->member(ct, i)
            if m == &null || !kairo::dbg::Edit::is_member(m) {
                continue
            }

            var mn = kairo::std::from_std_string<string>(
                kairo::dbg::Edit::name_of(m),
            )

            if mn == name {
                return kairo::dbg::Edit::base_of(kairo::dbg::Edit::as_type(m))
            }
        }

        return &null
    }

    /// The type of the object a union storage of type `ty` holds, or null
    /// when `ty` is no union storage. A flagged storage holds a plain one
    /// first.
    priv fn _stored(self, ty: unsafe *llvm::DIType) -> unsafe *llvm::DIType {
        if ty == &null || !kairo::dbg::Edit::is_record(ty) {
            return &null
        }

        var unsafe *ct = kairo::dbg::Edit::as_composite(ty)
        var name = kairo::std::from_std_string<string>(
            kairo::dbg::Edit::name_of(ct),
        )

        if name.starts_with(LowerTargets::union_local() + "<") {
            return self._field_type(ct, LowerTargets::union_local_obj())
        }

        if name.starts_with(LowerTargets::union_local_flagged() + "<") {
            var n = self._ed->member_count(ct)
            for var i: usize = 0; i < n; ++i {
                var unsafe *m = self._ed->member(ct, i)
                if m != &null && kairo::dbg::Edit::is_member(m) {
                    return self._stored(
                        kairo::dbg::Edit::base_of(kairo::dbg::Edit::as_type(m)),
                    )
                }
            }
        }

        return &null
    }

    /// Renames the members of `ct` that carry a lowered name: an ADT's tag
    /// and its payload fields, each read back through its builder.
    priv fn _members(self, ct: unsafe *llvm::DICompositeType) {
        var n = self._ed->member_count(ct)
        for var i: usize = 0; i < n; ++i {
            var unsafe *m = self._ed->member(ct, i)
            if m == &null || !kairo::dbg::Edit::is_member(m) {
                continue
            }

            var name = kairo::std::from_std_string<string>(
                kairo::dbg::Edit::name_of(m),
            )

            if name == LowerTargets::adt_tag_field() {
                self._ed->rename_node(m, kairo::sref(r"tag"))
                continue
            }

            // A payload field is `__kairo_<V>`, typed with V's payload type.
            var unsafe *mt = kairo::dbg::Edit::base_of(
                kairo::dbg::Edit::as_type(m),
            )

            if mt == &null || !kairo::dbg::Edit::is_record(mt) {
                continue
            }

            var v = self._variant_of_type(
                kairo::std::from_std_string<string>(
                    kairo::dbg::Edit::name_of(mt),
                ),
            )

            if !v.is_empty() && LowerTargets::adt_payload_field(v) == name {
                self._ed->rename_node(m, kairo::sref(v))
            }
        }
    }

    /// `fns[i]` had a parameter named `names[i]` that is the compiler's own
    /// (Optimize/DebugHide.k dropped it).
    fn run(self, fns: unsafe *[unsafe *llvm::DISubprogram], names: unsafe *[string]) {
        var unsafe *ed = self._ed
        for var i: usize = 0; i < fns->size(); ++i {
            ed->note_param((*fns)[i], kairo::sref((*names)[i]))
        }

        // A push-form loop's body takes a parameter gen_cur names.
        var cur  = LowerTargets::gen_cur(0)
        var body = cur.subslice(0, cur.size() - 1)
        ed->number_closures(kairo::sref(body))

        // Base types: each gets a Kairo-spelled twin the Kairo declarations use.
        for var i: usize = 0; i < ed->basic_count(); ++i {
            var unsafe *b = ed->basic(i)
            var k = self._builtin(
                kairo::std::from_std_string<string>(
                    kairo::dbg::Edit::name_of(b),
                ),
            )

            if k != BuiltinKind::COUNT {
                ed->rename_basic(b, kairo::sref(builtin_info(k)->spelling))
            }
        }

        // Members and locals, while every type still has the name they are
        // recognised by.
        for var i: usize = 0; i < ed->composite_count(); ++i {
            self._members(ed->composite(i))
        }

        for var i: usize = 0; i < ed->local_count(); ++i {
            var unsafe *v = ed->local(i)
            var name = kairo::std::from_std_string<string>(
                kairo::dbg::Edit::name_of(v),
            )

            var src = LowerTargets::source_local(name)
            if src.is_empty() {
                continue
            }

            // A union-stored local is its storage's object.
            var unsafe *held = self._stored(kairo::dbg::Edit::type_of(v))
            if held != &null {
                ed->retype(v, held)
            }

            ed->rename_node(v, kairo::sref(src))
        }

        // `*T`, `unsafe *T`, `[T; N]`: a typedef that says it.
        for var i: usize = 0; i < ed->shaped_count(); ++i {
            var unsafe *s   = ed->shaped(i)
            var        *ty? = self._di_type(s)
            if ty != &null {
                var spelled = self._tu.str(ty)
                ed->alias(s, kairo::sref(spelled))
            }
        }

        var fnames: [string]
        for var i: usize = 0; i < ed->subprogram_count(); ++i {
            fnames.push(self.fn_name(ed->subprogram(i)))
        }

        var tnames: [string]
        var wholes: [bool]
        for var i: usize = 0; i < ed->composite_count(); ++i {
            var whole = false
            tnames.push(self._composite_name(ed->composite(i), &whole))
            wholes.push(whole)
        }

        for var i: usize = 0; i < fnames.size(); ++i {
            if !fnames[i].is_empty() {
                ed->rename_subprogram(ed->subprogram(i), kairo::sref(fnames[i]))
            }
        }

        for var i: usize = 0; i < tnames.size(); ++i {
            if !tnames[i].is_empty() {
                ed->rename_composite(
                    ed->composite(i),
                    kairo::sref(tnames[i]),
                    wholes[i],
                )
            }
        }
    }
}

/// Rewrites what the .k files of `m` declare to Kairo names. `ctx` is the
/// context of any file of the build `index` covers; `temp_fns[i]` had a
/// parameter named `temp_names[i]` whose record is gone because the name
/// is the compiler's own. True when the module changed.
pub fn rename_debug_info(m:          unsafe *llvm::Module,
                         ctx:        *ASTContext,
                         index:      *DebugNameIndex,
                         temp_fns:   unsafe *[unsafe *llvm::DISubprogram],
                         temp_names: unsafe *[string]) -> bool {
    if m == &null {
        return false
    }

    var ed = kairo::dbg::Edit(&*m)
    if !ed.any() {
        return false
    }

    var namer = DebugNamer(ctx, index, unsafe &ed)
    namer.run(temp_fns, temp_names)
    return ed.apply()
}
