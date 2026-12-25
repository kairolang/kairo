/// --- The Kairo Project ----------------------------- Providers/Musl.k --- ///
///
///   The musl provider: musl from the shipped source tree (SysRoot.md 4.4 and
///   4.6), with no make and no shell.
///
///   headers is musl's `make install-headers ARCH=<a>` restated: include/,
///   then arch/generic/bits and arch/<a>/bits over include/bits, then the two
///   generated headers (bits/alltypes.h from tools/mkalltypes.sed, bits/
///   syscall.h from syscall.h.in), then the kernel UAPI from linux-uapi/.
///
///   libs is musl's Makefile source selection and compile rules, run as a
///   kcc loop: every src/*/<a>/*.[csS] replaces the generic src/*/*.c of the
///   same stem, libc.a holds src/ and compat/ objects (all -fPIC: with -fPIC
///   in CFLAGS configure sets AOBJS = LOBJS), crt objects get -DCRT, the
///   NOSSP list gets -fno-stack-protector. The flag sets are what musl's
///   configure decides for kcc (it decides the same on every arch ksys
///   builds; only ARCH and SUBARCH differ), so configure itself never runs.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "algorithm"
ffi "c++" import "vector"
ffi "c++" import "llvm/ADT/SmallVector.h"

import API::FS::LinkFS
import API::Text::LinkText
import Sysroot::Outcome::SysOutcome
import Sysroot::Provider::{
    StageCtx,
    SysrootProvider,
}
import Sysroot::Share::SysQuirk
import Sysroot::SysRun::{
    SysJobs,
    SysRun,
}
import Sysroot::SysUtil::SysUtil

/// configure's CFLAGS_C99FSE for kcc.
fn musl_c99fse() -> [string] {
    var v: [string]
    v.push("-std=c99")
    v.push("-nostdinc")
    v.push("-ffreestanding")
    v.push("-fexcess-precision=standard")
    v.push("-frounding-math")
    v.push("-fno-strict-aliasing")
    v.push("-Wa,--noexecstack")
    return v
}

/// configure's CFLAGS_AUTO for kcc.
fn musl_cflags_auto() -> [string] {
    var v: [string]
    v.push("-pipe")
    v.push("-fomit-frame-pointer")
    // A backtrace from a signal handler steps through an interrupted libc
    // function written in C, at any instruction of it.
    v.push("-fasynchronous-unwind-tables")
    v.push("-ffunction-sections")
    v.push("-fdata-sections")
    v.push("-Wno-pointer-to-int-cast")
    v.push("-Werror=implicit-function-declaration")
    v.push("-Werror=implicit-int")
    v.push("-Werror=pointer-sign")
    v.push("-Werror=pointer-arith")
    v.push("-Werror=int-conversion")
    v.push("-Werror=incompatible-pointer-types")
    v.push("-Waddress")
    v.push("-Warray-bounds")
    v.push("-Wchar-subscripts")
    v.push("-Wduplicate-decl-specifier")
    v.push("-Winit-self")
    v.push("-Wreturn-type")
    v.push("-Wsequence-point")
    v.push("-Wstrict-aliasing")
    v.push("-Wunused-function")
    v.push("-Wunused-label")
    v.push("-Wunused-variable")
    return v
}

/// The Makefile's NOSSP_OBJS filter over libc objects (crt objects always).
fn musl_nossp(const stem: string) -> bool {
    return stem == "__libc_start_main"
        || stem == "__init_tls"
        || stem == "__stack_chk_fail"
        || stem == "__set_thread_area"
        || stem == "memset"
        || stem == "memcpy"
}

/// One object of the Makefile's ALL_OBJS: where it comes from.
pub struct MuslObj {
    pub var obj: string ///< "src/string/x86_64/memcpy" (no extension), as obj/<obj>.o
    pub var src: string ///< the source, relative to the musl tree
}

