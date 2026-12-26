/// --- The Kairo Project ------------------ Interop/Clang/HostInclude.k --- ///
///
///   P012W: a header clang found only in a host system directory where an
///   include root the user named was meant to supply it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///
///
///   The default Linux build searches the host's system include dirs after
///   every sysroot root (ClangBackendConfig::after_dirs, as -idirafter), so
///   a header no root provides still resolves. That is the floor working as
///   documented unless a root the user named (-I, --ffi-include,
///   --cxx-include; ClangBackendConfig::named_roots) is missing, or holds
///   the include's first path component but not the include: then the
///   host's copy, possibly of another version, stood in for the root's.
///
///   One check for both clang parses that read headers: a header set's
///   (HeaderSet::record_host_include, which knows the `ffi import` an
///   include was reached from) and a C/C++ input's (HostIncludeCallbacks,
///   installed by KairoIncludeHook for ClangJobs). Each records hits while
///   clang runs and reports them on the driver thread afterwards.
///

ffi "c++" import "Native/Types.hh"
ffi "c++" import "clang/Basic/FileEntry.h"
ffi "c++" import "clang/Basic/SourceManager.h"
ffi "c++" import "clang/Lex/PPCallbacks.h"
ffi "c++" import "clang/Lex/Token.h"
ffi "c++" import "llvm/Support/FileSystem.h"
ffi "c++" import "vector"
ffi "c++" import "string"

import Diagnostic::Code::DiagCode
import Diagnostic::Engine::DiagEngine
import Diagnostic::Registry::DiagID
import Location::SourceManager::SourceManager
import Location::SourceRange::SourceRange
import Support::FileIO::Path::Path

/// Where an `#include` line sits, for a report.
pub struct IncludeSite {
    /// The header whose line it is, "" when a header set's own buffer
    /// holds it (the import names the file itself).
    pub var header:    string
    pub var offset:    u32         = 0 ///< the file name's byte offset in `header`.
    pub var length:    u32         = 1
    pub var nested:    bool        = false ///< `header` is not the one the import names, but reached from it.
    pub var import_at: SourceRange ///< the `ffi import` string that reached it; invalid when unknown or none.
}

/// One `#include` that clang resolved through a host system directory
/// where an include root the user named was meant to supply it
/// (HostIncludeCheck::judge), reported as P012W.
pub struct HostHeaderHit {
    pub var spelled: string      ///< as written in the include: "llvm/ADT/StringRef.h".
    pub var dir:     string      ///< the host directory clang found it in.
    pub var missing: [string]    ///< named roots that are not directories.
    pub var holding: [string]    ///< named roots that hold the first path component.
    pub var site:    IncludeSite
}

/// The host dirs and named roots of one backend, and the hits recorded
/// against them. Written on the thread clang parses on, read by `report`
/// once that parse is done.
pub class HostIncludeCheck {
    pub var host_dirs:   [string]
    pub var named_roots: [string]
    pub var hits:        [HostHeaderHit]

    fn HostIncludeCheck(self) = default

    /// Both lists are set: the default Linux build, with a root named.
    pub fn active(self) -> bool {
        return !self.host_dirs.is_empty() && !self.named_roots.is_empty()
    }

    /// `root` names one of the host's system dirs.
    pub fn is_host_dir(self, const root: string) -> bool {
        var r = HostIncludeCheck::trim_slash(root.copy())
        for *d in self.host_dirs {
            if HostIncludeCheck::trim_slash(d->copy()) == r {
                return true
            }
        }

        return false
    }

