/// --- The Kairo Project ----------------------------- Sysroot/Provider.k --- ///
///
///   SysrootProvider (SysRoot.md section 5): the C library half of a
///   sysroot. A provider puts the libc headers in place (stage
///   libc-headers, 4.4) and the libc libraries and crt objects (stage
///   libc-libs, 4.6). It never runs CMake: builtins (4.5) and runtimes
///   (4.7) are generic stages that read the recipe.
///
///   One file per provider under Providers/; ProviderSet.k maps an id to
///   one. The generator owns the stage dirs: a provider writes only under
///   the `dst` it is given and logs under ctx->log_dir.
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

import API::Text::LinkText
import Sysroot::KccArgv::KccArgv
import Sysroot::Names::SysTarget
import Sysroot::Outcome::SysOutcome
import Sysroot::Share::{
    SysQuirk,
    SysRecipe,
}
import Sysroot::SysRun::SysRun
import Sysroot::SysUtil::SysUtil

/// What a stage hands a provider.
pub class StageCtx {
    pub var target:      SysTarget
    pub var recipe:      SysRecipe
    pub var quirks:      [SysQuirk]     ///< the quirks that matched the target
    pub var share:       string         ///< the share tree root
    pub var inputs:      [string]       ///< the recipe's input dirs, absolute, verified
    pub var input_names: [string]       ///< the same, as registry.toml names them
    pub var input:       string         ///< --input DIR (user provider), "" otherwise
    pub var stage:       string         ///< the stage dir being written (<dir>.tmp)
    pub var log_dir:     string
    pub var tools:       string         ///< the dir kcc and kld were found in
    pub var ar:          string         ///< llvm-ar (beside them or on PATH)
    pub var jobs:        usize      = 0 ///< compiles in flight, 0 = SysRun::jobs()
    /// The stages that ran before this one: names and their committed dirs,
    /// each holding its product under out/.
    pub var done_names: [string]
    pub var done_dirs:  [string]

    /// The product dir (out/) of the earlier stage `name`; "" if it has not run.
    pub fn product(self, const name: string) -> string {
        for var i: usize = 0; i < self.done_names.size(); ++i {
            if self.done_names[i] == name {
                return self.done_dirs[i].copy() + "/out"
            }
        }

        return ""
    }

    /// The verified input dir registry.toml names `rel` ("runtimes",
    /// "runtimes-recipe"); "" when plan() did not verify one.
    pub fn input_dir(self, const rel: string) -> string {
        for var i: usize = 0; i < self.input_names.size() && i < self.inputs.size(); ++i {
            if self.input_names[i] == rel {
                return self.inputs[i].copy()
            }
        }

        return ""
    }

    /// The verified input dir `path` lies in (the longest that holds it);
    /// "" when it lies in none.
    pub fn input_root(self, const path: string) -> string {
        var best = ""
        for d in self.inputs {
            if (path == d || LinkText::starts_with(path.copy(), d.copy() + "/"))
                && d.size() > best.size() {
                best = d.copy()
            }
        }

        return best
    }

    /// Copies the share dir `from` into `to` as a root must hold it: the
    /// files, then the links and case-colliding names its input records
    /// (SysRun::materialise). Every provider copies input subdirs this way.
    pub fn materialise(self, const from: string, const to: string, @inout out: SysOutcome) -> bool {
        var err = ""
        if !SysRun::materialise(self.input_root(from), from, to, &err) {
            return out.fail(err, "")
        }

        return true
    }

    /// The absolute share path of the recipe template `tmpl` (a [libc]
    /// value such as "glibc/{libc_version}/{arch}/crt"), expanded.
    pub fn share_path(self, const tmpl: string) -> string {
        return self.share.copy() + "/" + self.recipe.expand(tmpl, &self.target)
    }

    /// The toolchain binary `name` (kcc, kld) beside the others.
    pub fn tool(self, const name: string) -> string {
        var exe = self.tools.copy() + "/" + name
        eval if defined!(_WIN32) {
            exe = exe + ".exe"
        }

        return exe
    }

    /// kcc, as every stage spawns it (KccArgv::push_target).
    pub fn kcc(self, const sysroot: string) -> [string] {
        var a: [string]
        a.push(self.tool("kcc"))
        KccArgv::push_target(&a, self.target.clang_triple, sysroot)
        return a
    }
}

pub class SysrootProvider {
    pub fn SysrootProvider(self) = default

    pub @move fn SysrootProvider(self, other: Self) = default

    virtual fn op finally(self) { }

    /// "musl" | "glibc" | "mingw" | "wasi" | "uefi" | "bundle" | "user"
    pub virtual fn id(self) -> string {
        return ""
    }

    /// Whether this provider can build `t` from `r`. The default is the
    /// recipe's arch list; a provider with more to check (an --input, the
    /// host) refines it. False sets `out` to the refusal.
    pub virtual fn supports(self, t: *SysTarget, r: *SysRecipe, @inout out: SysOutcome) -> bool {
        if !r->arches.is_empty() && !SysUtil::contains(r->arches, t->arch) {
            return out.refuse(f"{t->family} has no port for {t->arch}", "")
        }

        return true
    }

    /// Stage libc-headers: the C library's headers into `dst`.
    pub virtual fn headers(self,
                           ctx:        *StageCtx,
                           const dst:  string,
                           @inout out: SysOutcome) -> bool {
        return out.refuse(
            f"the {self.id()} provider cannot build headers yet",
            "",
        )
    }

    /// Stage libc-libs: libc, crt objects and import libraries into `dst`.
    pub virtual fn libs(self, ctx: *StageCtx, const dst: string, @inout out: SysOutcome) -> bool {
        return out.refuse(
            f"the {self.id()} provider cannot build libraries yet",
            "",
        )
    }

    /// Stage builtins, for a recipe whose [builtins] source is "provider":
    /// the builtins archive at <dst>/<builtins_name>. Every other recipe's
    /// comes from the runtimes tables.
    pub virtual fn builtins(self,
                            ctx:        *StageCtx,
                            const dst:  string,
                            @inout out: SysOutcome) -> bool {
        return out.refuse(
            f"the {self.id()} provider builds no builtins of its own",
            "",
        )
    }

    /// Anything besides the recipe, inputs and quirks that changes this
    /// provider's output, so it must enter the stage keys.
    pub virtual fn key_extra(self, t: *SysTarget) -> [string] {
        return []
    }
}