extend MuslObj {
    /// A copy; the strings are not copyable by assignment.
    pub fn copy(const self) -> MuslObj {
        return MuslObj { obj: self.obj.copy(), src: self.src.copy() }
    }
}

pub class MuslProvider derives SysrootProvider {
    pub fn MuslProvider(self) = default

    pub override fn id(self) -> string {
        return "musl"
    }

    /// Stage libc-headers: install-headers, then the UAPI.
    pub override fn headers(self,
                            ctx:        *StageCtx,
                            const dst:  string,
                            @inout out: SysOutcome) -> bool {
        var ma  = ""
        var src = ""
        if !MuslProvider::_resolve(ctx, &ma, &src, &out) {
            return false
        }

        var inc = dst.copy() + "/include"
        if !MuslProvider::install_headers(src, ma, inc) {
            return out.fail(
                f"musl install-headers ARCH={ma} into {inc} failed",
                "",
            )
        }

        for *u in ctx->recipe.list("libc", "uapi") {
            var from = ctx->share_path(*u)
            if !LinkFS::is_dir(from) {
                return out.refuse(f"share input {from} missing", "")
            }

            if !ctx->materialise(from, inc, &out) {
                return false
            }
        }

        return true
    }

    /// Stage libc-libs: libc.a, the crt objects and the empty libraries.
    pub override fn libs(self, ctx: *StageCtx, const dst: string, @inout out: SysOutcome) -> bool {
        var ma  = ""
        var src = ""
        if !MuslProvider::_resolve(ctx, &ma, &src, &out) {
            return false
        }

        var obj = ctx->stage.copy() + "/obj"
        var gen = obj.copy() + "/include/bits"
        if !LinkFS::make_dirs(gen) || !LinkFS::make_dirs(obj.copy() + "/src/internal") {
            return out.fail(f"cannot create {obj}", "")
        }

        if !LinkFS::write(
            gen.copy() + "/alltypes.h",
            MuslProvider::alltypes(src, ma),
        )
            || !LinkFS::write(
                gen.copy() + "/syscall.h",
                MuslProvider::syscall_h(src, ma),
            ) {
            return out.fail(
                f"cannot write the generated headers under {gen}",
                "",
            )
        }

        var ver = ""
        LinkFS::read(src.copy() + "/VERSION", &ver)
        var vh = f"#define VERSION \x22{LinkText::trim(ver)}\x22\n"
        if !LinkFS::write(obj.copy() + "/src/internal/version.h", vh) {
            return out.fail(f"cannot write {obj}/src/internal/version.h", "")
        }

        var objs = MuslProvider::objects(src, ma)
        var base = ctx->kcc(ctx->stage)
        for *f in musl_c99fse() {
            base.push(f->copy())
        }

        base.push("-D_XOPEN_SOURCE=700")
        base.push("-I" + src + "/arch/" + ma)
        base.push("-I" + src + "/arch/generic")
        base.push("-I" + obj + "/src/internal")
        base.push("-I" + src + "/src/include")
        base.push("-I" + src + "/src/internal")
        base.push("-I" + obj + "/include")
        base.push("-I" + src + "/include")
        for *f in musl_cflags_auto() {
            base.push(f->copy())
        }

        for *f in ctx->recipe.list("libc", "cflags") {
            base.push(f->copy())
        }

        // A 32-bit Arm unwind table names libunwind's personality routine. A
        // strong reference pulls libunwind into every static program, and a
        // dynamic libc would leave it undefined.
        if ma == "arm" {
            var weak = obj.copy() + "/src/internal/unwind_weak.h"
            if !LinkFS::write(
                weak,
                "#ifndef __ASSEMBLER__\n__asm__(\x22.weak __aeabi_unwind_cpp_pr0\x22);\n__asm__(\x22.weak __aeabi_unwind_cpp_pr1\x22);\n#endif\n",
            ) {
                return out.fail(f"cannot write {weak}", "")
            }

            base.push("-include")
            base.push(weak)
        }

        var logs = ctx->log_dir.copy() + "/cc"
        LinkFS::make_dirs(logs)
        var jobs = SysJobs()
        jobs.limit(ctx->jobs)
        var archive          = llvm::SmallVector<string, 8>()
        var crts:   [string]
        for var i: usize = 0; i < objs.size(); ++i {
            var *o  = &objs[i]
            var crt = LinkText::starts_with(o->obj.copy(), "crt/")
            var libc = LinkText::starts_with(o->obj.copy(), "src/")
                || LinkText::starts_with(o->obj.copy(), "compat/")
            if !crt && !libc {
                continue
            }

            // libc objects are the Makefile's .lo (AOBJS = LOBJS); crt
            // objects stay .o.
            var ext  = if (crt) => (".o") else => ".lo"
            var path = obj.copy() + "/" + o->obj + ext
            LinkFS::make_dirs(LinkFS::parent(path))
            var argv = base.copy()
            var stem = LinkFS::filename(o->obj)
            if o->obj == "crt/Scrt1" || o->obj == "crt/rcrt1" {
                argv.push("-fPIC")
            }

            if crt || musl_nossp(stem) {
                argv.push("-fno-stack-protector")
            }

            if crt {
                argv.push("-DCRT")
            } else {
                argv.push("-fPIC")
            }

            argv.push("-c")
            argv.push("-o")
            argv.push(path.copy())
            argv.push(src.copy() + "/" + o->src)
            if !jobs.add(argv, f"{logs}/{i}.log") {
                break
            }

            if crt {
                crts.push(path)
            } else {
                archive.push_back(path)
            }
        }

        if !jobs.wait_all() {
            var text = ""
            LinkFS::read(jobs.failed_log, &text)
            var first = SysUtil::first_error(text)
            return out.fail(f"musl: {first}", "")
        }

        LinkFS::remove_tree(logs)
        var lib = dst.copy() + "/lib"
        LinkFS::make_dirs(lib)
        for *t in ctx->recipe.list("libc", "targets") {
            var name = LinkFS::filename(*t)
            if name == "libc.a" {
                if !LinkFS::write_archive(
                    lib.copy() + "/libc.a",
                    Slice<const string>(archive.data(), archive.size()),
                ) {
                    return out.fail(f"cannot write {lib}/libc.a", "")
                }
            } else if LinkText::ends_with(name.copy(), ".o") {
                // lib/%.o: obj/crt/<ARCH>/%.o first, then obj/crt/%.o.
                var stem = LinkText::slice(name, 0, name.size() - 2)
                var from = obj.copy() + "/crt/" + ma + "/" + name
                if !LinkFS::is_file(from) {
                    from = obj.copy() + "/crt/" + name
                }

                if !LinkFS::is_file(from) {
                    return out.fail(
                        f"musl: no crt object {stem} for ARCH={ma}",
                        "",
                    )
                }

                if !SysRun::put_file(from, lib.copy() + "/" + name, false) {
                    return out.fail(f"cannot copy {from}", "")
                }
            } else if LinkText::ends_with(name.copy(), ".a") {
                // EMPTY_LIBS: `ar rc` with no members.
                if !LinkFS::write(lib.copy() + "/" + name, "!<arch>\n") {
                    return out.fail(f"cannot write {lib}/{name}", "")
                }
            }
        }

        LinkFS::remove_tree(obj)
        return true
    }