    /// fills `hit` (spelled, dir, missing, holding; not the site) for
    /// the include `spelled` that clang found in `search_path`, written
    /// in the file `from`.
    ///
    /// ### Returns
    /// false when it is not reported: the header is not from a host dir,
    /// the include is written in a host header, or no named root is
    /// missing or claims the header's first directory. A header the host
    /// alone provides (zlib.h) is not reported whatever other roots are
    /// named.
    pub fn judge(self,
                 const spelled:     string,
                 const search_path: string,
                 const from:        string,
                 @inout hit:        HostHeaderHit) -> bool {
        if !self.active() {
            return false
        }

        var dir = HostIncludeCheck::trim_slash(search_path.copy())
        if !self.is_host_dir(dir) {
            return false
        }

        for *d in self.host_dirs {
            if from.starts_with(HostIncludeCheck::trim_slash(d->copy()) + "/") {
                return false
            }
        }

        hit.spelled = spelled.copy()
        // A named root that is itself a host dir is searched as one (clang
        // drops an -I that duplicates a system dir), and a root that holds
        // the whole path (a wrapper that #include_next's the host's copy)
        // supplied it: neither is a root that lacks the header. "." and
        // ".." are in every directory, so they claim nothing.
        var first  = HostIncludeCheck::first_component(spelled)
        var claims = first != "." && first != ".."
        for *r in self.named_roots {
            if self.is_host_dir(*r) {
                continue
            }

            if !llvm::sys::fs::is_directory(llvm::Twine(kairo::sref(*r))) {
                hit.missing.push(r->copy())
            } else if claims
                && !llvm::sys::fs::exists(
                    llvm::Twine(kairo::sref(r->copy() + "/" + spelled)),
                )
                && llvm::sys::fs::exists(
                    llvm::Twine(kairo::sref(r->copy() + "/" + first)),
                ) {
                hit.holding.push(r->copy())
            }
        }

        if hit.missing.is_empty() && hit.holding.is_empty() {
            return false
        }

        hit.dir = dir
        return true
    }

    /// records `hit` unless its include line already has one: a header
    /// with no guard, included twice, meets the same line twice.
    pub fn add(self, hit: HostHeaderHit) {
        for *k in self.hits {
            if k->site.header == hit.site.header
                && k->site.offset == hit.site.offset
                && k->spelled == hit.spelled {
                return
            }
        }

        self.hits.push(hit)
    }

    /// P012W for each hit, then the hits emptied. Driver thread.
    pub fn report(self, engine: *DiagEngine, sm: *SourceManager) {
        for *hit in self.hits {
            var imported = ""
            if hit->site.import_at.is_valid() {
                imported = HostIncludeCheck::_unquote(
                    sm->get_text(hit->site.import_at),
                )
            }

            var at = hit->site.import_at
            if !hit->site.header.is_empty() {
                at = HostIncludeCheck::site_range(sm, hit->site)
            }

            var b = engine->report(
                DiagCode(DiagID::P012W),
                at.start,
                f"'{hit->spelled}' was found only in the host's system directory '{hit->dir}', not in an include root",
            )

            if at.is_valid() {
                b.first(at)
            }

            if !hit->site.header.is_empty() && hit->site.import_at.is_valid() {
                var msg = f"'{imported}' is imported here"
                if hit->site.nested {
                    msg = f"'{imported}' is imported here, and its includes reach '{Path::filename_of(hit->site.header)}'"
                }

                b.note(hit->site.import_at.start, msg)
            }

            var first = HostIncludeCheck::first_component(hit->spelled)
            for *r in hit->missing {
                b.note(f"the include root '{(*r)}' does not exist")
            }

            for *r in hit->holding {
                b.note(
                    f"the include root '{(*r)}' has '{first}' but not '{hit->spelled}'",
                )
            }

            var roots = ""
            for *r in self.named_roots {
                if !roots.is_empty() {
                    roots += ", "
                }

                roots += r->copy()
            }

            b.note(
                DiagCode(DiagID::P012N),
                f"searched the include roots {roots} and the sysroot before the host's system directories, which come last in the default Linux build; pass the root that holds this header, or build with --target or --sysroot, which never search the host",
            )

            b.emit()
        }

        self.hits.clear()
    }

    /// the include line `site` names, in the Kairo SourceManager;
    /// invalid when its header cannot be loaded.
    pub static fn site_range(sm: *SourceManager, const site: IncludeSite) -> SourceRange {
        var none: u32 = u32::MAX
        var kf        = sm->load_file(Path(site.header))
        if kf == none {
            return SourceRange::invalid()
        }

        // load_file builds the line index on the pool: a diagnostic
        // rendered before it is done reads line 0, column 0.
        sm->wait_for_line_index(kf)
        return sm->get_range(kf, site.offset as usize, site.length as usize)
    }

