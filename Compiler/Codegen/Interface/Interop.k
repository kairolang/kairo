/// --- The Kairo Project ------------------ Codegen/Interface/Interop.k --- ///
///
///   InterfaceEmitter, part: the C++ interop members. The factories C++ code
///   constructs ADT variants with
///   (Compiler/Spec/Interop.md#constructing-adt-variants-from-c) and a record's
///   C++ allocation operators
///   (Compiler/Spec/Codegen.md#c-allocation-operators).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import AST::Context::DeclContext::DeclContext
import AST::DeclFacts
import AST::LangItems::{
    ABORT_EXIT_CODE,
    GlobalAllocFn,
    HandlerKind,
    LowerTargets,
    cxx_std_name,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::canon_unqual
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Types::FixedArrayType
import Codegen::Interface::Enums
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::{
    PlanMode,
    PlanTier,
}
import Codegen::Spell::Spell::Speller
import Location::SourceRange::SourceRange

extend InterfaceEmitter {
    /// # C++ factories (Compiler/Spec/Interop.md#constructing-adt-variants-from-c)
    ///
    /// `static E V(fields...)` per variant of ADT `en`, for C++ that
    /// includes the module (a header, `#include "x.k"`): the tag form
    /// `E{::__kairo_vt<I>{}, ...}` is the record's internal shape, not an API.
    /// Never in the module's own object (PlanMode::Preamble): no Kairo code
    /// calls them, and each would be a body every Kairo TU compiles for
    /// nothing. Written into both bodies an ADT can have (_adt_def and
    /// _niche_record, the generic one's partial specialization included),
    /// so the name resolves whichever layout C++ picks.
    ///
    /// Each is a member TEMPLATE over an unused, defaulted parameter, which
    /// keeps the call spelling `E::V(...)` and is load-bearing twice:
    ///   - a generic ADT's header names its instances `extern template`,
    ///     and the module's object (the explicit instantiation) has no
    ///     factories; a plain inline member of such an instance is only
    ///     referenced from the C++ TU, never emitted (undefined symbol at
    ///     -O0). A member template is not covered by the explicit
    ///     instantiation, so the C++ TU instantiates it itself.
    ///   - a non-generic payload that is not movable (or not copyable) must
    ///     not break the whole header: the payload the lambda builds is
    ///     spelled through the dummy parameter, so the move out of the
    ///     by-value parameter is checked at a call, not at definition.
    ///
    /// Not written: a pack-expanded variant (one name, one expansion per
    /// payload type: no single signature), a variant with an array field (a
    /// C++ parameter of array type is a pointer), and the panic result type
    /// (adt_site_field / adt_void_unit: its site slot and `void` payload
    /// have their own C++ view, Compiler/Spec/Panic.md).
    prot fn _adt_factories(self,
                           en:       *Declarations::EnumDecl,
                           lay:      *Declarations::StructDecl,
                           const nm: string,
                           generic:  bool) {
        if self._plan->mode() == PlanMode::Preamble {
            return
        }

        if en->adt_site_field != &null || en->adt_void_unit {
            return
        }

        var d:    *Decl = en
        var mk          = LowerTargets::adt_factory_param()
        var nx          = self._adt_noexcept()
        var vt          = "::" + LowerTargets::adt_variant_tag()
        var names       = self._adt_factory_names(en, lay, nm, mk)
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v == &null || names[i].is_empty() {
                continue
            }

            var tag  = vt.copy() + f"<{i}>" + "{}"
            var head = "template <class " + mk + " = void> static " + nm + " " + names[i] + "("
            if v->adt_member == &null {
                self._cg->out()->spell(
                    v->name.range,
                    head + ")" + nx + " { return " + nm + "(" + tag + "); }",
                )

                continue
            }

            // Parameters as the field constructor spells them (_field_ctor):
            // by value, each moved on unless its move is its copy. A field
            // named like the record or the dummy would shadow the name the
            // body spells, so only its parameter moves aside.
            var ps   = ""
            var vals = ""
            for var j: usize = 0; j < v->payload.size(); ++j {
                var *f = v->payload[j]
                var pn = self._spell->leaf(f)
                while pn == nm || pn == mk {
                    pn += "_"
                }

                var t = self._spell->decl(f->type_, "", &null, d)
                if j > 0 {
                    ps += ", "
                    vals += ", "
                }

                ps += self._spell->decl(f->type_, pn, &null, d)
                vals += if (self._scalar(f->type_)) => (pn)
                        else => "static_cast<" + t + "&&>(" + pn + ")"
            }

            var body = ""
            if v->adt_ctor == Declarations::AdtCtorForm::Fields {
                // The field constructor (a prefix-tagged record's included,
                // which writes the tag itself): every field moves as bytes.
                body = nm.copy() + "(" + tag + ", " + vals + ")"
            } else {
                // The lambda constructor builds the payload in place, as a
                // generic body's site does (EmitIR: `T(tag, [&]() -> P {
                // return {...}; })`). A generic record's payload is a
                // dependent type already; a concrete one is made dependent
                // on the dummy (see above).
                var p = self._spell->leaf(self._payload_struct_of(v))
                if !generic {
                    p = "__type_pack_element<0, " + p + ", " + mk + ">"
                }

                body = nm.copy() + "(" + tag + ", [&]()" + nx + " -> " + p + " { return { " + vals + " }; })"
            }

            self._cg->out()->spell(
                v->name.range,
                head + ps + ")" + nx + " { return " + body + "; }",
            )
        }
    }

    /// # C++ allocation operators (Compiler/Spec/Codegen.md#c-allocation-operators)
    ///
    /// Class-scope `operator new` / `operator delete` for record `d` (a
    /// class, a struct, an ADT enum; generic or not), so a C++ `new X` /
    /// `delete p` / `new X[n]` / `delete[] p` takes its storage from Kairo's
    /// allocator rather than C++'s global heap, and a C++ global `operator
    /// new` override does not reach a Kairo object. Written where the record
    /// is C++-facing (PlanMode Header / Include), like _adt_factories, and in
    /// the module's own object only for a class with a virtual destructor
    /// (_cxx_alloc_here).
    ///
    /// Which allocator: the program's GLOBAL one, the kairo_global_* symbols
    /// (Lib/rt/global_alloc.h) Kairo's `Global` calls when a program sets
    /// one and the runtime defines weakly as `System` when none does. Not
    /// the scope stack: a C++ `delete` inside an open allocator scope must
    /// still give a global block back to the global heap
    /// (c-cpp-memory.mdx). Always the global one: a class cannot declare
    /// its own allocator (SC149E).
    ///
    /// Pairing with create / destroy: a single object asks for (sizeof X,
    /// alignof X), the size and alignment `create<X>` asks for and
    /// `destroy` frees with, so a C++ `delete` of a Kairo-created object (no
    /// scope open) and a Kairo `destroy` of a C++-newed one each free a
    /// block the way it was made. Arrays never cross to Kairo; they ask for
    /// at least 2 * sizeof(void*) so the array cookie is aligned. The
    /// sized `operator delete` is the only usual one declared: C++ then
    /// always passes the size (and gives every `new X[n]` a cookie to
    /// remember it), which System's small-block free needs.
    ///
    /// Failure: the throwing forms never return null (they are not
    /// noexcept, so the new-expression has no null test) and never throw:
    /// they crash with Kairo's out-of-memory message and exit code 134, as
    /// the default OOM hook does (`__kairo_cxx_got`); `new (std::nothrow)
    /// X` returns null. A program's `@oom_handler` is asked first, and the
    /// allocation tried again for as long as it says so. The placement form is
    /// declared too: a class-scope `operator new` hides the global ones, and
    /// `new (p) X(...)` (`__kairo_construct_at`, C++ users) must still work.
    ///
    /// Each is `exclude_from_explicit_instantiation`: a generic record's
    /// header names its instances `extern template`, and the module's
    /// explicit instantiation (Preamble text) has no operators, so C++ must
    /// instantiate them itself (the reason _adt_factories are templates;
    /// an allocation function may not be one).
    prot fn _cxx_alloc_ops(self, d: *Decl, const nm: string, at: SourceRange) {
        if !self._cxx_alloc_here(d) {
            return
        }

        if DeclFacts::decl_ffi_tag_target(d) != &null {
            return
        }

        var z  = LowerTargets::cxx_size_t()
        var av = "::" + cxx_std_name() + "::" + LowerTargets::cxx_align_val_t()
        var nt = "const ::" + cxx_std_name() + "::" + LowerTargets::cxx_nothrow_t() + "&"
        var x = LowerTargets::attr_exclude_from_instantiation() + "static "
        var free_fn = "::" + LowerTargets::global_alloc_symbol(
            GlobalAllocFn::Free,
        )

        var one = "alignof(" + nm + ")"
        var arr = "(alignof(" + nm + ") > 2 * sizeof(void*) ? alignof(" + nm + ") : 2 * sizeof(void*))"
        var forms: llvm::SmallVector<string, 16>
        for var k: usize = 0; k < 2; ++k {
            var fnm = if (k == 0) => ("operator new") else => "operator new[]"
            var al  = if (k == 0) => (one.copy()) else => arr.copy()
            forms.push_back(
                x.copy() + "void* " + fnm + "(" + z + " n) { return " + self._cxx_alloc_call(
                    al,
                    "false",
                ) + "; }",
            )

            forms.push_back(
                x.copy() + "void* " + fnm + "(" + z + " n, " + av + " a) { return " + self._cxx_alloc_call(
                    "static_cast<" + z + ">(a)",
                    "false",
                ) + "; }",
            )

            forms.push_back(
                x.copy() + "void* " + fnm + "(" + z + " n, " + nt + ") noexcept { return " + self._cxx_alloc_call(
                    al,
                    "true",
                ) + "; }",
            )

            forms.push_back(
                x.copy() + "void* " + fnm + "(" + z + " n, " + av + " a, " + nt + ") noexcept { return " + self._cxx_alloc_call(
                    "static_cast<" + z + ">(a)",
                    "true",
                ) + "; }",
            )

            forms.push_back(
                x.copy() + "void* " + fnm + "(" + z + ", void* p) noexcept { return p; }",
            )
        }

        for var k: usize = 0; k < 2; ++k {
            var fnm = if (k == 0) => ("operator delete") else => "operator delete[]"
            var al  = if (k == 0) => (one.copy()) else => arr.copy()
            forms.push_back(
                x.copy() + "void " + fnm + "(void* p, " + z + " n) noexcept { if (p) " + free_fn + "(static_cast<unsigned char*>(p), n ? n : 1, " + al + "); }",
            )

            forms.push_back(
                x.copy() + "void " + fnm + "(void* p, " + z + " n, " + av + " a) noexcept { if (p) " + free_fn + "(static_cast<unsigned char*>(p), n ? n : 1, static_cast<" + z + ">(a)); }",
            )
        }

        for var i: usize = 0; i < forms.size(); ++i {
            self._cg->out()->spell(at, forms[i])
        }
    }

    /// What an `operator new` returns: `n` bytes (one for none) at `al` from
    /// the program's global allocator, through the null test (_cxx_alloc_
    /// helpers). A class cannot declare an allocator of its own (SC149E), so
    /// there is nothing else to route to. In a program with an
    /// `@oom_handler` the test is also given the size and the alignment: it
    /// allocates again when the handler says to.
    priv fn _cxx_alloc_call(self, const al: string, const nothrow: string) -> string {
        var size = "n ? n : 1"
        var s = "::" + LowerTargets::cxx_alloc_got() + "(::" + LowerTargets::global_alloc_symbol(
            GlobalAllocFn::Alloc,
        ) + "(" + size + ", " + al + "), "

        if self._cg->opts.oom_handler {
            s += size + ", " + al + ", "
        }

        return s + nothrow + ")"
    }

    /// Record `d` gets _cxx_alloc_ops in this text. Every record in C++-facing
    /// text. In the module's own object (Preamble) only a class with a
    /// virtual destructor: C++ emits its deleting destructor there, beside
    /// the vtable, and a `delete` of it from C++ (through a base or not)
    /// runs that one, which must free through the class's `operator delete`
    /// or a block `operator new` took from Kairo's allocator goes back to the
    /// global heap. So a `@cxx::new` / `@cxx::delete` of such a class in Kairo
    /// code finds them too, and pairs with a C++ `delete` / `new` of it. No
    /// other record needs them there: create / destroy call the allocator
    /// themselves, and a non-virtual `delete` is resolved at the C++ call.
    prot fn _cxx_alloc_here(self, d: *Decl?) -> bool {
        if self._plan->mode() != PlanMode::Preamble {
            return true
        }

        return Speller::has_virtual_dtor(d, 0, true)
    }

    /// What _cxx_alloc_ops calls, once per header or host TU: the allocator
    /// and crash entry points (C linkage, the runtime's; declared exactly as
    /// rt/global_alloc.h and rt/crash.h do, so a TU with both agrees: GNU
    /// `noreturn`, which may follow a first declaration without it, unlike
    /// `[[noreturn]]`, which clang then refuses), the
    /// two library types the operator signatures name (opaque, so the
    /// header needs no <new>; <new> before or after defines the same
    /// ones), and the null test the throwing forms share.
    priv fn _cxx_alloc_helpers(self, header: bool) {
        var at = self._tu_at()
        var z  = LowerTargets::cxx_size_t()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::cxx_alloc_guard(),
            )
        }

        if header {
            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::cxx_alloc_guard(),
            )
        }

        self._cg->out()->spell(
            at,
            "namespace " + cxx_std_name() + " { enum class " + LowerTargets::cxx_align_val_t() + " : " + z + "; struct " + LowerTargets::cxx_nothrow_t() + "; }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "extern \"C\" unsigned char* " + LowerTargets::global_alloc_symbol(
                GlobalAllocFn::Alloc,
            ) + "(" + z + " size, " + z + " align) noexcept;",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "extern \"C\" void " + LowerTargets::global_alloc_symbol(
                GlobalAllocFn::Free,
            ) + "(unsigned char* ptr, " + z + " size, " + z + " align) noexcept;",
        )

        self._cg->out()->brk()
        var user = self._cg->opts.crash_handler
        var exit = LowerTargets::crash_exit(user)
        if user {
            self._cg->out()->spell(at, LowerTargets::crash_handler_decl(z))
        } else {
            self._cg->out()->spell(
                at,
                "extern \"C\" __attribute__((noreturn)) void " + exit + "(const unsigned char* msg, " + z + " len, int code) noexcept;",
            )
        }

        self._cg->out()->brk()
        // The default OOM hook's message and status (alloc_raw.k default_oom).
        // The message has no byte a C string literal must escape.
        var oom = LowerTargets::oom_message()
        var die = "::" + exit + "(reinterpret_cast<const unsigned char*>(\"" + oom + "\"), " + f"{oom.size()}" + ", " + f"{ABORT_EXIT_CODE}" + "); "
        var failed = LowerTargets::clang_expect() + "(p == nullptr, 0) && !nothrow"
        if self._cg->opts.oom_handler {
            // The program's handler first, as an allocation in Kairo code
            // has it (alloc_raw.k oom_retry): true is another try, with the
            // size and alignment _cxx_alloc_call passes for it.
            self._cg->out()->spell(at, LowerTargets::oom_handler_decl(z))
            self._cg->out()->brk()
            self._cg->out()->spell(
                at,
                "inline void* " + LowerTargets::cxx_alloc_got() + "(unsigned char* p, " + z + " n, " + z + " a, bool nothrow) noexcept { " + "while (" + failed + ") { if (!::" + LowerTargets::handler_symbol(
                    HandlerKind::Oom,
                ) + "(n, a)) " + die + "p = ::" + LowerTargets::global_alloc_symbol(
                    GlobalAllocFn::Alloc,
                ) + "(n, a); } return p; }",
            )
        } else {
            self._cg->out()->spell(
                at,
                "inline void* " + LowerTargets::cxx_alloc_got() + "(unsigned char* p, bool nothrow) noexcept { " + "if (" + failed + ") " + die + "return p; }",
            )
        }

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// `::__kairo_ix(i, n)` (LowerTargets::index_check), the index of a
    /// checked fixed-array subscript, and its cold path. The comparison is
    /// in the index's own type, made unsigned for a signed one after the
    /// `i < 0` test, so no index wider than usize wraps into range. The
    /// cold path works in usize and never divides, so no target links a
    /// division helper for it; an index wider than usize prints truncated.
    /// The message is the library's for a container ("index I is out of bounds
    /// for length N"), written to a stack buffer without allocating: 6 + 1
    /// + 20 + 29 + 20 bytes at most.
    priv fn _index_check_helpers(self, header: bool) {
        var at = self._tu_at()
        var z  = LowerTargets::cxx_size_t()
        if header {
            self._cg->out()->directive(
                at,
                "#ifndef " + LowerTargets::index_check_guard(),
            )

            self._cg->out()->directive(
                at,
                "#define " + LowerTargets::index_check_guard(),
            )
        }

        // crash.h declares the same function; this matches it, noexcept
        // included, so either may come first. In a program with a
        // `@crash_handler` the failure goes to it instead.
        var user = self._cg->opts.crash_handler
        var die  = "::" + LowerTargets::rt_crash() + "(b, at);"
        if user {
            die = "::" + LowerTargets::crash_exit(true) + "(b, at, " + f"{ABORT_EXIT_CODE}" + ");"
            self._cg->out()->spell(at, LowerTargets::crash_handler_decl(z))
        } else {
            self._cg->out()->spell(
                at,
                "extern \"C\" __attribute__((noreturn)) void " + LowerTargets::rt_crash() + "(const unsigned char* msg, " + z + " len) noexcept;",
            )
        }

        self._cg->out()->brk()
        var lead = "for (const char* p = \"index \"; *p; ++p) { b[at++] = static_cast<unsigned char>(*p); } "
        var mid = "for (const char* p = \" is out of bounds for length \"; *p; ++p) { b[at++] = static_cast<unsigned char>(*p); } "
        // Digits by subtracting powers of ten, with no division: a target
        // with no divide instruction links no runtime division helper.
        var di = "{ " + z + " pw[20]; int np = 0; " + z + " q = 1; pw[np++] = 1; while (q <= static_cast<" + z + ">(-1) / 10 && q * 10 <= i) { q *= 10; pw[np++] = q; } while (np > 0) { " + z + " w = pw[--np]; unsigned char c = 48; while (i >= w) { i -= w; ++c; } b[at++] = c; } } "
        var dn = "{ " + z + " pw[20]; int np = 0; " + z + " q = 1; pw[np++] = 1; while (q <= static_cast<" + z + ">(-1) / 10 && q * 10 <= n) { q *= 10; pw[np++] = q; } while (np > 0) { " + z + " w = pw[--np]; unsigned char c = 48; while (n >= w) { n -= w; ++c; } b[at++] = c; } } "
        var fail_body = "unsigned char b[80]; " + z + " at = 0; " + lead + "if (neg) { b[at++] = 45; i = 0 - i; } " + di + mid + dn + die
        // A freestanding image links no runtime: with no handler of the
        // program's to tell, the check traps.
        if self._cg->opts.freestanding && !user {
            fail_body = "(void)i; (void)neg; (void)n; __builtin_trap();"
        }

        self._cg->out()->spell(
            at,
            "[[gnu::cold, gnu::noinline]] __attribute__((noreturn)) inline void " + LowerTargets::index_fail() + "(" + z + " i, bool neg, " + z + " n) noexcept { " + fail_body + " }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            "template <class I> [[gnu::always_inline]] constexpr I " + LowerTargets::index_check() + "(I i, " + z + " n) noexcept { " + "if constexpr (__is_signed(I)) { if (__builtin_expect(i < 0 || static_cast<__make_unsigned(I)>(i) >= n, 0)) { ::" + LowerTargets::index_fail() + "(static_cast<" + z + ">(i), i < 0, n); } } " + "else { if (__builtin_expect(i >= n, 0)) { ::" + LowerTargets::index_fail() + "(static_cast<" + z + ">(i), false, n); } } " + "return i; }",
        )

        self._cg->out()->brk()
        if header {
            self._cg->out()->directive(at, "#endif")
        }
    }

    /// A record this text defines (as _needs_niche_helpers asks) that gets
    /// _cxx_alloc_ops (_cxx_alloc_here).
    priv fn _needs_cxx_alloc(self) -> bool {
        for var i: usize = 0; i < self._plan->entries.size(); ++i {
            var *e = &self._plan->entries[i]
            if e->tier != PlanTier::Definitions
                || e->scope != &null
                || e->witness != &null
                || e->eval_item != &null {
                continue
            }

            if !self.defines(e) {
                continue
            }

            if !self._cxx_alloc_here(e->decl) {
                continue
            }

            if isa_and_present<Declarations::ClassDecl>(e->decl)
                || isa_and_present<Declarations::StructDecl>(e->decl) {
                return true
            }

            var *en? = dyn_cast_if_present<Declarations::EnumDecl>(e->decl)
            if en != &null && en->is_adt {
                return true
            }
        }

        return false
    }

    /// The C++ name of each variant's factory (_adt_factories), by variant
    /// index; empty for a variant that gets none. A factory is named exactly
    /// after its variant unless that name is already taken in the record:
    /// the record's own name (a member may not share it), a template
    /// parameter (shadowing one is ill-formed), any member the record
    /// writes, or the dummy parameter, in which case it gets `_` appended,
    /// repeated while the result is taken (Speller::
    /// decide_tops). Unclashed variants claim their names first, so a
    /// variant literally named `V_` keeps it and the clashing `V` moves on
    /// to `V__`: the answer depends on the set of names, not their order.
    priv fn _adt_factory_names(self,
                               en:       *Declarations::EnumDecl,
                               lay:      *Declarations::StructDecl,
                               const nm: string,
                               const mk: string) -> [string] {
        var d:     *Decl    = en
        var taken: [string]
        taken.push(nm.copy())
        taken.push(mk.copy())
        var gps = Speller::template_params(d)
        for var i: usize = 0; i < gps.size(); ++i {
            taken.push(self._spell->tok_name(gps[i]->name, Speller::fid_of(d)))
        }

        // Every member the record is written with: its nested types and
        // fields (EnumLayoutLowering's), the union members a variant's
        // payload lives in, the role functions, and the members the
        // emitter spells itself (the niche and Null surfaces).
        var *dc = lay
        for var i: usize = 0; i < dc->dc_decls.size(); ++i {
            var *nd = *dc->dc_decls.get(i)
            if nd == &null {
                continue
            }

            if isa<Declarations::UnionDecl>(nd) && cast<Declarations::UnionDecl>(nd)->is_anonymous {
                continue
            }

            taken.push(self._spell->leaf(nd))
        }

        for var i: usize = 0; i < lay->fields.size(); ++i {
            var *f = lay->fields[i]
            if f != &null && !f->is_anonymous_union {
                taken.push(self._spell->leaf(f))
            }
        }

        for var i: usize = 0; i < lay->methods.size(); ++i {
            var *m = lay->methods[i]
            if m != &null {
                taken.push(self._spell->leaf(m))
            }
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if v != &null && v->adt_member != &null {
                taken.push(self._spell->leaf(v->adt_member))
            }
        }

        taken.push(LowerTargets::adt_tag_field())
        taken.push(LowerTargets::adt_tag_type())
        taken.push(LowerTargets::adt_destroy())
        taken.push(LowerTargets::adt_construct_from())
        taken.push(LowerTargets::adt_which())
        taken.push(LowerTargets::niche_count())
        taken.push(LowerTargets::niche_test())
        // The Null surface's names are not reserved (`is_null`), so
        // only the record that has that surface takes them.
        for var i: usize = 0; i < lay->methods.size(); ++i {
            var *m = lay->methods[i]
            if m != &null && Declarations::adt_role_is_nullable(m->adt_role) {
                taken.push(LowerTargets::nullable_is_null())
                taken.push(LowerTargets::nullable_value())
                break
            }
        }

        var out:    [string]
        var clash:  llvm::SmallVector<u8, 2> // 1 where the variant's own name was taken
        var members                          = taken.size()
        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v   = en->variants[i]
            var keep = v != &null && !v->is_pack_expansion
            if keep {
                for var j: usize = 0; j < v->payload.size(); ++j {
                    var *t? = v->payload[j]->type_
                    if t == &null
                        || t->canonical == &null
                        || isa_and_present<FixedArrayType>(
                            canon_unqual(t->canonical),
                        ) {
                        keep = false
                        break
                    }
                }
            }

            if !keep {
                out.push("")
                clash.push_back(0)
                continue
            }

            var n   = self._spell->leaf(v)
            var hit = false
            for var k: usize = 0; k < members; ++k {
                if taken[k] == n {
                    hit = true
                    break
                }
            }

            out.push(n.copy())
            clash.push_back(if (hit) => (1 as u8) else => (0 as u8))
            if !hit {
                taken.push(n)
            }
        }

        for var i: usize = 0; i < out.size(); ++i {
            if clash[i] == 0 {
                continue
            }

            var n = out[i].copy()
            while true {
                var hit = false
                for var k: usize = 0; k < taken.size(); ++k {
                    if taken[k] == n {
                        hit = true
                        break
                    }
                }

                if !hit {
                    break
                }

                n += "_"
            }

            out[i] = n.copy()
            taken.push(n)
        }

        return out
    }
}