    /// `make install-headers` for ARCH `ma` from the musl tree `src` into
    /// `inc`. Later writes win, in the Makefile's rule order: include/,
    /// then the generated bits, then arch/generic/bits, then arch/<ma>/bits.
    pub static fn install_headers(const src: string, const ma: string, const inc: string) -> bool {
        var none: [string]
        var sub            = src.copy() + "/include"
        for *n in LinkFS::list_dir(sub) {
            var p = sub.copy() + "/" + *n
            if LinkFS::is_dir(p) {
                for *m in LinkFS::list_dir(p) {
                    if LinkText::ends_with(m->copy(), ".h")
                        && LinkFS::is_file(p.copy() + "/" + *m) {
                        if !SysRun::put_file(
                            p.copy() + "/" + *m,
                            inc.copy() + "/" + *n + "/" + *m,
                            false,
                        ) {
                            return false
                        }
                    }
                }
            } else if LinkText::ends_with(n->copy(), ".h") {
                if !SysRun::put_file(p, inc.copy() + "/" + *n, false) {
                    return false
                }
            }
        }

        LinkFS::make_dirs(inc.copy() + "/bits")
        if !LinkFS::write(
            inc.copy() + "/bits/alltypes.h",
            MuslProvider::alltypes(src, ma),
        )
            || !LinkFS::write(
                inc.copy() + "/bits/syscall.h",
                MuslProvider::syscall_h(src, ma),
            ) {
            return false
        }

        var dirs: [string]
        dirs.push(src.copy() + "/arch/generic/bits")
        dirs.push(src.copy() + "/arch/" + ma + "/bits")
        for *d in dirs {
            for *n in LinkFS::list_dir(*d) {
                if LinkText::ends_with(n->copy(), ".h")
                    && !SysRun::put_file(
                        d->copy() + "/" + *n,
                        inc.copy() + "/bits/" + *n,
                        false,
                    ) {
                    return false
                }
            }
        }

        return true
    }