    /// the name of the file `loc` is in, "" for a buffer.
    pub static fn file_of(csm: unsafe *clang::SourceManager, loc: clang::SourceLocation) -> string {
        var fe = csm->getFileEntryRefForID(csm->getFileID(loc))
        if !fe.has_value() {
            return ""
        }

        var n = fe->getName()
        return string(
            unsafe ((n.data() as unsafe *const u8) as *const u8),
            n.size(),
        )
    }

    pub static fn trim_slash(s: string) -> string {
        if s.size() > 1 && s.ends_with("/") {
            return s[0..s.size() - 1].copy()
        }

        return s
    }

    /// "llvm" for "llvm/ADT/StringRef.h"; a name with no directory is
    /// its own first component.
    pub static fn first_component(const s: string) -> string {
        for var i: usize = 0; i < s.size(); ++i {
            if s.data()[i] == ('/' as u8) {
                return s[0..i].copy()
            }
        }

        return s.copy()
    }

    /// `"x.h"` or `<x.h>` as x.h.
    priv static fn _unquote(const lit: string) -> string {
        var s = lit.copy()
        if s.size() >= 2
            && s.data()[0] == ('\x22' as u8)
            && s.data()[s.size() - 1] == ('\x22' as u8) {
            s = s[1..s.size() - 1].copy()
        }

        if s.size() >= 2 && s.data()[0] == ('<' as u8) && s.data()[s.size() - 1] == ('>' as u8) {
            s = s[1..s.size() - 1].copy()
        }

        return s
    }
}

/// The name of the buffers the `#include "x.k"` hook enters in a C++ TU
/// (KairoIncludeHook).
pub fn kairo_include_buffer() -> llvm::StringRef {
    return kairo::sref(r"<kairo-include>")
}

/// Records P012W hits for a C/C++ input's parse (ClangJobs): the include
/// line's own file and span are its site, as no `ffi import` reached it.
pub class HostIncludeCallbacks derives clang::PPCallbacks {
    pub var check: *HostIncludeCheck?           = null
    pub var csm:   unsafe *clang::SourceManager = &null

    override fn InclusionDirective(self,
                                   hash_loc:          clang::SourceLocation,
                                   const include_tok: clang::Token,
                                   file_name:         llvm::StringRef,
                                   is_angled:         bool,
                                   filename_range:    clang::CharSourceRange,
                                   file:              clang::OptionalFileEntryRef,
                                   search_path:       llvm::StringRef,
                                   relative_path:     llvm::StringRef,
                                   suggested_module:  unsafe *const clang::Module,
                                   module_imported:   bool,
                                   file_type:         clang::SrcMgr::CharacteristicKind) {
        if !file.has_value() {
            return
        }

        // The headers of an included .k file, entered again for the host:
        // the file's header set judged each at its `ffi import`.
        if self.csm->getBufferName(hash_loc) == kairo_include_buffer() {
            return
        }

        var from = HostIncludeCheck::file_of(self.csm, hash_loc)
        var hit  = HostHeaderHit{}
        var ok = unwrap!(self.check)->judge(
            string(
                unsafe ((file_name.data() as unsafe *const u8) as *const u8),
                file_name.size(),
            ),
            string(
                unsafe ((search_path.data() as unsafe *const u8) as *const u8),
                search_path.size(),
            ),
            from,
            &hit,
        )

        if !ok {
            return
        }

        hit.site.import_at = SourceRange::invalid()
        hit.site.header    = from
        var b = self.csm->getDecomposedExpansionLoc(filename_range.getBegin())
        var e = self.csm->getDecomposedExpansionLoc(filename_range.getEnd())
        hit.site.offset = b.second
        if e.first == b.first && e.second > b.second {
            hit.site.length = e.second - b.second
        }

        unwrap!(self.check)->add(hit)
    }
}
