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
    AllocFn,
    GlobalAllocFn,
    HandlerKind,
    LowerTargets,
    PreambleHelper,
    cxx_std_name,
}
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    builtin_info,
    canon_unqual,
    lane_kind_of,
}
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
import Codegen::Interface::Functions
import Codegen::Interface::InterfaceEmitter::InterfaceEmitter
import Codegen::Plan::EmitPlan::{
    PlanMode,
    PlanTier,
}
import Codegen::Spell::Spell::Speller
import Interop::Clang::Subtarget::{
    TargetFamily,
    target_family,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

extend InterfaceEmitter {
    /// # C++ factories (Compiler/Spec/Interop.md#constructing-adt-variants-from-c)
    ///
    /// `static E V(fields...)` per variant of ADT `en`, for C++ that
    /// includes the module (a header, `#include "x.k"`): the tag form
    /// `E{::__kairo_adt_variant<I>{}, ...}` is the record's internal shape, not an API.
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
            if is_null_addr(v) || names[i].is_empty() {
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
                // generic body's site does. A generic record's payload is a
                // dependent type already; a concrete one is made dependent
                // on the dummy (see above).
                var p = self._spell->leaf(self._payload_struct_of(v))
                if !generic {
                    p = "__type_pack_element<0, " + p + ", " + mk + ">"
                }

                body = self._spell->payload_lambda_head(nm, tag, p) + " " + vals + " }; })"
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

        self._cxx_alloc_forms(nm, at)
    }

    /// The operators themselves, as members of the class spelled `nm` in its
    /// own body: a record's (_cxx_alloc_ops), and the cell `@cxx::new` of a
    /// record allocates (_cxx_heap_helpers), which pair because the text is
    /// one.
    priv fn _cxx_alloc_forms(self, const nm: string, at: SourceRange) {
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
    /// themselves, a non-virtual `delete` is resolved at the C++ call, and
    /// `@cxx::new` / `@cxx::delete` go through _cxx_heap_helpers.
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
            self._cg->out()->spell(at, LowerTargets::rt_crash_exit_decl(z))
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

    /// What `@cxx::new` / `@cxx::delete` of a Kairo record go through
    /// (EmitIR::_cxx_new, _cxx_delete; Speller::cxx_heap), once per C++ TU.
    /// Needs _cxx_alloc_helpers ahead.
    ///
    /// The cell: a class of T's size and alignment holding a T, with the
    /// operators C++ sees on T. The record's own text in a module's object
    /// has none and is shared by every TU, so they cannot be put there for
    /// the one TU that asks. `new cell[n]` is C++'s own array new of a
    /// class whose `operator delete[]` takes the size, as T is to C++, so
    /// the cookie is the one `new T[n]` / `delete[]` there write and read on
    /// every ABI, for a trivially destroyed T too.
    ///
    /// `as` gives `delete` back the T itself where the cell would be
    /// wrong: an abstract T cannot be a member, and a virtual destructor
    /// (a specialization's, its primary having none) must be dispatched.
    ///
    /// `mem` / `ptr` are for a T only the instance knows: the overload
    /// _cxx_heap_marks declares per Kairo record, else T as written. In
    /// C++-facing text nothing is declared and T's own operators answer.
    priv fn _cxx_heap_helpers(self, header: bool) {
        var at = self._tu_at()
        var s  = self._cg->out()
        var hp = LowerTargets::cxx_heap()
        var to = LowerTargets::cxx_heap_as()
        var ky = LowerTargets::cxx_heap_key()
        var pk = LowerTargets::cxx_heap_pick()
        var mm = LowerTargets::cxx_heap_mem()
        if header {
            s->directive(at, "#ifndef " + LowerTargets::cxx_heap_guard())
            s->directive(at, "#define " + LowerTargets::cxx_heap_guard())
        }

        s->spell(at, "template <class T> struct " + hp + " { T v;")
        self._cxx_alloc_forms(hp, at)
        s->spell(at, "};")
        s->brk()

        var self_           = "(__is_abstract(T) || __has_virtual_destructor(T))"
        var lines: [string]
        lines.push("template <class T> struct " + to + " { using t = T; };")
        lines.push(
            "template <class T> requires(!" + self_ + ") struct " + to + "<::" + hp + "<T>> { using t = ::" + hp + "<T>; };",
        )

        lines.push(
            "template <class T> requires(" + self_ + ") struct " + to + "<::" + hp + "<T>> { using t = T; };",
        )

        lines.push("template <class T> struct " + ky + ";")
        lines.push(
            "template <class T> ::" + to + "<T> " + pk + "(::" + ky + "<T>*, ...);",
        )

        lines.push(
            "template <class T> using " + mm + " = typename decltype(" + pk + "(static_cast<::" + ky + "<T>*>(nullptr), 0))::t;",
        )

        lines.push(
            "template <class T> inline ::" + mm + "<T>* " + LowerTargets::cxx_heap_ptr() + "(const volatile T* p) noexcept { return (::" + mm + "<T>*)(p); }",
        )

        for var i: usize = 0; i < lines.size(); ++i {
            s->spell(at, lines[i])
            s->brk()
        }

        if header {
            s->directive(at, "#endif")
        }
    }

    /// The lane vector and mask types and the helpers their operations
    /// lower through (LowerTargets::lane_vec and the rest). Each helper
    /// gives the shift (count taken modulo the width) and the saturating float to integer conversion exactly: the
    /// backend's own shift is undefined at a count >= W, and its float to
    /// integer conversion out of range.
    /// `text` spelled with each `@SHL@` / `@SHR@` as one shift token (a
    /// `<<` spelled as text is two `<`, EmitSink::spell), `@FWD@` as the
    /// helpers' head, `@LV@` / `@LM@` / `@LR@` as the three lane records,
    /// and any other `@word@` (lowercase) as the lane helper of that word.
    priv fn _spell_shifts(self, at: SourceRange, const text: string) {
        var *s   = self._cg->out()
        var from = 0 as usize
        var i    = 0 as usize
        var n    = text.size()
        while i < n {
            if text.data()[i] != ('@' as u8) {
                i += 1
                continue
            }

            var j = i + 1
            while j < n && text.data()[j] != ('@' as u8) && text.data()[j] != (' ' as u8) {
                j += 1
            }

            if j >= n || text.data()[j] != ('@' as u8) || j == i + 1 {
                i += 1
                continue
            }

            s->spell(at, text.subslice(from, i - from))
            var w = text.subslice(i + 1, j - i - 1)
            if w == "SHL" || w == "SHR" {
                s->shift(at, w == "SHL")
            } else if w == "FWD" {
                s->spell(at, "[[gnu::always_inline]] constexpr inline ")
            } else if w == "LV" {
                s->spell(at, LowerTargets::lane_vec())
            } else if w == "LM" {
                s->spell(at, LowerTargets::lane_mask())
            } else if w == "LR" {
                s->spell(at, LowerTargets::lane_ret())
            } else {
                s->spell(at, LowerTargets::lane_helper(w))
            }

            i    = j + 1
            from = i
        }

        s->spell(at, text.subslice(from, n - from))
    }

    /// The float routines of an eval context: the backend's evaluator
    /// refuses a NaN result and a zero divisor, so a constant evaluation of
    /// an f32 / f64 `+ - * /` runs them instead (fop, fopa), and so does
    /// every float lane operation (_lane_helpers). Integer code only,
    /// correctly rounded, no division and no 128-bit type, so they need no
    /// library on any target, and `static`, so each object keeps its own.
    /// An eval context spells them (EmitIR::_in_eval), and run-time code only
    /// where x87 is the only float unit (EmitIR::_float_routed), so run-time
    /// contraction elsewhere is untouched. f16, bf16, f80, f128 have no
    /// routine: fsp gives the IEEE result of the cases the evaluator refuses
    /// (1 NaN, 2 +inf, 3 -inf), 0 leaves the operator to it, which rounds
    /// those formats exactly as run time.
    priv fn _float_routines(self, header: bool) {
        var at = self._tu_at()
        var *s = self._cg->out()
        if header {
            s->directive(at, "#ifndef " + LowerTargets::eval_float_guard())
            s->directive(at, "#define " + LowerTargets::eval_float_guard())
        }

        var lines: [string]
        lines.push("template <int S> struct @ui@;")

        lines.push(
            "template <> struct @ui@<1> { using U = unsigned char; using S = signed char; };",
        )

        lines.push(
            "template <> struct @ui@<2> { using U = unsigned short; using S = short; };",
        )

        lines.push(
            "template <> struct @ui@<4> { using U = unsigned int; using S = int; };",
        )

        lines.push(
            "template <> struct @ui@<8> { using U = unsigned long long; using S = long long; };",
        )

        lines.push(
            "template <int M, int E> static constexpr unsigned long long @sffma@(unsigned long long a, unsigned long long b, unsigned long long c) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U QN = (EM @SHL@ M) | (1ull @SHL@ (M - 1)); U sa = a @SHR@ (W - 1), sb = b @SHR@ (W - 1), sc = c @SHR@ (W - 1); U ea = (a @SHR@ M) & EM, eb = (b @SHR@ M) & EM, ec = (c @SHR@ M) & EM; U fa = a & FM, fb = b & FM, fc = c & FM; U sp = sa ^ sb; if ((ea == EM && fa) || (eb == EM && fb) || (ec == EM && fc)) { return QN; } bool za = ea == 0 && fa == 0, zb = eb == 0 && fb == 0, zc = ec == 0 && fc == 0; if (ea == EM || eb == EM) { if (za || zb) { return QN; } if (ec == EM && sc != sp) { return QN; } return (sp @SHL@ (W - 1)) | (EM @SHL@ M); } if (ec == EM) { return c; } if (za || zb) { if (zc) { return (sp & sc) @SHL@ (W - 1); } return c; } int xa = ea ? (int)ea - B : 1 - B, xb = eb ? (int)eb - B : 1 - B, xc = ec ? (int)ec - B : 1 - B; U ma = ea ? (fa | (1ull @SHL@ M)) : fa, mb = eb ? (fb | (1ull @SHL@ M)) : fb, mc = ec ? (fc | (1ull @SHL@ M)) : fc; U a0 = ma & 0xffffffffu, a1 = ma @SHR@ 32, b0 = mb & 0xffffffffu, b1 = mb @SHR@ 32; U p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1; U mid = (p00 @SHR@ 32) + (p01 & 0xffffffffu) + (p10 & 0xffffffffu); U pl = (p00 & 0xffffffffu) | (mid @SHL@ 32); U ph = p11 + (p01 @SHR@ 32) + (p10 @SHR@ 32) + (mid @SHR@ 32); int ep = xa + xb - 2 * M; int ex = xc - M; auto clz128 = [](U h, U l) constexpr -> int { return h ? __builtin_clzll(h) : (l ? 64 + __builtin_clzll(l) : 128); }; auto shl = [](U& h, U& l, int s) constexpr { if (s == 0) { return; } if (s >= 64) { h = l @SHL@ (s - 64); l = 0; } else { h = (h @SHL@ s) | (l @SHR@ (64 - s)); l = l @SHL@ s; } }; auto shr = [](U& h, U& l, int s) constexpr { if (s == 0) { return; } U st; if (s >= 128) { st = (h | l) != 0; h = 0; l = st; return; } if (s >= 64) { st = (l | (s > 64 ? (h @SHL@ (128 - s)) : 0)) != 0; l = h @SHR@ (s - 64); h = 0; l |= st; return; } st = (l @SHL@ (64 - s)) != 0; l = (l @SHR@ s) | (h @SHL@ (64 - s)); h = h @SHR@ s; l |= st; }; int s1 = clz128(ph, pl) - 3; shl(ph, pl, s1); ep -= s1; U ch = 0, cl = mc; int s2 = clz128(ch, cl) - 3; shl(ch, cl, s2); ex -= s2; bool neg = sp; U rh, rl; int e; if (zc) { rh = ph; rl = pl; e = ep; } else { if (ep >= ex) { shr(ch, cl, ep - ex); e = ep; } else { shr(ph, pl, ex - ep); e = ex; } if (sp == sc) { rl = pl + cl; rh = ph + ch + (rl < pl); } else if (ph > ch || (ph == ch && pl >= cl)) { rl = pl - cl; rh = ph - ch - (pl < cl); } else { rl = cl - pl; rh = ch - ph - (cl < pl); neg = sc; } if (rh == 0 && rl == 0) { return 0; } } int m = 127 - clz128(rh, rl); int lsb = m - M; if (e + lsb < 1 - B - M) { lsb = 1 - B - M - e; } U sign = (U)neg @SHL@ (W - 1); if (m + e > B) { return sign | (EM @SHL@ M); } if (lsb > m + 1) { return sign; } int x = e + lsb; U keep, rem_h = 0, rem_l = 0, half_h = 0, half_l = 0; if (lsb <= 0) { U kh = rh, kl = rl; shl(kh, kl, -lsb); keep = kl; } else { if (lsb >= 64) { keep = rh @SHR@ (lsb - 64); rem_h = rh & ((1ull @SHL@ (lsb - 64)) - 1); rem_l = rl; } else { keep = (rl @SHR@ lsb) | (rh @SHL@ (64 - lsb)); rem_l = rl & ((1ull @SHL@ lsb) - 1); } if (lsb - 1 >= 64) { half_h = 1ull @SHL@ (lsb - 1 - 64); } else { half_l = 1ull @SHL@ (lsb - 1); } } bool up = rem_h > half_h || (rem_h == half_h && (rem_l > half_l || (rem_l == half_l && (half_h | half_l) != 0 && (keep & 1)))); keep += up; if (keep @SHR@ (M + 1)) { keep = keep @SHR@ 1; x += 1; } if (keep @SHR@ M) { int be = x + M + B; if (be >= (int)EM) { return sign | (EM @SHL@ M); } return sign | ((U)be @SHL@ M) | (keep & FM); } return sign | keep; }",
        )

        // binary32 / binary64 as the routines take them: the bit pattern's
        // unsigned type and the fraction and exponent widths.
        lines.push(
            "template <class T> struct @fb@ { using U = typename @ui@<sizeof(T)>::U; static constexpr int M = sizeof(T) == 4 ? 23 : 52; static constexpr int E = sizeof(T) == 4 ? 8 : 11; };",
        )

        // sfpack rounds sig * 2^ex, plus a sticky bit below sig, to nearest
        // even with subnormals and overflow (a caller with a sticky bit keeps
        // two bits below the result's last).
        lines.push(
            "template <int M, int E> static constexpr unsigned long long @sfpack@(bool neg, unsigned long long sig, int ex, bool st) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; U sign = (U)neg @SHL@ (W - 1); int m = 63 - __builtin_clzll(sig); int lsb = m - M; if (ex + lsb < 1 - B - M) { lsb = 1 - B - M - ex; } if (m + ex > B) { return sign | (EM @SHL@ M); } if (lsb > m + 1) { return sign; } U keep; if (lsb <= 0) { keep = sig @SHL@ -lsb; } else { keep = lsb >= 64 ? 0 : sig @SHR@ lsb; U rem = lsb >= 64 ? sig : sig & ((1ull @SHL@ lsb) - 1); U half = 1ull @SHL@ (lsb - 1); keep += rem > half || (rem == half && (st || (keep & 1))); } int x = ex + lsb; if (keep @SHR@ (M + 1)) { keep = keep @SHR@ 1; x += 1; } if (keep @SHR@ M) { int be = x + M + B; if (be >= (int)EM) { return sign | (EM @SHL@ M); } return sign | ((U)be @SHL@ M) | (keep & FM); } return sign | keep; }",
        )

        lines.push(
            "template <int M, int E> static constexpr unsigned long long @sfdiv@(unsigned long long a, unsigned long long b) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U QN = (EM @SHL@ M) | (1ull @SHL@ (M - 1)); U ea = (a @SHR@ M) & EM, eb = (b @SHR@ M) & EM, fa = a & FM, fb = b & FM; bool neg = ((a ^ b) @SHR@ (W - 1)) != 0; U sign = (U)neg @SHL@ (W - 1); if ((ea == EM && fa) || (eb == EM && fb)) { return QN; } bool za = ea == 0 && fa == 0, zb = eb == 0 && fb == 0; if (ea == EM) { return eb == EM ? QN : sign | (EM @SHL@ M); } if (eb == EM) { return sign; } if (zb) { return za ? QN : sign | (EM @SHL@ M); } if (za) { return sign; } int xa = ea ? (int)ea - B : 1 - B, xb = eb ? (int)eb - B : 1 - B; U ma = ea ? (fa | (1ull @SHL@ M)) : fa, mb = eb ? (fb | (1ull @SHL@ M)) : fb; while (!(ma @SHR@ M)) { ma = ma @SHL@ 1; xa -= 1; } while (!(mb @SHR@ M)) { mb = mb @SHL@ 1; xb -= 1; } U r = ma, q = 0; for (int i = 0; i <= M + 3; ++i) { q = q @SHL@ 1; if (r >= mb) { r -= mb; q |= 1; } r = r @SHL@ 1; } return ::@sfpack@<M, E>(neg, q, xa - xb - (M + 3), r != 0); }",
        )

        lines.push(
            "template <int OP, class T> static constexpr int @fsp@(T a, T b) noexcept { if (__builtin_isnan(a) || __builtin_isnan(b)) { return 1; } bool ia = __builtin_isinf(a), ib = __builtin_isinf(b), sa = __builtin_signbit(a), sb = __builtin_signbit(b); if (OP == 0 ? ia && ib && sa != sb : OP == 1 ? ia && ib && sa == sb : OP == 2 ? (ia && b == 0) || (a == 0 && ib) : (a == 0 && b == 0) || (ia && ib)) { return 1; } if (OP == 3 && b == 0) { return sa != sb ? 3 : 2; } return 0; }",
        )

        lines.push(
            "template <int M, int E> static constexpr unsigned long long @sfi2f@(bool neg, unsigned long long mag) noexcept { return mag ? ::@sfpack@<M, E>(neg, mag, 0, false) : 0; }",
        )

        // An integer of at most 64 bits to f32 / f64. x87 loads it exactly and
        // keeps all 64 bits in the register, so there the cast is this one too
        // (EmitIR::_int_to_float).
        lines.push(
            "template <class T, class F> @FWD@T @i2f@(F x) noexcept { bool neg = (F)-1 < (F)0 && x < (F)0; unsigned long long mag = neg ? 0ull - (unsigned long long)(long long)x : (unsigned long long)x; return __builtin_bit_cast(T, (typename @fb@<T>::U)::@sfi2f@<@fb@<T>::M, @fb@<T>::E>(neg, mag)); }",
        )

        // Where x87 is the only float unit the f32 / f64 arm runs at run time
        // too: an x87 result keeps 64 bits of precision until it is stored.
        var when = if (self._cg->opts.x87_only) => ("") else => "if consteval "
        lines.push(
            "template <int OP, class A, class B> @FWD@auto @fop@(A&& a, B&& b) noexcept { using T = __remove_cvref(A); if constexpr (__is_same(T, __remove_cvref(B)) && (__is_same(T, float) || __is_same(T, double))) { " + when + "{ using F = @fb@<T>; constexpr unsigned long long one = ((1ull @SHL@ (F::E - 1)) - 1) @SHL@ F::M, sg = 1ull @SHL@ (F::M + F::E); unsigned long long x = __builtin_bit_cast(typename F::U, a), y = __builtin_bit_cast(typename F::U, b); unsigned long long r = OP == 3 ? ::@sfdiv@<F::M, F::E>(x, y) : OP == 2 ? ::@sffma@<F::M, F::E>(x, y, sg) : ::@sffma@<F::M, F::E>(x, one, OP == 1 ? y ^ sg : y); return __builtin_bit_cast(T, (typename F::U)r); } } else if constexpr (__is_same(T, __remove_cvref(B)) && __is_floating_point(T)) { if consteval { int k = ::@fsp@<OP, T>(a, b); if (k) { return k == 1 ? (T)__builtin_nan(\"\") : k == 2 ? (T)__builtin_inf() : -(T)__builtin_inf(); } } } if constexpr (OP == 0) { return static_cast<A&&>(a) + static_cast<B&&>(b); } else if constexpr (OP == 1) { return static_cast<A&&>(a) - static_cast<B&&>(b); } else if constexpr (OP == 2) { return static_cast<A&&>(a) * static_cast<B&&>(b); } else { return static_cast<A&&>(a) / static_cast<B&&>(b); } }",
        )

        lines.push(
            "template <int OP, class T, class B> @FWD@T& @fopa@(T& a, B&& b) noexcept { a = ::@fop@<OP>(a, static_cast<B&&>(b)); return a; }",
        )

        for var i: usize = 0; i < lines.size(); ++i {
            self._spell_shifts(at, lines[i])
            s->brk()
        }

        if header {
            s->directive(at, "#endif")
        }
    }

    priv fn _lane_helpers(self, header: bool) {
        var at = self._tu_at()
        var *s = self._cg->out()
        var lv = LowerTargets::lane_vec()
        var lm = LowerTargets::lane_mask()
        var lr = LowerTargets::lane_ret()

        // The mask record on its own: a header naming a mask only in a
        // signature needs it and nothing else (EmitPlan::lane_helpers).
        if header {
            s->directive(at, "#ifndef " + LowerTargets::lane_mask_guard())
            s->directive(at, "#define " + LowerTargets::lane_mask_guard())
        }

        s->spell(
            at,
            "template <class T, int B> struct " + lm + " { T __attribute__((vector_size(B))) v; using " + LowerTargets::lane_mask_tag() + " = void; };",
        )

        // Beside the mask, not with the helpers: an imported under-aligned
        // vector (`__m128i_u`) asks for lanes only, and a header with no
        // helpers still spells it in a signature.
        s->spell(
            at,
            "template <class V, int A> struct __attribute__((packed, aligned(A))) " + LowerTargets::under_aligned_vec() + " { V v; };",
        )

        s->brk()
        if header {
            s->directive(at, "#endif")
        }

        if !self._plan->lane_helpers() {
            return
        }

        if header {
            s->directive(at, "#ifndef " + LowerTargets::lane_guard())
            s->directive(at, "#define " + LowerTargets::lane_guard())
        }

        var fwd             = "[[gnu::always_inline]] constexpr inline "
        var lines: [string]
        lines.push(
            "template <class T, int B> using " + lv + " = T __attribute__((vector_size(B)));",
        )

        lines.push("template <class V> struct " + lr + " { V v; };")

        lines.push(
            "template <class V, class X> " + fwd + lr + "<V> " + LowerTargets::lane_helper(
                "splat",
            ) + "(X x) noexcept { V r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(r[0])); ++i) { r[i] = x; } return {r}; }",
        )

        lines.push(
            "template <class T, int B> " + fwd + "bool " + LowerTargets::lane_helper(
                "any",
            ) + "(" + lm + "<T, B> m) noexcept { return __builtin_reduce_or(m.v) != 0; }",
        )

        lines.push(
            "template <class T, int B> " + fwd + "bool " + LowerTargets::lane_helper(
                "all",
            ) + "(" + lm + "<T, B> m) noexcept { return __builtin_reduce_and(m.v) != 0; }",
        )

        lines.push(
            "template <class T, int B> " + fwd + "unsigned long long " + LowerTargets::lane_helper(
                "bits",
            ) + "(" + lm + "<T, B> m) noexcept { constexpr int N = B / (int)sizeof(T); if consteval { unsigned long long r = 0; for (int i = 0; i < N; ++i) { r |= (unsigned long long)(m.v[i] != 0) @SHL@ i; } return r; } using BV = bool __attribute__((ext_vector_type(N))); BV b = __builtin_convertvector(m.v, BV); if constexpr (N <= 8) { return (unsigned long long)__builtin_bit_cast(unsigned char, b) & ((1ull @SHL@ N) - 1); } else if constexpr (N == 16) { return __builtin_bit_cast(unsigned short, b); } else if constexpr (N == 32) { return __builtin_bit_cast(unsigned int, b); } else { return __builtin_bit_cast(unsigned long long, b); } }",
        )

        // A lane is `a`'s where the mask's is set; both arms are evaluated
        // (they are arguments). The mask overload wins for mask arms.
        lines.push(
            "template <class T, int B, class V> " + fwd + lr + "<V> " + LowerTargets::lane_helper(
                "sel",
            ) + "(" + lm + "<T, B> m, const V& a, const V& b) noexcept { if consteval { V r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(r[0])); ++i) { r[i] = m.v[i] ? a[i] : b[i]; } return {r}; } return {m.v ? a : b}; }",
        )

        lines.push(
            "template <class T, int B, class U, int C> " + fwd + lr + "<" + lm + "<U, C>> " + LowerTargets::lane_helper(
                "sel",
            ) + "(" + lm + "<T, B> m, " + lm + "<U, C> a, " + lm + "<U, C> b) noexcept { if consteval { " + lm + "<U, C> r{}; for (int i = 0; i < C / (int)sizeof(U); ++i) { r.v[i] = m.v[i] ? a.v[i] : b.v[i]; } return {r}; } return {{m.v ? a.v : b.v}}; }",
        )

        // op 0 is `<<`, 1 is `>>`. W >= 32: count & (W - 1). W = 8, 16:
        // c = count & 31; `<<` and unsigned `>>` give 0 from W up, signed
        // `>>` shifts by min(c, W - 1).
        lines.push(
            "template <class V> " + fwd + lr + "<V> " + LowerTargets::lane_helper(
                "shv",
            ) + "(const V& v, const V& c, int op) noexcept { using T = __remove_cv(__typeof__(v[0])); constexpr int W = (int)sizeof(T) * 8; if constexpr (W >= 32) { V k = c & (T)(W - 1); return {op == 0 ? (V)(v @SHL@ k) : (V)(v @SHR@ k)}; } else { V k = c & (T)31; V ok = (V)(k < (T)W); if (op == 0) { return {(V)((v @SHL@ (k & (T)(W - 1))) & ok)}; } if ((T)-1 < (T)0) { V kk = (k & ok) | (((V){} + (T)(W - 1)) & ~ok); return {(V)(v @SHR@ kk)}; } return {(V)((v @SHR@ (k & (T)(W - 1))) & ok)}; } }",
        )

        lines.push(
            "template <class V, class C> " + fwd + lr + "<V> " + LowerTargets::lane_helper(
                "sh",
            ) + "(const V& v, C c, int op) noexcept { using T = __remove_cv(__typeof__(v[0])); constexpr int W = (int)sizeof(T) * 8; return ::" + LowerTargets::lane_helper(
                "shv",
            ) + "(v, (V){} + (T)((unsigned long long)c & (W == 64 ? 63u : 31u)), op); }",
        )

        lines.push(
            "template <class To, class From> " + fwd + lr + "<To> " + LowerTargets::lane_helper(
                "fi",
            ) + "(const From& v) noexcept { using F = __remove_cv(__typeof__(v[0])); using T = __typeof__(To{}[0]); constexpr int W = (int)sizeof(T) * 8; constexpr bool S = (T)-1 < (T)0; F p = 1; for (int i = 0; i < (S ? W - 1 : W); ++i) { p *= 2; } using I = __typeof__(v != v); using TI = __typeof__(To{} == To{}); I hi = v >= p; I lo = S ? (I)(v < -p) : (I)(v <= (F)-1); I bad = (I)(v != v) | hi | lo; To r = __builtin_convertvector((From)((I)v & ~bad), To); T mx = S ? (T)((1ull @SHL@ (W - 1)) - 1) : (T)~(T)0; T mn = S ? (T)(1ull @SHL@ (W - 1)) : (T)0; TI hT = __builtin_convertvector(hi, TI); TI lT = __builtin_convertvector(lo, TI); r = (To)(((TI)r & ~hT) | ((TI)(To{} + mx) & hT)); return {(To)(((TI)r & ~lT) | ((TI)(To{} + mn) & lT))}; }",
        )

        // The lane value forms (lane_path picks the instruction or the
        // software path per call), over _float_routines for a float lane's
        // eval form; sfsqrt is a lane float routine of the same kind.
        // Sema's answer for a type parameter's instance: the 30 lane
        // vector types by name, so a C vector of another shape (3 lanes,
        // 64 bits) is no lane vector here either.
        lines.push(
            "template <class T> struct @q@ { static constexpr bool is_vec = false; static constexpr bool is_mask = false; static constexpr unsigned long long n = 0; };",
        )

        lines.push(
            "template <class T, int B> struct @qv@ { static constexpr bool is_vec = true; static constexpr bool is_mask = false; static constexpr unsigned long long n = B / sizeof(T); };",
        )

        var letters       = "iiiiuuuuff"
        var widths: [u64] = [8, 16, 32, 64, 8, 16, 32, 64, 32, 64]
        for var i: usize = 0; i < widths.size(); ++i {
            var cxx = builtin_info(lane_kind_of(letters.data()[i], widths[i]))->cxx.copy()
            for var b: u32 = 16; b <= 64; b *= 2 {
                var args = "<" + cxx + f", {b}>"
                lines.push(
                    "template <> struct @q@<@LV@" + args + "> : @qv@" + args + " {};",
                )
            }
        }

        lines.push(
            "template <class T, int B> struct @q@<@LM@<T, B>> { static constexpr bool is_vec = false; static constexpr bool is_mask = true; static constexpr unsigned long long n = B / sizeof(T); };",
        )

        // The lane type and the mask of a type parameter's instance
        // (LaneQueryType), apart from @q@ so its predicates stay defined for
        // every type.
        lines.push(
            "template <class T> struct @ql@ { using lane = __remove_cv(__typeof__(T{}[0])); using mask = @LM@<typename @ui@<sizeof(lane)>::S, (int)sizeof(T)>; };",
        )

        lines.push(
            "template <class T, int B> struct @ql@<@LM@<T, B>> { using lane = bool; using mask = @LM@<T, B>; };",
        )

        lines.push(
            "template <int M, int E> static constexpr unsigned long long @sfsqrt@(unsigned long long a) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U QN = (EM @SHL@ M) | (1ull @SHL@ (M - 1)); U s = a @SHR@ (W - 1), ea = (a @SHR@ M) & EM, fa = a & FM; if (ea == EM && fa) { return QN; } if (ea == 0 && fa == 0) { return a; } if (s) { return QN; } if (ea == EM) { return a; } int x = ea ? (int)ea - B : 1 - B; U m = ea ? (fa | (1ull @SHL@ M)) : fa; while (!(m @SHR@ M)) { m = m @SHL@ 1; x -= 1; } int k = x - M; int sh = M + 2; if ((k - sh) & 1) { sh += 1; } U res = 0, rem = 0; for (int i = 2 * M + 2; i >= 0; i -= 2) { int p = i - sh; U two = p >= 0 ? (m @SHR@ p) & 3 : (p == -1 ? (m @SHL@ 1) & 2 : 0); rem = (rem @SHL@ 2) | two; U t = (res @SHL@ 2) | 1; if (rem >= t) { rem -= t; res = (res @SHL@ 1) | 1; } else { res = res @SHL@ 1; } } int ex = (k - sh) / 2 + 1; U g = res & 1; res = res @SHR@ 1; if (g && (rem != 0 || (res & 1))) { res += 1; } if (res @SHR@ (M + 1)) { res = res @SHR@ 1; ex += 1; } return ((U)(ex + M + B) @SHL@ M) | (res & FM); }",
        )

        lines.push(
            "template <class V> struct @b@ { using T = __remove_cv(__typeof__(V{}[0])); static constexpr int N = (int)(sizeof(V) / sizeof(T)); static constexpr int W = (int)sizeof(T) * 8; using U = typename @ui@<sizeof(T)>::U; using S = typename @ui@<sizeof(T)>::S; using IV = U __attribute__((vector_size(sizeof(V)))); using SV = S __attribute__((vector_size(sizeof(V)))); static constexpr int M = @fb@<T>::M; static constexpr int E = @fb@<T>::E; };",
        )

        // compare (0 unordered, 1 less, 2 equal, 4 greater), format to
        // format, integer to float and float to integer saturating, on sfpack
        lines.push(
            "template <int M, int E> static constexpr int @sfcmp@(unsigned long long a, unsigned long long b) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U MG = ~0ull @SHR@ (65 - W); if ((((a @SHR@ M) & EM) == EM && (a & FM)) || (((b @SHR@ M) & EM) == EM && (b & FM))) { return 0; } U am = a & MG, bm = b & MG; if (am == 0 && bm == 0) { return 2; } long long ka = (a @SHR@ (W - 1)) & 1 ? -(long long)am : (long long)am, kb = (b @SHR@ (W - 1)) & 1 ? -(long long)bm : (long long)bm; return ka < kb ? 1 : (ka == kb ? 2 : 4); }",
        )

        lines.push(
            "template <int M, int E, int M2, int E2> static constexpr unsigned long long @sfcvt@(unsigned long long a) noexcept { using U = unsigned long long; constexpr int W = M + E + 1; constexpr int W2 = M2 + E2 + 1; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U EM2 = (1ull @SHL@ E2) - 1; U s = (a @SHR@ (W - 1)) & 1, ea = (a @SHR@ M) & EM, fa = a & FM; if (ea == EM) { return fa ? (EM2 @SHL@ M2) | (1ull @SHL@ (M2 - 1)) : (s @SHL@ (W2 - 1)) | (EM2 @SHL@ M2); } if (ea == 0 && fa == 0) { return s @SHL@ (W2 - 1); } return ::@sfpack@<M2, E2>(s != 0, ea ? (fa | (1ull @SHL@ M)) : fa, (ea ? (int)ea - B : 1 - B) - M, false); }",
        )

        lines.push(
            "template <int M, int E, int W, bool S> static constexpr unsigned long long @sff2i@(unsigned long long a) noexcept { using U = unsigned long long; constexpr int B = (1 @SHL@ (E - 1)) - 1; constexpr U EM = (1ull @SHL@ E) - 1; constexpr U FM = (1ull @SHL@ M) - 1; constexpr U WM = ~0ull @SHR@ (64 - W); constexpr int L = S ? W - 1 : W; U s = (a @SHR@ (M + E)) & 1, ea = (a @SHR@ M) & EM, fa = a & FM; if ((ea == EM && fa) || ea == 0) { return 0; } int x = (int)ea - B; if (x < 0 || (s && !S)) { return 0; } if (x >= L) { return s ? (1ull @SHL@ (W - 1)) : (S ? WM @SHR@ 1 : WM); } U m = fa | (1ull @SHL@ M); U mag = x >= M ? m @SHL@ (x - M) : m @SHR@ (M - x); return (s ? 0 - mag : mag) & WM; }",
        )

        lines.push(
            "template <int OP, class T> @FWD@bool @fcmp@(T a, T b) noexcept { using F = @fb@<T>; int c = ::@sfcmp@<F::M, F::E>(__builtin_bit_cast(typename F::U, a), __builtin_bit_cast(typename F::U, b)); return OP == 0 ? c == 2 : OP == 1 ? c != 2 : OP == 2 ? c == 1 : OP == 3 ? (c & 3) != 0 : OP == 4 ? c == 4 : (c & 6) != 0; }",
        )

        lines.push(
            "template <class T, class F> @FWD@T @fcv@(F x) noexcept { if constexpr (__is_floating_point(F) && __is_floating_point(T)) { return __builtin_bit_cast(T, (typename @fb@<T>::U)::@sfcvt@<@fb@<F>::M, @fb@<F>::E, @fb@<T>::M, @fb@<T>::E>(__builtin_bit_cast(typename @fb@<F>::U, x))); } else if constexpr (__is_floating_point(T)) { return ::@i2f@<T>(x); } else { return (T)::@sff2i@<@fb@<F>::M, @fb@<F>::E, (int)sizeof(T) * 8, ((T)-1 < (T)0)>(__builtin_bit_cast(typename @fb@<F>::U, x)); } }",
        )

        lines.push(
            "template <int OP, int P = 0, class V> @FWD@@LR@<V> @vop@(const V& a, const V& b) noexcept { if consteval { using T = __remove_cv(__typeof__(a[0])); V r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(T)); ++i) { if constexpr (__is_floating_point(T)) { r[i] = ::@fop@<OP>((T)a[i], (T)b[i]); } else { using U = typename @ui@<sizeof(T)>::U; using W = __typeof__((U)0 + 0u); W x = (W)(U)a[i], y = (W)(U)b[i]; r[i] = (T)(U)(OP == 0 ? x + y : OP == 1 ? x - y : x * y); } } return {r}; } if constexpr (((P @SHR@ (sizeof(a[0]) == 8 ? 2 : 0)) & 3) == 2) { using T = __remove_cv(__typeof__(a[0])); V r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(T)); ++i) { T x = a[i], y = b[i]; ::@keep@(x); ::@keep@(y); r[i] = OP == 0 ? x + y : OP == 1 ? x - y : OP == 2 ? x * y : x / y; } return {r}; } if constexpr (OP == 0) { return {a + b}; } else if constexpr (OP == 1) { return {a - b}; } else if constexpr (OP == 2) { return {a * b}; } else { return {a / b}; } }",
        )

        lines.push(
            "template <int OP, int P = 0, class V> @FWD@V& @vopa@(V& a, const V& b) noexcept { a = ::@vop@<OP, P>(a, b).v; return a; }",
        )

        lines.push(
            "template <int OP, int P = 0, class V> @FWD@auto @vcmp@(const V& a, const V& b) noexcept { using R = __typeof__(a < b); if consteval { using T = __remove_cv(__typeof__(a[0])); R r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(T)); ++i) { r[i] = ::@fcmp@<OP>((T)a[i], (T)b[i]) ? -1 : 0; } return r; } if constexpr (((P @SHR@ (sizeof(a[0]) == 8 ? 2 : 0)) & 3) == 2) { using T = __remove_cv(__typeof__(a[0])); R r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(T)); ++i) { T x = a[i], y = b[i]; ::@keep@(x); ::@keep@(y); r[i] = (OP == 0 ? x == y : OP == 1 ? x != y : OP == 2 ? x < y : OP == 3 ? x <= y : OP == 4 ? x > y : x >= y) ? -1 : 0; } return r; } if constexpr (OP == 0) { return (R)(a == b); } else if constexpr (OP == 1) { return (R)(a != b); } else if constexpr (OP == 2) { return (R)(a < b); } else if constexpr (OP == 3) { return (R)(a <= b); } else if constexpr (OP == 4) { return (R)(a > b); } else { return (R)(a >= b); } }",
        )

        lines.push(
            "template <class To, class From> @FWD@@LR@<To> @vcv@(const From& v) noexcept { using F = __remove_cv(__typeof__(v[0])); using T = __typeof__(To{}[0]); if consteval { To r{}; for (int i = 0; i < (int)(sizeof(To) / sizeof(T)); ++i) { r[i] = ::@fcv@<T>((F)v[i]); } return {r}; } if constexpr (__is_floating_point(F) && !__is_floating_point(T)) { return ::@fi@<To>(v); } else { return {__builtin_convertvector(v, To)}; } }",
        )

        lines.push(
            "template <int MX, class V> @FWD@@LR@<V> @mmf@(const V& a, const V& b) noexcept { using L = @b@<V>; using IV = typename L::IV; using SV = typename L::SV; using S = typename L::S; IV ia = __builtin_bit_cast(IV, a), ib = __builtin_bit_cast(IV, b); SV sa = (SV)ia, sb = (SV)ib; constexpr S mag = (S)(~(typename L::U)0 @SHR@ 1); SV ka = sa ^ ((sa @SHR@ (L::W - 1)) & mag), kb = sb ^ ((sb @SHR@ (L::W - 1)) & mag); SV pick = MX ? (SV)(ka > kb) : (SV)(ka < kb); SV r = (pick & sa) | (~pick & sb); constexpr typename L::U em = ((~(typename L::U)0) @SHR@ 1) & ~(((typename L::U)1 @SHL@ L::M) - 1); SV nan = (SV)((ia & (IV)((SV){} + mag)) > em) | (SV)((ib & (IV)((SV){} + mag)) > em); SV qn = (SV){} + (S)(em | ((typename L::U)1 @SHL@ (L::M - 1))); return {__builtin_bit_cast(V, (nan & qn) | (~nan & r))}; }",
        )

        lines.push(
            "template <int P, class V> @FWD@@LR@<V> @min@(const V& a, const V& b) noexcept { using T = __remove_cv(__typeof__(a[0])); if constexpr (!__is_floating_point(T)) { return {__builtin_elementwise_min(a, b)}; } else { if constexpr (((P @SHR@ (sizeof(T) == 8 ? 2 : 0)) & 3) != 0) { if !consteval { return {__builtin_elementwise_minimum(a, b)}; } } return ::@mmf@<0>(a, b); } }",
        )

        lines.push(
            "template <int P, class V> @FWD@@LR@<V> @max@(const V& a, const V& b) noexcept { using T = __remove_cv(__typeof__(a[0])); if constexpr (!__is_floating_point(T)) { return {__builtin_elementwise_max(a, b)}; } else { if constexpr (((P @SHR@ (sizeof(T) == 8 ? 2 : 0)) & 3) != 0) { if !consteval { return {__builtin_elementwise_maximum(a, b)}; } } return ::@mmf@<1>(a, b); } }",
        )

        lines.push(
            "template <class V> @FWD@@LR@<V> @abs@(const V& v) noexcept { if consteval { using T = __remove_cv(__typeof__(v[0])); using U = typename @ui@<sizeof(T)>::U; V r{}; for (int i = 0; i < (int)(sizeof(V) / sizeof(T)); ++i) { if constexpr (__is_floating_point(T)) { r[i] = __builtin_bit_cast(T, (U)(__builtin_bit_cast(U, (T)v[i]) & (U)(~(U)0 @SHR@ 1))); } else { r[i] = v[i] < 0 ? (T)(U)((U)0 - (U)v[i]) : v[i]; } } return {r}; } return {__builtin_elementwise_abs(v)}; }",
        )

        lines.push(
            "template <int P, class V> @FWD@@LR@<V> @sqrt@(const V& v) noexcept { using L = @b@<V>; constexpr int Q = (P @SHR@ (L::W == 64 ? 2 : 0)) & 3; if constexpr (Q == 1) { if !consteval { return {__builtin_elementwise_sqrt(v)}; } } else if constexpr (Q == 2) { if !consteval { V r{}; for (int i = 0; i < L::N; ++i) { r[i] = __builtin_elementwise_sqrt((typename L::T)v[i]); } return {r}; } } { using IV = typename L::IV; IV iv = __builtin_bit_cast(IV, v); IV r{}; for (int i = 0; i < L::N; ++i) { r[i] = (typename L::U)::@sfsqrt@<L::M, L::E>(iv[i]); } return {__builtin_bit_cast(V, r)}; } }",
        )

        lines.push(
            "template <int P, class V> @FWD@@LR@<V> @fma@(const V& a, const V& b, const V& c) noexcept { using L = @b@<V>; constexpr int Q = (P @SHR@ (L::W == 64 ? 2 : 0)) & 3; if constexpr (Q == 1) { if !consteval { return {__builtin_elementwise_fma(a, b, c)}; } } else if constexpr (Q == 2) { if !consteval { V r{}; for (int i = 0; i < L::N; ++i) { r[i] = __builtin_elementwise_fma((typename L::T)a[i], (typename L::T)b[i], (typename L::T)c[i]); } return {r}; } } { using IV = typename L::IV; IV ia = __builtin_bit_cast(IV, a), ib = __builtin_bit_cast(IV, b), ic = __builtin_bit_cast(IV, c); IV r{}; for (int i = 0; i < L::N; ++i) { r[i] = (typename L::U)::@sffma@<L::M, L::E>(ia[i], ib[i], ic[i]); } return {__builtin_bit_cast(V, r)}; } }",
        )

        lines.push("template <class T, T... I> struct @seq@ {};")

        lines.push(
            "template <class R, int... I, class V> @FWD@@LR@<R> @shuf@(const V& a, const V& b) noexcept { if constexpr (@q@<V>::is_mask) { return {R{__builtin_shufflevector(a.v, b.v, I...)}}; } else { return {(R)__builtin_shufflevector(a, b, I...)}; } }",
        )

        lines.push(
            "template <int OP, int P, class V, int... I> @FWD@auto @tree@(const V& v, @seq@<int, I...>) noexcept { using T = __remove_cv(__typeof__(v[0])); auto lo = __builtin_shufflevector(v, v, I...); auto hi = __builtin_shufflevector(v, v, (I + (int)sizeof...(I))...); __typeof__(lo) r; if constexpr (OP == 0) { r = ::@vop@<0, P>(lo, hi).v; } else if constexpr (OP == 1) { r = ::@vop@<2, P>(lo, hi).v; } else if constexpr (OP == 2) { r = ::@min@<P>(lo, hi).v; } else { r = ::@max@<P>(lo, hi).v; } if constexpr (sizeof...(I) == 1) { return (T)r[0]; } else { return ::@tree@<OP, P>(r, __make_integer_seq<@seq@, int, (int)sizeof...(I) / 2>{}); } }",
        )

        lines.push(
            "template <int OP, int P, class V> @FWD@auto @red@(const V& v) noexcept { using T = __remove_cv(__typeof__(v[0])); constexpr int N = (int)(sizeof(V) / sizeof(T)); if constexpr (!__is_floating_point(T)) { if constexpr (OP == 0 || OP == 1) { if consteval { using U = typename @ui@<sizeof(T)>::U; using W = __typeof__((U)0 + 0u); W r = OP == 0 ? 0 : 1; for (int i = 0; i < N; ++i) { r = OP == 0 ? (W)(r + (W)(U)v[i]) : (W)(r * (W)(U)v[i]); } return (T)(U)r; } } if constexpr (OP == 0) { return (T)__builtin_reduce_add(v); } else if constexpr (OP == 1) { return (T)__builtin_reduce_mul(v); } else if constexpr (OP == 2) { return (T)__builtin_reduce_min(v); } else if constexpr (OP == 3) { return (T)__builtin_reduce_max(v); } else if constexpr (OP == 4) { return (T)__builtin_reduce_and(v); } else if constexpr (OP == 5) { return (T)__builtin_reduce_or(v); } else { return (T)__builtin_reduce_xor(v); } } else { if constexpr (OP == 2 && ((P @SHR@ (sizeof(T) == 8 ? 2 : 0)) & 3) != 0) { if !consteval { return (T)__builtin_reduce_minimum(v); } } else if constexpr (OP == 3 && ((P @SHR@ (sizeof(T) == 8 ? 2 : 0)) & 3) != 0) { if !consteval { return (T)__builtin_reduce_maximum(v); } } return ::@tree@<OP, P>(v, __make_integer_seq<@seq@, int, N / 2>{}); } }",
        )

        lines.push(
            "template <class V, class X> @FWD@@LR@<V> @lookup@(const V& t, const X& idx) noexcept { using T = __remove_cv(__typeof__(t[0])); constexpr int N = (int)(sizeof(V) / sizeof(T)); using U = typename @ui@<sizeof(T)>::U; V r{}; for (int i = 0; i < N; ++i) { U k = (U)idx[i]; r[i] = k < (U)N ? (T)t[k] : (T)0; } return {r}; }",
        )

        // Per lane on the scalar unit (vop, vcmp at P's code 2): each lane
        // operand goes through an empty asm on the scalar float register,
        // so the backend no longer sees a lane of a vector; at -O2 it folds
        // extracted lanes' scalar adds back onto 32-bit ARM Advanced SIMD,
        // which flushes subnormals. Only 32-bit ARM selects the path;
        // elsewhere keep is empty.
        var fam = target_family(self._cg->opts.target_triple)
        var keep_arm = "template <class T> @FWD@void @keep@(T& x) noexcept { __asm__(\"\" : \"+t\"(x)); }"
        var keep_none = "template <class T> @FWD@void @keep@(T&) noexcept {}"
        if header {
            s->directive(at, "#if defined(__arm__)")
            self._spell_shifts(at, keep_arm)
            s->brk()
            s->directive(at, "#else")
            self._spell_shifts(at, keep_none)
            s->brk()
            s->directive(at, "#endif")
        } else {
            self._spell_shifts(
                at,
                if (fam == TargetFamily::Arm) => (keep_arm) else => keep_none,
            )

            s->brk()
        }

        for var i: usize = 0; i < lines.size(); ++i {
            self._spell_shifts(at, lines[i])
            s->brk()
        }

        // The table lookups: each needs its target feature in the
        // function the form is written in, which lane_path checked. Only
        // the compile's architecture has one; a header has all three, each
        // under its architecture's macro.
        var guards = [
            "defined(__x86_64__) || defined(__i386__)",
            "defined(__aarch64__)",
            "defined(__wasm__)",
        ]

        var fams = [TargetFamily::X86, TargetFamily::AArch64, TargetFamily::Wasm]
        var texts = [
            "template <class V, class X> [[gnu::always_inline]] __attribute__((target(\"ssse3\"))) constexpr inline @LR@<V> @pshufb@(const V& t, const X& idx) noexcept { if constexpr (sizeof(V) != 16 || sizeof(t[0]) != 1) { return ::@lookup@(t, idx); } else { if consteval { return ::@lookup@(t, idx); } using C = char __attribute__((vector_size(16))); using B8 = unsigned char __attribute__((vector_size(16))); B8 k = __builtin_elementwise_add_sat((B8)idx, (B8){} + (unsigned char)0x70); return {(V)__builtin_ia32_pshufb128((C)t, (C)k)}; } }",
            "template <class V, class X> [[gnu::always_inline]] constexpr inline @LR@<V> @tbl@(const V& t, const X& idx) noexcept { if constexpr (sizeof(V) != 16 || sizeof(t[0]) != 1) { return ::@lookup@(t, idx); } else { if consteval { return ::@lookup@(t, idx); } using N8 = __attribute__((neon_vector_type(16))) signed char; return {(V)__builtin_neon_vqtbl1q_v((N8)t, (N8)idx, 48)}; } }",
            "template <class V, class X> [[gnu::always_inline]] __attribute__((target(\"simd128\"))) constexpr inline @LR@<V> @swizzle@(const V& t, const X& idx) noexcept { if constexpr (sizeof(V) != 16 || sizeof(t[0]) != 1) { return ::@lookup@(t, idx); } else { if consteval { return ::@lookup@(t, idx); } using C = signed char __attribute__((vector_size(16))); return {(V)__builtin_wasm_swizzle_i8x16((C)t, (C)idx)}; } }",
        ]

        for var i: usize = 0; i < texts.size(); ++i {
            if !header && fams[i] != fam {
                continue
            }

            if header {
                s->directive(at, "#if " + guards[i])
            }

            self._spell_shifts(at, texts[i])
            s->brk()
            if header {
                s->directive(at, "#endif")
            }
        }

        if header {
            s->directive(at, "#endif")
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
        if user {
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
        var fail_body = "unsigned char b[80]; " + z + " at = 0; " + lead + "if (neg) { b[at++] = 45; i = 0 - i; } " + di + mid + dn + self._crash_die()
        if self._crash_traps() {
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

    /// The call a compiler-inserted crash ends in, over the message in
    /// `b[0..at)`: the program's `@crash_handler` when it has one, else the
    /// runtime's entry, both declared by _index_check_helpers.
    priv fn _crash_die(self) -> string {
        if self._cg->opts.crash_handler {
            return "::" + LowerTargets::crash_exit(true) + "(b, at, " + f"{ABORT_EXIT_CODE}" + ");"
        }

        return "::" + LowerTargets::rt_crash() + "(b, at);"
    }

    /// An image with no OS (the target's, or --freestanding) and no os
    /// layer links no runtime: with no handler of the program's to tell, a
    /// compiler-inserted crash traps. The bare flags drop the os layer
    /// without --freestanding, so the target's own answer counts too.
    priv fn _crash_traps(self) -> bool {
        return (self._cg->opts.freestanding || self._cg->opts.no_os)
            && !self._cg->opts.runtime_linked
            && !self._cg->opts.crash_handler
    }

    /// Runtime arrays: the stack slot and its two weak
    /// hooks, the fit check, the heap path, the owner and the view. Needs
    /// _index_check_helpers (`__kairo_ix`, the crash entries) and
    /// _cxx_alloc_helpers ahead (the global allocator's path, for a builtin
    /// tree without alloc_raw).
    ///
    /// The cap and the margin are constants of the build: 256 KiB and 64 KiB,
    /// or a quarter and an eighth of a stack below 1 MiB the build knows
    /// (EmitOptions::rta_cap). Nothing assumes a stack: with no hook and no
    /// floor the slot says "no limit" and every array takes the heap.
    priv fn _rta_helpers(self, header: bool) {
        var at = self._tu_at()
        var s  = self._cg->out()
        var z  = LowerTargets::cxx_size_t()
        // an address as a number: the text reaches clang as tokens, so no
        // predefined macro (`__UINTPTR_TYPE__`) is expanded; usize is the
        // width of an address on every target Kairo has
        var up = z.copy()
        if header {
            s->directive(at, "#ifndef " + LowerTargets::rta_guard())
            s->directive(at, "#define " + LowerTargets::rta_guard())
        }

        var budget = self._cg->opts.stack_budget
        var cap    = self._cg->opts.rta_cap()
        var margin = self._cg->opts.rta_margin()

        var pn  = LowerTargets::placement_tag()
        var low = LowerTargets::stack_low()
        var tl  = if (self._cg->opts.freestanding) => ("") else => "thread_local "
        var lead = "[[gnu::cold, gnu::noinline]] __attribute__((noreturn)) inline void __kairo_rta_die("
        var put = "{ " + z + " pw[20]; int np = 0; " + z + " q = 1; pw[np++] = 1; while (q <= static_cast<" + z + ">(-1) / 10 && q * 10 <= v) { q *= 10; pw[np++] = q; } while (np > 0) { " + z + " w = pw[--np]; unsigned char c = 48; while (v >= w) { v -= w; ++c; } b[at++] = c; } } "
        var text = "for (const char* p = t; *p && at < 200; ++p) { b[at++] = static_cast<unsigned char>(*p); } "
        var die = if (self._crash_traps()) => ("(void)t0; (void)x; (void)neg; (void)t1; (void)y; (void)t2; __builtin_trap();")
                  else => "unsigned char b[256]; " + z + " at = 0; { const char* t = t0; " + text + "} if (neg) { b[at++] = 45; } { " + z + " v = x; " + put + "} { const char* t = t1; " + text + "} if (*t1) { " + z + " v = y; " + put + "} { const char* t = t2; " + text + "} " + self._crash_die()
        self._placement_block()
        var lines: [string]

        // the slot: unset is all ones, so the hot path fails closed; in an
        // executable its offset is a link-time constant (local-exec)
        var tm = if (self._cg->opts.freestanding) => ("") else => self._spell->program_tls_model()
        lines.push(
            "inline constinit " + tl + up + " " + low + tm + " = ~static_cast<" + up + ">(0);",
        )

        lines.push(
            "extern \"C\" [[gnu::weak]] bool " + LowerTargets::stack_query() + "(" + up + "* low) noexcept { (void)low; return false; }",
        )

        if self._cg->opts.elf {
            lines.push(
                "extern \"C\" { [[gnu::weak]] extern char " + LowerTargets::stack_floor() + "[]; }",
            )
        }

        lines.push(
            "extern \"C\" inline void " + LowerTargets::stack_set() + "(" + up + " low) noexcept { " + low + " = low; }",
        )

        // "<t0>[-]<x><t1><y><t2>": y is printed only when t1 is not empty
        lines.push(
            lead + "const char* t0, " + z + " x, bool neg, const char* t1, " + z + " y, const char* t2) noexcept { " + die + " }",
        )

        // every byte count of a runtime array, overflow-checked
        lines.push(
            "inline " + z + " " + LowerTargets::rta_bytes() + "(" + z + " len, " + z + " size) noexcept { " + z + " bytes; if (__builtin_mul_overflow(len, size, &bytes)) ::__kairo_rta_die(\"array of \", len, false, \" elements of \", size, \" bytes does not fit in memory\"); return bytes; }",
        )

        var floor = if (self._cg->opts.elf) => ("else if (" + LowerTargets::stack_floor() + ") { lo = reinterpret_cast<" + up + ">(" + LowerTargets::stack_floor() + "); } ")
                    else => ""
        // the stack budget caps what a hook reports: from the
        // first query's frame, the closest this side has to the stack's top
        var cap_lo = if (budget > 0) => (f"if (sp > {budget}u && lo < sp - {budget}u) lo = sp - {budget}u; ")
                     else => ""
        lines.push(
            "[[gnu::cold, gnu::noinline]] inline bool " + LowerTargets::stack_slow() + "(" + z + " len, " + z + " size) noexcept { " + z + " bytes = ::" + LowerTargets::rta_bytes() + "(len, size); if (bytes == 0) return true; " + up + " sp = reinterpret_cast<" + up + ">(__builtin_frame_address(0)); if (" + low + " == ~static_cast<" + up + ">(0)) { " + up + " lo = 0; if (::" + LowerTargets::stack_query() + "(&lo)) { } " + floor + "else { " + low + " = ~static_cast<" + up + ">(0) - 1; return false; } " + cap_lo + low + " = lo + " + f"{margin}" + "u; } return bytes <= " + f"{cap}" + "u && bytes <= sp && sp - bytes >= " + low + "; }",
        )

        lines.push(
            "template <class I> [[gnu::always_inline]] constexpr " + z + " " + LowerTargets::rta_len() + "(I v) noexcept { if constexpr (__is_signed(I)) { if (v < 0) [[unlikely]] ::__kairo_rta_die(\"array length \", static_cast<" + z + ">(0) - static_cast<" + z + ">(v), true, \"\", 0, \" is negative\"); } if constexpr (sizeof(I) > sizeof(" + z + ")) { if (v > static_cast<I>(static_cast<" + z + ">(-1))) [[unlikely]] ::__kairo_rta_die(\"array length above \", static_cast<" + z + ">(-1), false, \"\", 0, \" does not fit usize\"); } return static_cast<" + z + ">(v); }",
        )

        lines.push(
            "template <class T> [[gnu::always_inline]] inline bool " + LowerTargets::rta_fits() + "(" + z + " len) noexcept { return (len <= " + f"{cap}u" + " / sizeof(T) && reinterpret_cast<" + up + ">(__builtin_stack_address()) - len * sizeof(T) >= " + low + ") ? true : ::" + LowerTargets::stack_slow() + "(len, sizeof(T)); }",
        )

        // the heap path: the allocator in effect (the innermost scoped one,
        // else the global one) through the builtin's raw entry points, and
        // on failure its own out-of-memory path (the program's @oom_handler,
        // then the crash family), never a bare trap. Declared here: the
        // block is written ahead of every declaration the plan admits.
        var *ar?         = self._rta_alloc_fn(AllocFn::AllocRaw)
        var *ao?         = self._rta_alloc_fn(AllocFn::AllocRawAfterOom)
        var *fr?         = self._rta_alloc_fn(AllocFn::FreeRaw)
        var heap: string
        var fre:  string
        var al           = "alignof(T) > 16 ? alignof(T) : 16"
        if ar != &null && ao != &null && fr != &null {
            var raw = [unwrap!(ar), unwrap!(ao), unwrap!(fr)]
            for var i: usize = 0; i < raw.size(); ++i {
                var *f = raw[i]
                self._wrapped(f, fn () { self._free_fn_decl(f, &null) })
            }

            heap = "unsigned char* p = " + self._spell->qual_name(
                ar,
            ) + "(bytes, al); if (" + LowerTargets::clang_expect() + "(p == nullptr, 0)) p = " + self._spell->qual_name(
                ao,
            ) + "(bytes, al); return p;"
            fre = self._spell->qual_name(
                fr,
            ) + "(reinterpret_cast<unsigned char*>(data), len * sizeof(T), " + al + ")"
        } else {
            // a builtin tree without the raw entry points: the global
            // allocator's C symbols
            heap = "return ::" + LowerTargets::cxx_alloc_got() + "(::" + LowerTargets::global_alloc_symbol(
                GlobalAllocFn::Alloc,
            ) + "(bytes, al), "
            if self._cg->opts.oom_handler {
                heap += "bytes, al, "
            }

            heap += "false);"
            fre = "::" + LowerTargets::global_alloc_symbol(
                GlobalAllocFn::Free,
            ) + "(reinterpret_cast<unsigned char*>(data), len * sizeof(T), " + al + ")"
        }

        lines.push(
            "[[gnu::cold, gnu::noinline]] inline void* __kairo_rta_heap(" + z + " bytes, " + z + " al) noexcept { " + heap + " }",
        )

        lines.push(
            "template <class T> [[gnu::always_inline]] inline T* " + LowerTargets::rta_ptr() + "(bool st, unsigned char* store, " + z + " len) noexcept { constexpr " + z + " al = alignof(T) > 16 ? alignof(T) : 16; return static_cast<T*>(__builtin_assume_aligned(st ? static_cast<void*>(store) : ::__kairo_rta_heap(len * sizeof(T), al), al)); }",
        )

        lines.push(
            "struct " + LowerTargets::rta_default_tag() + " {}; struct " + LowerTargets::rta_raw_tag() + " {};",
        )

        var rt = LowerTargets::rta()
        var rv = LowerTargets::rta_view()
        var ix = "T& operator[](" + z + " i) const noexcept { return data[i]; } T* begin() const noexcept { return data; } T* end() const noexcept { return data + len; }"
        var mk = "::new (static_cast<void*>(d + built), ::" + pn + "{}) T()"
        lines.push(
            "template <class T> struct " + rt + " { T* data; " + z + " len; " + z + " built; bool heap; " + rt + "(T* d, " + z + " n, bool h, ::" + LowerTargets::rta_default_tag() + ") : data(d), len(n), built(0), heap(h) { if constexpr (__is_trivially_constructible(T)) { if (n) __builtin_memset(static_cast<void*>(d), 0, n * sizeof(T)); built = n; } else { for (; built < n; ++built) " + mk + "; } } " + rt + "(T* d, " + z + " n, bool h, ::" + LowerTargets::rta_raw_tag() + ") noexcept : data(d), len(n), built(0), heap(h) {} " + rt + "(const " + rt + "&) = delete; " + rt + "& operator=(const " + rt + "&) = delete; ~" + rt + "() { if constexpr (!__is_trivially_destructible(T)) { while (built) data[--built].~T(); } if (heap) [[unlikely]] " + fre + "; } " + ix + " };",
        )

        // a global's: the buffer when the length fits it, else the heap,
        // its size overflow-checked as the cold path checks a local's
        var gp = "template <class T> inline T* " + LowerTargets::rta_global_ptr() + "(unsigned char* b, " + z + " n, " + z + " h) noexcept { if (n <= h) return reinterpret_cast<T*>(b); return static_cast<T*>(::__kairo_rta_heap(::" + LowerTargets::rta_bytes() + "(n, sizeof(T)), alignof(T) > 16 ? alignof(T) : 16)); }"
        lines.push(gp)
        var rg = LowerTargets::rta_global()
        lines.push(
            "template <class T> struct " + rg + " : ::" + rt + "<T> { static constexpr " + z + " H = 4096 / sizeof(T) ? 4096 / sizeof(T) : 1; alignas(alignof(T) > 16 ? alignof(T) : 16) unsigned char buf[H * sizeof(T)]; explicit " + rg + "(" + z + " n) : ::" + rt + "<T>(::" + LowerTargets::rta_global_ptr() + "<T>(buf, n, H), n, n > H, ::" + LowerTargets::rta_default_tag() + "{}) {} };",
        )

        lines.push(
            "template <class T> struct " + rv + " { T* data; " + z + " len; " + rv + "(T* d, " + z + " n) noexcept : data(d), len(n) {} template <class U, " + z + " N> " + rv + "(U (&a)[N]) noexcept : data(a), len(N) {} template <class U> " + rv + "(const ::" + rt + "<U>& a) noexcept : data(a.data), len(a.len) {} template <class U> " + rv + "(const ::" + rv + "<U>& a) noexcept : data(a.data), len(a.len) {} " + ix + " };",
        )

        // rows: one owner of every element, a row a view at stride `cols`;
        // the product is checked here, its size in bytes by the fit check
        var rw = LowerTargets::rta_rows()
        lines.push(
            "inline " + z + " " + LowerTargets::rta_total() + "(" + z + " m, " + z + " n) noexcept { " + z + " t; if (__builtin_mul_overflow(m, n, &t)) ::__kairo_rta_die(\"array of \", m, false, \" rows of \", n, \" elements does not fit in memory\"); return t; }",
        )

        var row = "::" + rv + "<T>(e.data + "
        lines.push(
            "template <class T> struct " + rw + " { ::" + rt + "<T> e; " + z + " len; " + z + " cols; template <class G> " + rw + "(T* d, " + z + " m, " + z + " n, bool h, G g) : e(d, m * n, h, g), len(m), cols(n) {} ::" + rv + "<T> operator[](" + z + " i) const noexcept { return " + row + "i * cols, cols); } };",
        )

        self._rta_forms(&lines)

        lines.push(
            "template <class V, class A> [[gnu::always_inline]] inline V " + LowerTargets::rta_as_view() + "(const A& a) noexcept { return V(a.data, a.len); }",
        )

        lines.push(
            "[[gnu::always_inline]] inline void " + LowerTargets::rta_arg_check() + "(" + z + " have, " + z + " need, const unsigned char* t1) noexcept { if (have != need) [[unlikely]] ::__kairo_rta_die(\"argument has length \", have, false, reinterpret_cast<const char*>(t1), need, \"\"); }",
        )

        for var i: usize = 0; i < lines.size(); ++i {
            s->spell(at, lines[i])
            s->brk()
        }

        if header {
            s->directive(at, "#endif")
        }
    }

    /// The helpers RuntimeArrayLowering calls by name (PreambleHelper) that
    /// are not already part of the block above: the frame bytes, the owner
    /// over them or over the heap, and the steps of a fill loop. An owner is
    /// returned by value and never copied: C++ builds it in the variable.
    priv fn _rta_forms(self, @inout lines: [string]) {
        var z     = LowerTargets::cxx_size_t()
        var ai    = "[[gnu::always_inline]] inline "
        var cap   = f"{self._cg->opts.rta_cap()}u / sizeof(T)"
        var rt    = LowerTargets::rta()
        var rw    = LowerTargets::rta_rows()
        var store = "bool st, unsigned char* store, "
        var name = fn (h: PreambleHelper) -> string {
            return LowerTargets::preamble_helper(h)
        }

        lines.push(
            "template <class T> " + ai + z + " " + name(
                PreambleHelper::RtaRoom,
            ) + "(bool st, " + z + " len) noexcept { return st ? len * sizeof(T) : 0; }",
        )

        // a length Sema folded: under the cap the frame takes it, with no
        // room check; the bytes are a constant expression, so the storage is
        // an ordinary array
        lines.push(
            "template <class T> " + ai + "bool " + name(
                PreambleHelper::RtaFoldFits,
            ) + "(" + z + " len) noexcept { return len <= " + cap + " || ::" + LowerTargets::stack_slow() + "(len, sizeof(T)); }",
        )

        lines.push(
            "template <class T> constexpr " + z + " " + name(
                PreambleHelper::RtaFoldRoom,
            ) + "(" + z + " len) noexcept { return len && len <= " + cap + " ? len * sizeof(T) : 1; }",
        )

        // in the frame when `st`, else on the heap, the size checked by the
        // fit check; the short form is always on the heap, its size checked
        // here
        var in_frame = "(::" + LowerTargets::rta_ptr() + "<T>(st, store, len), "
        var on_heap = "(::" + LowerTargets::rta_global_ptr() + "<T>(nullptr, len, 0), "
        var own = "template <class T, class G> " + ai + "::" + rt + "<T> __kairo_rta_make("
        lines.push(
            own.copy() + store + z + " len, G g) { return ::" + rt + "<T>" + in_frame + "len, !st, g); }",
        )

        lines.push(
            own + z + " len, G g) { return ::" + rt + "<T>" + on_heap + "len, len != 0, g); }",
        )

        var rows = "template <class T, class G> " + ai + "::" + rw + "<T> __kairo_rta_make_rows("
        var dims = z.copy() + " m, " + z + " n, " + z + " len, G g) { return ::" + rw + "<T>"
        lines.push(rows.copy() + store + dims + in_frame + "m, n, !st, g); }")

        lines.push(rows + dims + on_heap + "m, n, len != 0, g); }")

        var kinds = [
            PreambleHelper::RtaOwn,
            PreambleHelper::RtaOwnRaw,
            PreambleHelper::RtaRows,
            PreambleHelper::RtaRowsRaw,
        ]

        for var i: usize = 0; i < kinds.size(); ++i {
            var of_rows = i >= 2
            var owner   = if (of_rows) => (rw.copy()) else => rt.copy()
            var make    = if (of_rows) => ("make_rows") else => "make"
            var tag = if (i % 2 == 0) => (LowerTargets::rta_default_tag())
                      else => LowerTargets::rta_raw_tag()
            lines.push(
                "template <class T, class... A> " + ai + "::" + owner + "<T> " + name(
                    kinds[i],
                ) + "(A... a) { return ::__kairo_rta_" + make + "<T>(a..., ::" + tag + "{}); }",
            )
        }

        // where the fill loop builds: a placement form of its own, the tag
        // and the address in one argument
        var at = "__kairo_rta_slot"
        lines.push("struct " + at + " { void* p; };")
        lines.push(
            "inline void* operator new(" + z + ", ::" + at + " s) noexcept { return s.p; }",
        )

        lines.push(
            "inline void operator delete(void*, ::" + at + ") noexcept {}",
        )

        var a = "const ::" + rt + "<T>& a) noexcept { return "
        lines.push(
            "template <class T> " + ai + "bool " + name(
                PreambleHelper::RtaMore,
            ) + "(" + a + "a.built < a.len; }",
        )

        lines.push(
            "template <class T> " + ai + "::" + at + " " + name(
                PreambleHelper::RtaNext,
            ) + "(" + a + "::" + at + "{static_cast<void*>(a.data + a.built)}; }",
        )

        lines.push(
            "template <class T> " + ai + "void " + name(
                PreambleHelper::RtaStep,
            ) + "(::" + rt + "<T>& a) noexcept { ++a.built; }",
        )

        // reads: an owner, rows and a view each have `len` and `[]`
        lines.push(
            "template <class A> " + ai + z + " " + name(
                PreambleHelper::RtaCount,
            ) + "(const A& a) noexcept { return a.len; }",
        )

        var size = "template <class T> " + ai + z + " " + name(
            PreambleHelper::RtaSize,
        ) + "(const ::"
        lines.push(
            size.copy() + rt + "<T>& a) noexcept { return a.len * sizeof(T); }",
        )

        lines.push(
            size.copy() + LowerTargets::rta_view() + "<T>& a) noexcept { return a.len * sizeof(T); }",
        )

        lines.push(
            size + rw + "<T>& a) noexcept { return a.e.len * sizeof(T); }",
        )

        // a view of the array for one subscript, the `[]` an operator so C++
        // evaluates the array before the index
        lines.push(
            "template <class A> struct __kairo_rtac { const A& a; template <class I> [[gnu::always_inline]] decltype(auto) operator[](I i) const noexcept { return a[::" + LowerTargets::index_check() + "(i, a.len)]; } };",
        )

        lines.push(
            "template <class A> " + ai + "::__kairo_rtac<A> " + name(
                PreambleHelper::RtaChecked,
            ) + "(const A& a) noexcept { return ::__kairo_rtac<A>{a}; }",
        )
    }

    /// The builtin's raw allocation function `k`, bound from alloc.k's TU, or
    /// null when this build's builtin tree has none.
    priv fn _rta_alloc_fn(self, k: AllocFn) -> *Declarations::FunctionDecl? {
        var *gs = unwrap!(self._cg->tu)->global_scope
        if is_null_addr(gs) {
            return &null
        }

        return dyn_cast_if_present<Declarations::FunctionDecl>(
            gs->well_known()->alloc_fn(k),
        )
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

            if Speller::is_alloc_record(e->decl) {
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
            if is_null_addr(nd) {
                continue
            }

            if isa<Declarations::UnionDecl>(nd) && cast<Declarations::UnionDecl>(nd)->is_anonymous {
                continue
            }

            taken.push(self._spell->leaf(nd))
        }

        for var i: usize = 0; i < lay->fields.size(); ++i {
            var *f = lay->fields[i]
            if !is_null_addr(f) && !f->is_anonymous_union {
                taken.push(self._spell->leaf(f))
            }
        }

        for var i: usize = 0; i < lay->methods.size(); ++i {
            var *m = lay->methods[i]
            if !is_null_addr(m) {
                taken.push(self._spell->leaf(m))
            }
        }

        for var i: usize = 0; i < en->variants.size(); ++i {
            var *v = en->variants[i]
            if !is_null_addr(v) && v->adt_member != &null {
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
            if !is_null_addr(m) && Declarations::adt_role_is_nullable(m->adt_role) {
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
            var keep = !is_null_addr(v) && !v->is_pack_expansion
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