    /// obj/include/bits/alltypes.h: tools/mkalltypes.sed over
    /// arch/<ma>/bits/alltypes.h.in then include/alltypes.h.in.
    pub static fn alltypes(const src: string, const ma: string) -> string {
        var a = ""
        var b = ""
        LinkFS::read(src.copy() + "/arch/" + ma + "/bits/alltypes.h.in", &a)
        LinkFS::read(src.copy() + "/include/alltypes.h.in", &b)
        var out = ""
        for *l in MuslProvider::_lines(a.copy() + b) {
            out += MuslProvider::_mkalltypes(*l)
            out += "\n"
        }

        return out
    }

    /// obj/include/bits/syscall.h: syscall.h.in, then every line of it that
    /// names __NR_ again with its first __NR_ spelled SYS_.
    pub static fn syscall_h(const src: string, const ma: string) -> string {
        var text = ""
        LinkFS::read(src.copy() + "/arch/" + ma + "/bits/syscall.h.in", &text)
        var out = text.copy()
        for *l in MuslProvider::_lines(text) {
            var at = LinkText::find(*l, "__NR_", 0)
            if at < l->size() {
                out += LinkText::slice(*l, 0, at) + "SYS_" + LinkText::slice(
                    *l,
                    at + 5,
                    l->size(),
                ) + "\n"
            }
        }

        return out
    }

