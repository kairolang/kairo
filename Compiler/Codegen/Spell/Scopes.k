/// --- The Kairo Project ----------------------- Codegen/Spell/Scopes.k --- ///
///
///   Speller, part: names and namespaces. A declaration's leaf name and its
///   fully qualified one, the namespace path of its module and file, the entry
///   TU's top-level namespace, anonymous and function-local scopes, hoisted
///   locals, and extension scope names.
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
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::ASTSupport::FrozenList
import AST::AttrFacts::AttrFacts
import AST::Context::DeclContext::{
    DeclContext,
    DeclContextKind,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts
import AST::LangItems::{
    LangAttrs,
    LowerTargets,
    builtin_root_name,
    std_root_spelling,
}
import AST::Node::Base::{
    Decl,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinType,
    LaneVectorType,
    RecordType,
    builtin_info,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Types::{
    FixedArrayType,
    NullableType,
}
import AST::OperatorFacts::OperatorFacts
import AST::VisibilityFacts::pin_stem
import AST::ZeroSized::{
    ZstVerdict,
    zst_verdict,
}
import Codegen::CodegenContext::CodegenContext
import Codegen::Spell::Facts
import Codegen::Spell::Operators
import Codegen::Spell::Records
import Codegen::Spell::Spell::{
    Speller,
    _ns_tops,
    is_entry_point_name,
    vis_internal,
    vis_priv,
}
import Codegen::Spell::Types
import Location::SourceRange::SourceRange
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Resolution::ModulePath::cxx_segment_of
import Support::Ascii::{
    is_digit,
    is_ident_char,
    is_ident_start,
}
import Support::FileIO::Path::Path
import Support::NullAddr::is_null_addr

extend Speller {
    /// The field `d` carries `@overlap`, written or added by ZstLowering to
    /// every field the layout overlaps (an instance's is its pattern's):
    /// its member is declared through overlap_field_decl and read through
    /// field_ref. The record printers ask nothing else.
    pub static fn field_overlap(d: *Decl?) -> bool {
        var nm = LangAttrs::overlap()
        return AttrFacts::find(d, nm) != &null
            || AttrFacts::find(DeclFacts::decl_pattern(d), nm) != &null
    }

    /// The wrapper of an overlapped field: `__kairo_m<T, I, O>` where its
    /// type is zero-sized only in some instances (T itself, or the wrapper
    /// where it is; read through `::__kairo_mv`), else `__kairo_zf<Z, I, O>`
    /// (read through `.get()`). The type mapping of an overlapped member:
    /// one layout query, nothing combined.
    priv static fn _overlap_per_instance(d: *Decl?) -> bool {
        var *f? = dyn_cast_if_present<Declarations::FieldDecl>(
            DeclFacts::decl_pattern(d),
        )

        return f != &null && zst_verdict(f->type_) == ZstVerdict::PerInstance
    }

    /// The field `d` as a value read through `obj` (`this->`, `x.`): for a
    /// wrapped one the object it holds (`.get()`), for a member one what
    /// `::__kairo_mv` unwraps.
    pub fn field_ref(self, obj: string, d: *Decl?) -> string {
        var r = obj + self.leaf(d)
        if self._zst_store(d) {
            return r + ".get()"
        }

        if !Speller::field_overlap(d) {
            return r
        }

        if Speller::_overlap_per_instance(d) {
            return "::" + LowerTargets::zst_member_value() + "(" + r + ")"
        }

        return r + ".get()"
    }

    /// `d` is a payload member of the zero-sized specialization being
    /// written (zst_store_owner).
    priv fn _zst_store(self, d: *Decl?) -> bool {
        var *en? = dyn_cast_if_present<Declarations::EnumDecl>(
            self.zst_store_owner,
        )

        if en == &null || d == &null {
            return false
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if is_null_addr(v) || v->adt_member == &null {
                continue
            }

            var m: *Decl = unwrap!(v->adt_member)
            if m == unwrap!(d) {
                return true
            }
        }

        return false
    }

    /// `@overlap` as the backend spells it: `[[no_unique_address]]`, which
    /// MSVC's ABI ignores: it overlaps only with its own spelling. A header
    /// may be compiled for either ABI, so it names the macro its helpers
    /// define per compiler.
    pub fn nua(self) -> string {
        if self.nua_macro {
            return LowerTargets::nua_macro() + " "
        }

        return if (self._cg->opts.msvc) => ("[[msvc::no_unique_address]] ")
               else => "[[no_unique_address]] "
    }

    /// The member declaration of the `@overlap` field `f`
    /// (field_overlap), the `i`th member of `owner`: `i` and `owner` keep
    /// every two wrappers in one object distinct types, so they may share
    /// an address.
    pub fn overlap_field_decl(self,
                              f:     *Declarations::FieldDecl,
                              i:     usize,
                              owner: *Decl?) -> string {
        var s = self.nua()
        if f->is_const() {
            s += "const "
        }

        var w = if (Speller::_overlap_per_instance(f)) => (LowerTargets::zst_member())
                else => LowerTargets::zst_field()
        // the owner tags the wrapper: a nested record's wrapper at the same
        // index is another type, so C++ may overlap the two
        var o = if (owner != &null) => (self.leaf(owner)) else => "void"
        s += "::" + w + "<" + self.value_decl(
            f->type_,
            "",
            &null,
            owner,
        ) + ", " + f"{i}" + ", " + o + "> "
        return s + self.leaf(f)
    }

    /// Opens (`on`) or closes the stretch of a header that asks C++ for the
    /// offsets of Kairo's fields. A record with a `priv` field has no
    /// standard layout and the offset is right all the same, so a C++
    /// includer is not warned. Nothing in a token stream, ClangDiagAdapter
    /// drops the warning there.
    pub fn quiet_offsets(self, at: SourceRange, on: bool) {
        if !self.nua_macro {
            return
        }

        if !on {
            self._cg->out()->directive(at, "#pragma GCC diagnostic pop")
            return
        }

        self._cg->out()->directive(at, "#pragma GCC diagnostic push")
        self._cg->out()->directive(
            at,
            "#pragma GCC diagnostic ignored \"-Winvalid-offsetof\"",
        )
    }

    /// The offsets of `owner`'s `@overlap` fields, one in-class function per
    /// field the wrapper asks (`__kairo_zk(__kairo_zi<i>)`, `i` the index
    /// overlap_field_decl was given in `fields`): the Kairo offset minus the
    /// backend's, so the wrapper reads its value at record + offsetof
    /// (ZeroSizedTypes, addresses). Sema's offset where it laid the record
    /// out (FieldDecl::zst_offset); else, an instance only the backend
    /// makes, the same rule from the field before it: aligned up from its
    /// end. "" when no field is boxed.
    pub fn field_offsets(self,
                         owner:        *Decl,
                         const fields: FrozenList<*Declarations::FieldDecl>) -> string {
        var r     = self.leaf(owner)
        var pd    = LowerTargets::zst_offset_type()
        var zk    = LowerTargets::zst_offset()
        var zi    = "::" + LowerTargets::zst_index()
        var out   = ""
        var prev  = ""
        var first = true
        for var i: usize = 0; i < fields.size(); ++i {
            var *f = fields[i]
            if is_null_addr(f) || f->is_static() || f->is_eval() || f->is_anonymous_union {
                continue
            }

            var nm  = self.leaf(f)
            var cxx = "::" + pd + "(__builtin_offsetof(" + r + ", " + nm + "))"
            var own = zk.copy() + "(" + zi + "<" + f"{i}" + ">{}) + " + cxx
            var ov  = Speller::field_overlap(f)
            var pi  = ov && Speller::_overlap_per_instance(f)
            if ov {
                var k = if (f->zst_offset_known) => (pd.copy() + f"({f->zst_offset})")
                        else => "::" + LowerTargets::zst_align_up() + "(" + (if (first) => ("0")
                                                                             else => prev) + ", " + AttrFacts::capped_align(
                            "decltype(" + nm + ")",
                            owner,
                        ) + ")"
                out += "static constexpr ::" + pd + " " + zk + "(" + zi + "<" + f"{i}" + ">) noexcept { return " + k + " - " + cxx + "; } "
            }

            // where the field ends in Kairo's layout: a wrapped one at its
            // own offset, a stored one where the backend put it
            var stored = cxx.copy() + " + ::" + pd + "(sizeof(" + nm + "))"
            if ov && !pi {
                prev = "(" + own + ")"
            } else if pi {
                prev = "(::" + LowerTargets::zst_is() + "<" + self._type(
                    f->type_,
                    &null,
                    owner,
                ) + "> ? " + own + " : " + stored + ")"
            } else {
                prev = "(" + stored + ")"
            }

            first = false
        }

        return out
    }

    pub fn leaf(self, d: *Decl?) -> string {
        var *f? = dyn_cast_if_present<Declarations::FunctionDecl>(d)
        if f != &null && f->is_operator {
            return self.operator_name(f)
        }

        var t = DeclFacts::decl_name_tok(d)
        // The table the name was interned in is chosen BEFORE it is read: an
        // index read through the wrong table is the wrong name, and it can read
        // past that table's end: a build of the compiler crashed that way on
        // `__fwd/memory.h`'s table (31 names).
        var nfid = Speller::fid_of(d)
        // An imported enumerator's name was interned in the table of the
        // file its range lies in (DeclImport::_tok), which is not the TU of
        // the scope it lives in when a class and its nested enum sit in
        // different headers of one fill: reading the scope's table gave a
        // different identifier at that index (`Triple::UnknownVendor` came
        // out as `VendorType::mips64`). The range names the right table.
        if isa_and_present<Declarations::EnumVariantDecl>(d)
            && !is_null_addr(self._cg->ctx->sm)
            && t.range.is_valid() {
            nfid = self._cg->ctx->sm->get_fid(t.range)
        } else if DeclFacts::decl_named_by_header(d)
            && !is_null_addr(self._cg->ctx->sm)
            && !is_null_addr(self._cg->ctx->tcm)
            && t.range.is_valid() {
            // Any imported member or field, for the same reason: a class template
            // forward-declared in one header and defined in another (libc++'s
            // `<__fwd/string.h>` and `<string>`) has its members' names in
            // the defining header's table, so `basic_string<char>::npos` read
            // from the scope's came out as `cend`. A range in a file
            // with no table of its own was interned in the scope's, as
            // DeclImport::_tok falls back.
            var rf = self._cg->ctx->sm->get_fid(t.range)
            if self._cg->ctx->tcm->get_imm_table_for_fid(rf) != &null {
                nfid = rf
            }
        }

        var nm = self.tok_name(t, nfid)
        // An ADT's layout record IS the enum to C++, and takes its name.
        var *lay?   = dyn_cast_if_present<Declarations::StructDecl>(d)
        var *named? = d
        if lay != &null && lay->adt_of != &null {
            named = lay->adt_of
        }

        if Speller::is_hoisted_local(named) {
            return self._local_leaf(named, nm)
        }

        // a hoisted local class's constructor is named after the class's
        // hoisted name, or C++ sees an ordinary method
        var *cdc? = if f != &null => f->semantic_dc else => null
        if cdc != &null
            && cdc->is_type_scope()
            && Speller::is_hoisted_local(Speller::rep(cdc->dc_owner))
            && DeclFacts::decl_is_ctor(f, self._cg->ctx) {
            return self.leaf(cdc->dc_owner)
        }

        // file-scope `var _` after the first: a discard binds no name, but
        // C++ would see two globals `_` (NameResolution numbers them)
        var *gv? = dyn_cast_if_present<Declarations::VariableDecl>(d)
        if gv != &null && gv->rebind > 0 && !Speller::in_function_scope(d) {
            return LowerTargets::rebound_local(nm, gv->rebind)
        }

        if f != &null && DeclFacts::decl_unsafe_named_apart(f) {
            return LowerTargets::unsafe_overload(nm)
        }

        // the record's `op in` gives C++ its `begin()` / `end()`
        // (InterfaceEmitter::_protocol_members): its own pair steps aside
        if f != &null && OperatorFacts::cxx_range_renamed(f) {
            return LowerTargets::cxx_renamed(nm)
        }

        // A member specialization is named apart from every other member of
        // its scope struct, from the position of its own name: the same in
        // every TU, and unique in its file.
        if f != &null && f->member_spec_of != &null && !is_null_addr(self._cg->ctx->sm) {
            var at = DeclFacts::decl_name_tok(d).range.start
            if at.is_valid() {
                var lc = self._cg->ctx->sm->get_line_col(at)
                return LowerTargets::member_spec(
                    nm,
                    lc.line as u32,
                    lc.column as u32,
                )
            }
        }

        return nm
    }

    /// A hoisted local's namespace-scope name (LowerTargets::local_decl),
    /// from the position of its own name: the same in every TU, since it is
    /// a fact about the source alone. A pinned file's stem is in it
    /// (pin_stem).
    priv fn _local_leaf(self, d: *Decl?, const nm: string) -> string {
        var *r? = Speller::rep(d)
        var at  = DeclFacts::decl_name_tok(r).range.start
        var *sm = self._cg->ctx->sm
        if is_null_addr(sm) || !at.is_valid() {
            self._ice(
                unwrap!(r)->range,
                "CXXSpell: a local declaration with no source position to name it by",
            )
        }

        var lc = sm->get_line_col(at)
        return LowerTargets::local_decl(
            nm,
            lc.line as u32,
            lc.column as u32,
            pin_stem(Speller::tu_of(r)),
        )
    }

    /// The module path of a TU as strings: root name + directories + file.
    pub fn module_segments(self, tu: *TranslationUnit?) -> [string] {
        var out: [string]
        if tu == &null || is_null_addr(tu->ctx) {
            return out
        }

        var known = self._segs_of.find(tu as usize as u64)
        if known != self._segs_of.end() {
            return self._segs[known->second as usize].copy()
        }

        var opt_psym? = self._cg->psym
        if opt_psym == null {
            kairo::std::ice_fail(
                "CXXSpell: no PreprocessorSymbolTable on the CodegenContext",
            )

            return out
        }

        var psym: *PreprocessorSymbolTable = opt_psym

        // Resolve the SymbolID directly: module_base segments are
        // synthesized and carry no token, so as_string() falls back to a
        // debug rendering that is not a C++ identifier.
        var *mb = &tu->ctx->module_base
        for var i: usize = 0; i < mb->segments.size(); ++i {
            var unsafe *p = psym->resolve(mb->segments[i].name)
            if p == &null {
                kairo::std::ice_fail(
                    "CXXSpell: module_base segment is not in the PP symbol table",
                )
            }

            // A segment is a FILE or directory name, not a Kairo identifier:
            // every input is a module, and `operator.k` or
            // `01_basic.k` in the cwd is module `operator` / `01_basic`.
            out.push(Speller::cxx_segment(*p))
        }

        self._segs_of.try_emplace(tu as usize as u64, self._segs.size() as u32)
        self._segs.push(out.copy())
        return out
    }

    /// `tu` has no module path: a file outside every search dir (or one
    /// whose path a named library owns, ImportResolver::input_module_path),
    /// the driver's virtual library entry, or a tool's bare parse. Not
    /// "a command-line input": an input takes the module path an import
    /// gives it, and only these keep the pathless rules
    /// below (stem namespace, priv decls in the unnamed namespace, no header).
    pub static fn is_entry_tu(tu: *TranslationUnit?) -> bool {
        if tu == &null || is_null_addr(tu->ctx) {
            return true
        }

        return tu->ctx->module_base.segments.size() == 0
    }

    /// `d` is the program's entry: a `main` (is_main) of a file the command
    /// line names (TranslationUnit::root_input). Its TU also writes the global
    /// `int main`, which calls the ordinary function `ns::main` that every
    /// `main` is. A `main` only an import reached is that function alone.
    fn is_entry(self, d: *Decl?) -> bool {
        if !self.is_main(d) {
            return false
        }

        var *tu? = Speller::tu_of(d)
        return tu != &null && tu->root_input
    }

    /// `d` is a free function named `main` at file scope, in ANY TU: an
    /// ordinary function of its module, `ns::main` (a `main` in a `module foo
    /// { }` block is `foo::main`, and is not this).
    fn is_main(self, d: *Decl?) -> bool {
        return DeclFacts::decl_is_file_main(d, self._cg->ctx)
    }

    /// `s` as one C++ identifier: anything else becomes `_`, a leading
    /// digit gets a `_` before it, and a C++ keyword one after it
    /// (`operator` -> `operator_`; a trailing `_` cannot collide with another
    /// keyword). Names that come from FILES (module path segments and a
    /// pathless TU's stem) reach the ABI only through here
    /// (invariant 9a).
    static fn cxx_segment(const s: string) -> string {
        return cxx_segment_of(s)
    }

    /// `tu`'s first namespace segment as the module path spells it, before
    /// any rename: the module root, or a pathless TU's stem.
    pub fn top_segment(self, tu: *TranslationUnit?) -> string {
        var segs = self.module_segments(tu)
        if segs.size() > 0 {
            return segs[0].copy()
        }

        return Speller::entry_stem(tu)
    }

    /// The Kairo top segment a C++ one was renamed from (identity if none).
    static fn kairo_top_of(const c: string) -> string {
        return _ns_tops.kairo_of(c)
    }

    /// Decides the C++ spelling of every top segment in `tops` (one
    /// build's modules) that is not decided yet, and records it (NsTops).
    /// `header_global` answers whether a header of the build declares
    /// `::name` as anything but a namespace. A segment keeps its spelling
    /// unless taken; a taken one gets `_` appended until it is free. Taken:
    /// an entry-point name, `header_global`, another module's own top
    /// segment in `tops`, or another segment's recorded rename. The roots
    /// the toolchain's prebuilt objects live under (builtin, std, kairo) are
    /// never renamed: --kairo-lib builds those once for every later link.
    /// Sorted first, so the answer depends on the set of names, not on the
    /// order the graph listed them.
    pub static fn decide_tops(@inout tops: [string], header_global: fn(string) -> bool) {
        // Insertion sort: a build has a handful of roots.
        for var i: usize = 1; i < tops.size(); ++i {
            var j = i
            while j > 0 && tops[j] < tops[j - 1] {
                var tmp = tops[j].copy()
                tops[j]     = tops[j - 1].copy()
                tops[j - 1] = tmp.copy()
                j -= 1
            }
        }

        for var i: usize = 0; i < tops.size(); ++i {
            var t = tops[i].copy()
            if i > 0 && tops[i - 1] == t {
                continue
            }

            if t == builtin_root_name() || t == std_root_spelling() || t == "kairo" {
                continue
            }

            if _ns_tops.decided(t) {
                continue
            }

            var c = t.copy()
            while true {
                var taken = is_entry_point_name(c) || header_global(c.copy())
                if !taken && c != t {
                    for var j: usize = 0; j < tops.size(); ++j {
                        if tops[j] == c {
                            taken = true
                            break
                        }
                    }

                    if !taken && _ns_tops.is_target(c) {
                        taken = true
                    }
                }

                if !taken {
                    break
                }

                c += "_"
            }

            _ns_tops.record(t, c)
        }
    }

    /// A pathless TU's namespace: its FILE STEM, sanitized to a C++
    /// identifier. Two pathless TUs in one build can both define `helper`,
    /// since each one's decls live in its own stem namespace. The stem is a
    /// name the source already has.
    static fn entry_stem(tu: *TranslationUnit?) -> string {
        if tu == &null || is_null_addr(tu->ctx) || is_null_addr(tu->ctx->sm) {
            return "_"
        }

        // Only the extension comes off, as for an object's name: `a.v1.k` and
        // `a.v2.k` are two namespaces, and a dotfile keeps a name.
        return Speller::cxx_segment(
            Path::stem_of(tu->ctx->sm->get_filename(tu->fid)),
        )
    }

    /// A decl with no linkage outside its own file: `priv` or `internal` in
    /// the entry TU. It goes in an unnamed namespace NESTED in the file's,
    /// so `::<stem>::helper` still names it, since C++'s implicit using-directive
    /// reaches into the unnamed one, and qual_name is unchanged.
    ///
    /// Not when an inline or template body of the file names it
    /// (TranslationUnit::cxx_escaping): that body is compiled in every C++
    /// TU that includes the file, and calls it by external linkage.
    ///
    /// Never a function or a record: a record befriends its file's functions
    /// and records (EmitPlan::file_friends), and a friend declaration cannot
    /// reach into an unnamed namespace (an unqualified one declares a NEW
    /// `stem::f`, a qualified one matches nothing). So those keep the stem
    /// namespace and external linkage; nothing imports a pathless file, and
    /// two of them share a namespace only when their stems do, where their
    /// `pub` decls already collide.
    static fn is_anon(d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        if isa<Declarations::FunctionDecl>(d)
            || isa<Declarations::ClassDecl>(d)
            || isa<Declarations::StructDecl>(d)
            || isa<Declarations::UnionDecl>(d) {
            return false
        }

        var *tu? = Speller::tu_of(d)
        if !Speller::is_entry_tu(tu) {
            return false
        }

        var v = Speller::vis_of(d)
        if v != vis_priv() && v != vis_internal() {
            return false
        }

        if tu != &null {
            var *r? = Speller::rep(d)
            for var i: usize = 0; i < tu->cxx_escaping.size(); ++i {
                if tu->cxx_escaping[i] == d || tu->cxx_escaping[i] == r {
                    return false
                }
            }
        }

        return true
    }

    /// `d` is declared inside a function body: its semantic scope, or one
    /// enclosing it, is a function, block or lambda (FinallyLowering's guard
    /// record, its members and its local). Such a decl has no namespace: it
    /// is named by leaf, emitted inside the body, and never planned.
    ///
    /// A HOISTED local (is_hoisted_local) is the exception, and so is
    /// everything declared in one: it is emitted at namespace scope, so
    /// the walk stops at it as at a namespace. A local of one of its
    /// functions still meets that function's scope first.
    static fn in_function_scope(d: *Decl?) -> bool {
        if d == &null {
            return false
        }

        if Speller::is_hoisted_local(d) {
            return false
        }

        var *dc? = d->semantic_dc
        while dc != &null {
            if dc->is_function()
                || dc->dc_kind == DeclContextKind::Block
                || dc->dc_kind == DeclContextKind::Lambda {
                return true
            }

            if dc->is_translation_unit()
                || dc->dc_kind == DeclContextKind::Module
                || dc->dc_kind == DeclContextKind::Extension {
                return false
            }

            if dc->is_type_scope()
                && dc->dc_owner != &null
                && Speller::is_hoisted_local(dc->dc_owner) {
                return false
            }

            dc = dc->dc_parent
        }

        return false
    }

    /// `d` is a local: declared in a function body (in_function_scope), or a
    /// decl with no semantic scope at all. The parser stamps a scope only on
    /// a scope-owning local (StmtParse::_attach_local_decl), so a local
    /// variable has none, and neither does an `eval for` binding.
    static fn is_body_local(d: *Decl?) -> bool {
        return d != &null && (d->semantic_dc == &null || Speller::in_function_scope(d))
    }

    /// `d` is a `fn`, class, struct, union or enum the user wrote in a
    /// function body. C++ has no local functions, and a local class can have
    /// no member template, no static data member and no out-of-line member,
    /// so each is emitted at NAMESPACE scope instead, in the scope of the
    /// function it is written in, under a name that carries its position
    /// (LowerTargets::local_decl), and planned and emitted as any other own
    /// declaration (Compiler/Spec/Codegen.md#emitir, Local declarations). It cannot reach the
    /// function's locals (ClosureCaptures rejects that), so nothing it needs
    /// is lost by the move. A function a lowering writes beside a local one
    /// (a default's thunk) goes with it. A lowering's record
    /// (FinallyLowering's guard) is implicit and stays in the body.
    static fn is_hoisted_local(d: *Decl?) -> bool {
        if d == &null || d->is_implicit && !isa<Declarations::FunctionDecl>(d) {
            return false
        }

        if (!isa<Declarations::FunctionDecl>(d))
            && (!isa<Declarations::ClassDecl>(d))
            && (!isa<Declarations::StructDecl>(d))
            && (!isa<Declarations::UnionDecl>(d))
            && !isa<Declarations::EnumDecl>(d) {
            return false
        }

        var *dc? = d->semantic_dc
        if dc == &null {
            return false
        }

        return dc->is_function()
            || dc->dc_kind == DeclContextKind::Block
            || dc->dc_kind == DeclContextKind::Lambda
    }

    /// The scope a decl's NAMESPACE is read from: for an extension member
    /// the extension's parent (its scope struct lives in the enclosing
    /// module; owner_types supplies the struct), otherwise the decl's
    /// semantic scope.
    prot fn _home_dc(self, d: *Decl) -> *DeclContext? {
        // A function specialization is declared in its primary's namespace
        // ([temp.expl.spec]), which is another module's when it was written
        // away from the primary.
        if Speller::is_fn_spec(d) {
            var *prim? = Speller::rep(DeclFacts::decl_instantiated_from(d))

            if prim != &null && prim->semantic_dc != &null {
                return prim->semantic_dc
            }
        }

        var *lex? = d->lexical_dc
        if lex != &null && lex->dc_kind == DeclContextKind::Extension {
            return lex->dc_parent
        }

        return d->semantic_dc
    }

    /// Namespace segments (modules only) enclosing `d`, outermost first.
    pub fn ns_segments(self, d: *Decl?) -> [string] {
        return self._ns_from(self._home_dc(unwrap!(d)))
    }

    /// The namespace of what `tu` declares at file scope, as C++ spells it.
    pub fn file_namespace(self, tu: *TranslationUnit) -> [string] {
        return self._ns_from(tu)
    }

    /// `::ns::f`, the free function `f` as its module's namespace declares
    /// it, or `::ns::inner::f`, the one of that name in a namespace inside.
    fn ns_qual(self, f: *Decl?, const inner: string = "") -> string {
        var ns   = self.ns_segments(f)
        var qual = "::"
        if ns.size() > 0 {
            qual += self.ns_join(ns) + "::"
        }

        if inner.size() > 0 {
            qual += inner
            qual += "::"
        }

        return qual + self.leaf(f)
    }

    /// The namespace N of `x`'s scope struct: the scope its members are
    /// qualified from (_home_dc), read off the extension itself, so a scope
    /// has a namespace even before a member is picked.
    fn scope_ns(self, x: *Declarations::ExtensionDecl) -> [string] {
        var *dc?                = Speller::dc_of(x)
        var home: *DeclContext? = null
        if dc != &null {
            home = dc->dc_parent
        }

        return self._ns_from(home)
    }

    /// The innermost module with a name at or around `dc`, null where only
    /// the file is: each is a C++ namespace inside the file's own.
    priv static fn _named_module(dc: *DeclContext?) -> *Declarations::ModuleDecl? {
        var *at? = dc
        while at != &null && at->dc_kind != DeclContextKind::TranslationUnit {
            if at->dc_kind == DeclContextKind::Module {
                var *m? = dyn_cast_if_present<Declarations::ModuleDecl>(
                    at->dc_owner,
                )

                if m != &null && !m->is_anonymous {
                    return m
                }
            }

            at = at->dc_parent
        }

        return &null
    }

    /// The template record `d` is an instance or a specialization of, or
    /// `d` itself, as its representative.
    pub static fn template_of(d: *Decl?) -> *Decl? {
        return Speller::rep(DeclFacts::decl_pattern(Speller::rep(d)))
    }

    /// A friend line of record `d` can name the scope struct of `x`, an
    /// extension in `d`'s own file. One that extends `d` is named with its
    /// namespace, whichever that is. Any other is named bare, which declares
    /// it in `d`'s namespace, so it is one only where that is `x`'s too.
    pub static fn befriends_scope(d: *Decl?, x: *Declarations::ExtensionDecl) -> bool {
        var *t? = if (x->target != &null) => (canon_unqual(unwrap!(x->target)->canonical)) else => &null
        if isa_and_present<RecordType>(t)
            && Speller::template_of(cast<RecordType>(unwrap!(t))->decl) == Speller::template_of(
                d,
            ) {
            return true
        }

        var *own? = Speller::dc_of(x)
        var *a? = if (own != &null) => (Speller::_named_module(own->dc_parent)) else => &null
        var *b? = if (d != &null) => (Speller::_named_module(d->semantic_dc)) else => &null
        while a != &null && b != &null {
            if DeclFacts::decl_name(a) != DeclFacts::decl_name(b) {
                return false
            }

            a = Speller::_named_module(a->dc_parent)
            b = Speller::_named_module(b->dc_parent)
        }

        return a == &null && b == &null
    }

    priv fn _ns_from(self, home: *DeclContext?) -> [string] {
        var mods = llvm::SmallVector<string, 2>()
        var *m?  = Speller::_named_module(home)
        while m != &null {
            mods.push_back(self.tok_name(m->name, Speller::fid_of(m)))
            m = Speller::_named_module(m->dc_parent)
        }

        var *tu? = Speller::tu_of_dc(home)
        var out  = self.module_segments(tu)
        // An entry TU declares no module, so module_segments gives nothing;
        // its file stem is the namespace instead.
        if out.size() == 0 {
            out.push(Speller::entry_stem(tu))
        }

        // Only the first segment is at global scope, so only it can meet a
        // header's `::malloc` or the program's `int main`.
        if !self.kairo_top {
            out[0] = _ns_tops.spelling(out[0])
        }

        for var i: usize = 0; i < mods.size(); ++i {
            out.push(mods[mods.size() - 1 - i].copy())
        }

        return out
    }

    /// `__kairo_ext_<X>`: the struct whose static members are `x`'s (and
    /// every other extend of X in the same namespace N). X is the target's
    /// leaf when the target is declared in N itself, nested owners joined
    /// with `__` (`__kairo_ext_Outer__Inner`); otherwise its FULL path joined
    /// with `__` (`__kairo_ext_a__Point`), because an `impl` extend in an
    /// interface's file can target two modules' `Point`s, and one struct per
    /// leaf would hold both or be defined twice. A generic record is named
    /// by its primary, a builtin by its Kairo spelling (`__kairo_ext_i32`).
    /// A block of one instance or a partial target has its own struct
    /// (_ext_instance_suffix). Deterministic, and a function of the source
    /// tree alone (invariant 9a).
    ///
    /// A conditional block (ExtensionDecl::gate) is in a scope of its own,
    /// `__kairo_ext_<X>__if__<paths>`: it is defined only in the
    /// translation units that use it, and the unconditional scope of the
    /// same target must be one text in all of them.
    ///
    /// The struct holds one file's blocks (EmitPlan::_scope_for), so a file
    /// that pins its module path has its stem in the name: another file of
    /// the module may extend the same target.
    fn ext_scope_name(self, x: *Declarations::ExtensionDecl) -> string {
        var base = self._ext_scope_base(x) + LowerTargets::in_file(
            pin_stem(Speller::tu_of(x)),
        )

        if x->gate != &null {
            return base + "__if__" + unwrap!(x->gate)->scope
        }

        return base
    }

    priv fn _ext_scope_base(self, x: *Declarations::ExtensionDecl?) -> string {
        if x == &null || x->target == &null || unwrap!(x->target)->canonical == &null {
            kairo::std::ice_fail(
                "CXXSpell: extension with an unresolved target reached codegen",
            )
        }

        var *c? = canon_unqual(unwrap!(x->target)->canonical)
        var s   = LowerTargets::ext_scope_prefix()
        if isa_and_present<BuiltinType>(c) {
            return s + builtin_info(cast<BuiltinType>(unwrap!(c))->builtin)->spelling
        }

        // `extend [i32; 2]`: a fixed array is neither a record nor a
        // builtin; its scope is named from its C++ spelling, which is a
        // function of the type and the target (an `isize` element is `long`
        // or `long long`), never of the build order. A scope struct never
        // crosses targets, so that is as stable as it needs to be.
        if isa_and_present<FixedArrayType>(c) && !unwrap!(c)->is_dependent() {
            return s + "arr__" + Speller::_path_ident(self._type(c))
        }

        // `extend i32?`, `extend <T> [T]?`: a nullable is its
        // `::builtin::Null<T>` record to C++, but EmitPlan keys a
        // non-record target's scope by the exact canonical (_same_scope), so
        // each nullable gets its own struct, named from its C++ spelling as
        // a fixed array's is: a function of the type and the target alone.
        if isa_and_present<NullableType>(c) {
            return s + "nul__" + Speller::_path_ident(self._type(c))
        }

        // A lane type is named by its reserved spelling, which no user
        // declaration can take (`__kairo_ext___builtin_f32x4`).
        if isa_and_present<LaneVectorType>(c) {
            return s + cast<LaneVectorType>(unwrap!(c))->spelling()
        }

        if !isa_and_present<RecordType>(c) {
            self._ice(
                x->range,
                "CXXSpell: extension of a non-record, non-builtin target; no scope naming rule for it yet",
            )
        }

        var *prim? = Speller::rep(
            DeclFacts::decl_pattern(Speller::rep(cast<RecordType>(unwrap!(c))->decl)),
        )

        var inst = self._ext_instance_suffix(unwrap!(x), cast<RecordType>(unwrap!(c)))
        if DeclFacts::decl_is_imported(prim) {
            return s + Speller::_path_ident(DeclFacts::decl_cxx_spelling(prim)) + inst
        }

        var tns  = self.ns_segments(prim)
        var sns  = self.scope_ns(x)
        var same = tns.size() == sns.size()
        for var i: usize = 0; same && i < tns.size(); ++i {
            if tns[i] != sns[i] {
                same = false
            }
        }

        if !same {
            for var i: usize = 0; i < tns.size(); ++i {
                s += tns[i]
                s += "__"
            }
        }

        var ow = self.owner_types(prim)
        for var i: usize = 0; i < ow.size(); ++i {
            s += ow[i]
            s += "__"
        }

        return s + self.leaf(prim) + inst
    }

    /// "" when `x`'s target is its record over x's own parameters in order
    /// (`extend Point`, `extend <K> Box<K>`): those members serve every
    /// instance, from the record's one struct. Any other target
    /// (`Box<i32>`, `Box<*X>`, `Pair<B, A>`, `L<i32>::P`) gets a struct of
    /// its own: a static has no receiver, so two instances' statics in one
    /// struct are C++ overloads, and clang would pick between them by the
    /// argument, not the one Kairo's call resolved to. The suffix is
    /// `__of_` and the target's arguments (`Box<i32>`'s struct is
    /// `__kairo_ext_Box__of_signed_sint`), or for a member of an instance
    /// `__at_`, the instance, `::` and the arguments.
    priv fn _ext_instance_suffix(self, x: *Declarations::ExtensionDecl, r: *RecordType) -> string {
        if r->outer == &null
            && !Speller::is_record_spec(r->decl)
            && self._own_args(r, Speller::rep(x)) {
            return ""
        }

        var t = self._scope_args_text(r, x)
        if r->outer != &null {
            return "__at_" + Speller::_ident_of_spelling(t)
        }

        return "__of_" + Speller::_ident_of_spelling(t[1..t.size() - 1].copy())
    }

    /// `r`'s template arguments as C++ spells them (args_str, `<signed
    /// int>`; a specialization's own, spec_suffix, when `r` names it with
    /// none), behind `outer::` for a member of an instance, and the same
    /// text wherever a scope's name is asked for: the declaration, a call,
    /// a header and every TU must name one struct. So the modes that change
    /// a type's text by where it is written are off (may_alias, a hidden
    /// local's `auto`, a header's lane spelling), and `x`'s own parameters
    /// are spelled by position (`__kairo_ft0`), so two blocks of one partial
    /// target agree. The arguments alone: an interface target (`extend
    /// I<i32>`) has no C++ type to spell.
    priv fn _scope_args_text(self, r: *RecordType, x: *Declarations::ExtensionDecl) -> string {
        var ma = false
        if !is_null_addr(self._cg) {
            ma                  = self._cg->may_alias
            self._cg->may_alias = false
        }

        var ah   = self.auto_hidden
        var il   = self.inline_lanes
        var *rn? = self.rename_tparams
        var vn   = self.void_names_off
        self.void_names_off = true
        self.auto_hidden    = false
        self.inline_lanes   = false
        self.rename_tparams = x
        var v: [*Type]
        for var i: usize = 0; i < r->args.size(); ++i {
            v.push(r->args[i])
        }

        var out = if (v.size() > 0) => (self.args_of(v, r->decl)) else => self.spec_suffix(r->decl)
        if out.size() == 0 {
            out = "<>"
        }

        if r->outer != &null {
            out = self._type(r->outer) + "::" + out
        }

        self.auto_hidden    = ah
        self.inline_lanes   = il
        self.rename_tparams = rn
        self.void_names_off = vn
        if !is_null_addr(self._cg) {
            self._cg->may_alias = ma
        }

        return out
    }

    /// `sp`, a C++ type's spelling, as one identifier: a leading `::`
    /// dropped, a space dropped unless it parts two identifier bytes,
    /// letters and digits kept, every other byte `_` and one more (`::`
    /// `__`, `_` `_u`, space `_s`, `<` `_l`, `>` `_g`, `,` `_c`, `*` `_p`,
    /// `&` `_r`, anything else `_x` and two hex digits): `signed int *` is
    /// `signed_sint_p`. A prefix code over the tokens, so two types never
    /// give one name, which _path_ident does not promise (`int*` and
    /// `int&` are both `int_` there): two instances sharing a struct is
    /// the wrong call again, silently.
    static fn _ident_of_spelling(const sp: string) -> string {
        var hex       = "0123456789ABCDEF"
        var out       = ""
        var i:  usize = 0
        if sp.size() >= 2 && sp.data()[0] == (':' as u8) && sp.data()[1] == (':' as u8) {
            i = 2
        }

        while i < sp.size() {
            var ch = sp.data()[i]
            i += 1
            if ch == (' ' as u8)
                && !(i >= 2
                    && is_ident_char(sp.data()[i - 2])
                    && i < sp.size()
                    && is_ident_char(sp.data()[i])) {
                continue
            }

            if is_digit(ch) || (is_ident_start(ch) && ch != ('_' as u8)) {
                out.push(ch)
                continue
            }

            out += "_"
            if ch == (':' as u8) && i < sp.size() && sp.data()[i] == (':' as u8) {
                out += "_"
                i += 1
            } else if ch == ('_' as u8) {
                out += "u"
            } else if ch == (' ' as u8) {
                out += "s"
            } else if ch == ('<' as u8) {
                out += "l"
            } else if ch == ('>' as u8) {
                out += "g"
            } else if ch == (',' as u8) {
                out += "c"
            } else if ch == ('*' as u8) {
                out += "p"
            } else if ch == ('&' as u8) {
                out += "r"
            } else {
                var b = ((ch) as u32)
                out += "x"
                out.push(hex.data()[(b >> 4) as usize])
                out.push(hex.data()[(b & 15) as usize])
            }
        }

        return out
    }

    /// `::ns::Point` as `ns__Point`: `::` becomes `__`, the leading one is
    /// dropped, and anything else that is not an identifier byte is `_`.
    static fn _path_ident(const sp: string) -> string {
        var out       = ""
        var i:  usize = 0
        if sp.size() >= 2 && sp.data()[0] == (':' as u8) && sp.data()[1] == (':' as u8) {
            i = 2
        }

        while i < sp.size() {
            var ch = sp.data()[i]
            if ch == (':' as u8) && i + 1 < sp.size() && sp.data()[i + 1] == (':' as u8) {
                out += "__"
                i += 2
                continue
            }

            var ok = is_ident_char(ch)
            if ok {
                out.push(ch)
            } else {
                out += "_"
            }

            i += 1
        }

        return out
    }

    /// Enclosing TYPE names for a nested decl, outermost first. An extension
    /// member's one owner is its scope struct.
    pub fn owner_types(self, d: *Decl?) -> [string] {
        var *x? = DeclFacts::decl_extension_of(d)
        if x != &null {
            var one: [string]
            one.push(self.ext_scope_name(x))
            return one
        }

        var rev  = llvm::SmallVector<string, 2>()
        var *dc? = self._home_dc(unwrap!(d))
        while dc != &null && dc->is_type_scope() {
            if dc->dc_kind != DeclContextKind::Extension {
                rev.push_back(self.leaf(Speller::rep(dc->dc_owner)))
            }

            dc = dc->dc_parent
        }

        var out: [string]
        for var i: usize = 0; i < rev.size(); ++i {
            out.push(rev[rev.size() - 1 - i].copy())
        }

        return out
    }

    /// `::ns::Outer::Inner`. An entry-TU decl's segment is its file stem, so
    /// `::stem::Name` is the same name whether the decl is `pub` or `priv`:
    /// C++'s implicit using-directive reaches into the nested unnamed
    /// namespace `priv` puts it in, and qual_name never has to know.
    /// `q`, an imported enum's C++ name, cut before an unnamed segment:
    /// clang prints `enum { a };` as `::ns::(unnamed enum at f.h:2:16)`,
    /// which is no C++ name. An unnamed enum is never scoped, so its
    /// enumerators are its enclosing scope's (`::clang::diag::err_x`);
    /// `::` alone is the global scope.
    priv static fn _unnamed_scope_cut(q: string) -> string {
        for var i: usize = 0; i < q.size(); ++i {
            if q.data()[i] == ('(' as u8)
                && i >= 2
                && q.data()[i - 1] == (':' as u8)
                && q.data()[i - 2] == (':' as u8) {
                // The text before the segment ends in `::`; drop it.
                return q[0..i - 2].copy()
            }
        }

        return q
    }

    pub fn qual_name(self, d: *Decl?) -> string {
        if Speller::in_function_scope(d) {
            return self.leaf(d)
        }

        var *r? = Speller::rep(d)
        if DeclFacts::decl_is_imported(r) {
            return DeclFacts::decl_cxx_spelling(r)
        }

        // A Kairo definition of a C++-declared function is called by
        // the C++ name, not under the module it is written in.
        var *rf? = dyn_cast_if_present<Declarations::FunctionDecl>(r)
        if rf != &null && Speller::defines_foreign(rf) {
            return DeclFacts::decl_cxx_spelling(
                unsafe (rf->first_decl() as *Declarations::FunctionDecl),
            )
        }

        // An imported enumerator has no import facts of its own (DeclImport
        // makes a bare EnumVariantDecl), so without this case it would fall
        // through to the Kairo path below and be spelled under its header's
        // module (`::memory_order::std::memory_order::relaxed`), which names
        // nothing in C++. Its C++ name is its enum's scope: `E::b` is legal
        // C++11 for a scoped and an unscoped enum alike.
        if isa_and_present<Declarations::EnumVariantDecl>(r) {
            var *hdc? = self._home_dc(unwrap!(r))
            if hdc != &null && hdc->is_type_scope() && hdc->owner_decl() != &null {
                var *en? = Speller::rep(hdc->owner_decl())
                if DeclFacts::decl_is_imported(en) {
                    return Speller::_unnamed_scope_cut(
                        DeclFacts::decl_cxx_spelling(en),
                    ) + "::" + self.leaf(r)
                }
            }
        }

        // A member under a class template or a specialization (an enumerator
        // of `G<T>::E`, a static of `G<T>::P` or of `G<i32>`): the plain
        // `::ns::G::P::f` names the template without arguments, which C++
        // rejects. Spell the owner chain over its own parameters, as the
        // owner's body sees it (the same path a nested type takes); valid
        // anywhere in that body, which is the only place such a member is
        // named without an instance (one named through an instance takes
        // the step's qualifier instead). A nested type keeps its own path
        // (_record_name), and an extension member its scope struct.
        var member = isa_and_present<Declarations::EnumVariantDecl>(r)
            || isa_and_present<Declarations::FieldDecl>(r)
            || isa_and_present<Declarations::FunctionDecl>(r)
        if member && DeclFacts::decl_extension_of(r) == &null {
            var gq = self._generic_owner_qual(r)
            if gq.size() > 0 {
                return gq + "::" + self.leaf(r)
            }
        }

        var s  = ""
        var ns = self.ns_segments(r)
        for var i: usize = 0; i < ns.size(); ++i {
            s += "::"
            s += ns[i]
        }

        var ow = self.owner_types(r)
        for var i: usize = 0; i < ow.size(); ++i {
            s += "::"
            s += ow[i]
        }

        s += "::"
        s += self.leaf(r)
        return s
    }

    /// `ns::a::b {` as `namespace a::b`, or "" for the entry TU.
    fn ns_join(self, const segs: [string]) -> string {
        var s = ""
        for var i: usize = 0; i < segs.size(); ++i {
            if i > 0 {
                s += "::"
            }

            s += segs[i]
        }

        return s
    }
}
