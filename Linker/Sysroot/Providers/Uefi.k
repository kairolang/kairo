/// --- The Kairo Project --------------------- Sysroot/Providers/Uefi.k --- ///
///
///   UefiProvider: the root of a `<arch>-unknown-uefi` target.
///
///   Headers are the bundle provider's: the firmware interface headers of
///   the recipe's input, copied per [bundle_layout]. There is no C library.
///
///   The builtins archive is built here and not by the runtimes tables:
///   those describe hosted targets, and firmware has neither their C
///   library nor their thread and unwind support. The recipe names the
///   compiler-rt sources that are plain arithmetic ([builtins] sources, and
///   sources_<cpu> for one CPU family); each is compiled freestanding for
///   the target's clang triple and archived as <out>/<builtins_name>.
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

import API::FS::LinkFS
import Sysroot::Names::SysNames
import Sysroot::Outcome::SysOutcome
import Sysroot::Provider::StageCtx
import Sysroot::Providers::Bundle::BundleProvider
import Sysroot::SysRun::SysRun
import Sysroot::SysUtil::SysUtil

pub class UefiProvider derives BundleProvider {
    pub fn UefiProvider(self) = default

    pub override fn id(self) -> string {
        return "uefi"
    }

    pub override fn builtins(self,
                             ctx:        *StageCtx,
                             const dst:  string,
                             @inout out: SysOutcome) -> bool {
        var rt = ctx->input_dir("runtimes")
        if rt.is_empty() {
            return out.refuse(
                "the share tree registers no runtimes source to build the builtins from",
                "",
            )
        }

        var src  = rt.copy() + "/" + ctx->recipe.str("builtins", "dir")
        var cpu  = SysNames::cpu_of(ctx->target.arch)
        var list = ctx->recipe.list("builtins", "sources")
        for *s in ctx->recipe.list("builtins", "sources_" + cpu) {
            list.push(s->copy())
        }

        var work = ctx->stage.copy() + "/obj"
        if !LinkFS::make_dirs(work) {
            return out.fail(f"cannot create {work}", "")
        }

        var objs = llvm::SmallVector<string, 8>()
        for *s in list {
            var obj  = f"{work}/{objs.size()}-{LinkFS::filename(*s)}.o"
            var argv = ctx->kcc(ctx->product("libc-headers"))
            for *f in ctx->recipe.list("builtins", "c_flags") {
                argv.push(f->copy())
            }

            argv.push("-I" + src)
            argv.push("-c")
            argv.push(src.copy() + "/" + *s)
            argv.push("-o")
            argv.push(obj.copy())
            var log = f"{ctx->log_dir}/builtins-{LinkFS::filename(*s)}.log"
            if SysRun::run(argv, log) != 0 {
                var text = ""
                LinkFS::read(log, &text)
                return out.fail(
                    f"{*s}: compile failed: {SysUtil::first_error(text)}",
                    f"log: {log}",
                )
            }

            objs.push_back(obj)
        }

        var bn = ctx->recipe.expand(
            ctx->recipe.str("", "builtins_name"),
            &ctx->target,
        )

        var ar = dst.copy() + "/" + bn
        if !LinkFS::write_archive(
            ar,
            Slice<const string>(objs.data(), objs.size()),
        ) {
            return out.fail(f"cannot write {ar}", "")
        }

        LinkFS::remove_tree(work)
        return true
    }
}