    /// The Makefile's ALL_OBJS for ARCH `ma`, sorted as make sorts them,
    /// each with the source its pattern rules would pick.
    pub static fn objects(const src: string, const ma: string) -> [MuslObj] {
        var dirs: [string]
        var top            = SysUtil::list_dir(src.copy() + "/src")
        SysUtil::sort(&top)
        for *d in top {
            if LinkFS::is_dir(src.copy() + "/src/" + *d) {
                dirs.push("src/" + *d)
            }
        }

        dirs.push("src/malloc/mallocng")
        dirs.push("crt")
        dirs.push("ldso")
        var compat = MuslProvider::_compat_dirs(src, ma)
        for *d in compat {
            dirs.push(d->copy())
        }

        var base_objs: [string]
        var base_srcs: [string]
        var arch_objs: [string]
        var arch_srcs: [string]
        for *d in dirs {
            for *n in LinkFS::list_dir(src.copy() + "/" + *d) {
                if LinkText::ends_with(n->copy(), ".c")
                    && LinkFS::is_file(src.copy() + "/" + *d + "/" + *n) {
                    base_objs.push(
                        d->copy() + "/" + LinkText::slice(*n, 0, n->size() - 2),
                    )

                    base_srcs.push(d->copy() + "/" + *n)
                }
            }

            var ad = d->copy() + "/" + ma
            for *n in LinkFS::list_dir(src.copy() + "/" + ad) {
                var rank = MuslProvider::_ext_rank(*n)
                if rank == 0 || !LinkFS::is_file(src.copy() + "/" + ad + "/" + *n) {
                    continue
                }

                var stem = ad.copy() + "/" + LinkText::slice(
                    *n,
                    0,
                    n->size() - 2,
                )

                // Two arch sources of one stem: make's first pattern rule
                // that applies wins (.s, then .S, then .c).
                var dup = false
                for var i: usize = 0; i < arch_objs.size(); ++i {
                    if arch_objs[i] == stem {
                        dup = true
                        if rank < MuslProvider::_ext_rank(
                            LinkFS::filename(arch_srcs[i]),
                        ) {
                            arch_srcs[i] = ad.copy() + "/" + *n
                        }
                    }
                }

                if !dup {
                    arch_objs.push(stem)
                    arch_srcs.push(ad.copy() + "/" + *n)
                }
            }
        }

        // REPLACED_OBJS: an arch object stands in for the generic one at
        // the same path minus /<ARCH>/.
        var replaced: [string]
        var marker             = "/" + ma + "/"
        for *o in arch_objs {
            var at = LinkText::find(*o, marker, 0)
            if at < o->size() {
                replaced.push(
                    LinkText::slice(*o, 0, at) + "/" + LinkText::slice(
                        *o,
                        at + marker.size(),
                        o->size(),
                    ),
                )
            }
        }

        var keys: [string]
        var out:  [MuslObj]
        for var i: usize = 0; i < base_objs.size(); ++i {
            if !SysUtil::contains(replaced, base_objs[i]) {
                keys.push(base_objs[i].copy())
            }
        }

        for *o in arch_objs {
            if !SysUtil::contains(replaced, *o) {
                keys.push(o->copy())
            }
        }

        SysUtil::sort(&keys)
        for *k in keys {
            var m = MuslObj{}
            m.obj = k->copy()
            for var i: usize = 0; i < arch_objs.size(); ++i {
                if arch_objs[i] == *k {
                    m.src = arch_srcs[i].copy()
                }
            }

            if m.src.is_empty() {
                m.src = k->copy() + ".c"
            }

            // libc.a lists src/ objects before compat/ ones; crt/ and ldso/
            // are not in it and keep their sorted place.
            out.push(m)
        }

        var ordered: [MuslObj]
        for *m in out {
            if !LinkText::starts_with(m->obj.copy(), "compat/") {
                ordered.push(m->copy())
            }
        }

        for *m in out {
            if LinkText::starts_with(m->obj.copy(), "compat/") {
                ordered.push(m->copy())
            }
        }

        return ordered
    }

    /// musl's ARCH for the target: a quirk's musl_arch, else the recipe's
    /// [per_arch.musl_arch]. Also checks the source tree has that arch.
    priv static fn _resolve(ctx:        *StageCtx,
                            @inout ma:  string,
                            @inout src: string,
                            @inout out: SysOutcome) -> bool {
        ma = ""
        for *q in ctx->quirks {
            if !q->musl_arch.is_empty() {
                ma = q->musl_arch.copy()
            }
        }

        if ma.is_empty() {
            ma = ctx->recipe.expand("{per_arch.musl_arch}", &ctx->target)
        }

        if ma.is_empty() || LinkText::contains(ma, "{") {
            return out.refuse(
                f"musl has no ARCH for {ctx->target.arch}: the recipe has no [per_arch.musl_arch] entry",
                "",
            )
        }

        src = ctx->share.copy() + "/musl"
        if !LinkFS::is_dir(src.copy() + "/arch/" + ma)
            || !LinkFS::is_file(src.copy() + "/VERSION") {
            return out.refuse(
                f"share input {src} is not a musl source tree with arch/{ma}",
                "",
            )
        }

        return true
    }

    /// arch/<ma>/arch.mak's COMPAT_SRC_DIRS (compat/time32 on the 32-bit
    /// arches whose time_t was 32 bits).
    priv static fn _compat_dirs(const src: string, const ma: string) -> [string] {
        var out: [string]
        var text          = ""
        if !LinkFS::read(src.copy() + "/arch/" + ma + "/arch.mak", &text) {
            return out
        }

        for *l in MuslProvider::_lines(text) {
            var t = LinkText::trim(*l)
            if LinkText::starts_with(t.copy(), "COMPAT_SRC_DIRS") {
                var eq = LinkText::find(t, "=", 0)
                for *w in SysUtil::split(LinkText::trim(LinkText::slice(t, eq + 1, t.size())), (' ' as u8)) {
                    if !w->is_empty() {
                        out.push(w->copy())
                    }
                }
            }
        }

        return out
    }

    /// 1 .s, 2 .S, 3 .c; 0 for anything else.
    priv static fn _ext_rank(const n: string) -> i32 {
        if LinkText::ends_with(n.copy(), ".s") {
            return 1
        }

        if LinkText::ends_with(n.copy(), ".S") {
            return 2
        }

        if LinkText::ends_with(n.copy(), ".c") {
            return 3
        }

        return 0
    }

    /// One line through tools/mkalltypes.sed's three substitutions.
    priv static fn _mkalltypes(const l: string) -> string {
        if LinkText::starts_with(l.copy(), "TYPEDEF ") && LinkText::ends_with(l.copy(), ";") {
            // TYPEDEF \(.*\) \([^ ]*\);$ : the name is the last word.
            var body = LinkText::slice(l, 8, l.size() - 1)
            var sp   = body.size()
            for var i: usize = 0; i < body.size(); ++i {
                if body.data()[i] == (' ' as u8) {
                    sp = i
                }
            }

            if sp < body.size() {
                var ty   = LinkText::slice(body, 0, sp)
                var name = LinkText::slice(body, sp + 1, body.size())
                return f"#if defined(__NEED_{name}) && !defined(__DEFINED_{name})\ntypedef {ty} {name};\n#define __DEFINED_{name}\n#endif\n"
            }

            return l.copy()
        }

        var kinds: [string]
        kinds.push("STRUCT")
        kinds.push("UNION")
        for *k in kinds {
            if !LinkText::starts_with(l.copy(), k->copy()) || !LinkText::ends_with(l.copy(), ";") {
                continue
            }

            // STRUCT * \([^ ]*\) \(.*\);$ : spaces, the tag, one space, the body.
            var i = k->size()
            if i >= l.size() || l.data()[i] != (' ' as u8) {
                continue
            }

            while i < l.size() && l.data()[i] == (' ' as u8) {
                i += 1
            }

            var j = i
            while j < l.size() && l.data()[j] != (' ' as u8) {
                j += 1
            }

            if j >= l.size() - 1 {
                continue
            }

            var tag  = LinkText::slice(l, i, j)
            var body = LinkText::slice(l, j + 1, l.size() - 1)
            var lo   = if (*k == "STRUCT") => ("struct") else => "union"
            return f"#if defined(__NEED_{lo}_{tag}) && !defined(__DEFINED_{lo}_{tag})\n{lo} {tag} {body};\n#define __DEFINED_{lo}_{tag}\n#endif\n"
        }

        return l.copy()
    }

    /// Lines without their '\n'; a final line without one is kept.
    priv static fn _lines(const s: string) -> [string] {
        var out: [string]
        var b:   usize    = 0
        for var i: usize = 0; i < s.size(); ++i {
            if s.data()[i] == ('\n' as u8) {
                out.push(LinkText::slice(s, b, i))
                b = i + 1
            }
        }

        if b < s.size() {
            out.push(LinkText::slice(s, b, s.size()))
        }

        return out
    }
}
