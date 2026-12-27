/// --- The Kairo Project ------------- Interop/Clang/KairoIncludeScan.k --- ///
///
///   Finds the .k files a C/C++ input will `#include`, before compiling.
///
///   A .k reached only through an include is a Kairo file of the build all the
///   same. Its interface is emitted from its analysed tree, and its object
///   joins the link, so the driver adds it to the build's inputs ahead of the
///   Kairo TUs (CompilerGraph::_discover_includes). See KairoInclude.k.
///
///   This is clang's dependency-directives scanner, no preprocessor: comments,
///   line splices and string literals are handled, macros and conditions are
///   not. So it over-approximates: a .k behind `#if 0` is built and linked
///   anyway, and an include spelled through a macro is missed (the include
///   then fails with "not part of this build"). Quoted includes of
///   other headers are followed, so a .k a project header includes is found
///   too. An angled .k (`#include <geo.k>`, a library found through -I) is
///   found as well; other angled headers are system headers and are not
///   followed. A module of Kairo's library (`#include "sys/time.k"`) is found
///   in the runtime root, which clang searches last.
///
///   Resolution is the host's, minus what a scan cannot know: for a quoted name
///   the including file's directory, then -iquote, then -I; for an angled one
///   -I only; the runtime root after both. No framework or header-map lookup.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "clang/Lex/DependencyDirectivesScanner.h"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "llvm/ADT/SmallVector.h"
ffi "c++" import "llvm/Support/MemoryBuffer.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import Support::FileIO::Path::Path

/// Every `#include "*.k"` reachable from the files scan() is given,
/// through their quoted includes. One per build: a header two inputs
/// share is scanned once.
pub class KairoIncludeScan {
    /// The .k files found, absolute, in first-seen order, each once.
    pub var found: [string]
    /// Every file scanned, absolute: the include graph may have cycles
    /// (`#pragma once` headers including each other).
    priv var _seen: [string]
    /// The quoted search directories after the includer's own, and the angled
    /// ones (CompilerInstance::_quote_dirs, _angle_dirs)
    priv var _dirs:  [string]
    priv var _angle: [string]

    pub fn KairoIncludeScan(self, dirs: [string], angle: [string]) {
        self._dirs  = dirs.copy()
        self._angle = angle.copy()
    }

    /// scans `path` and every quoted header it reaches.
    pub fn scan(self, const path: string) {
        var abs = Path::absolute_if_exists(path.copy())
        for var i: usize = 0; i < self._seen.size(); ++i {
            if self._seen[i] == abs {
                return
            }
        }

        self._seen.push(abs.copy())

        // Read, not mapped, as clang's own reads are (Native/UnmappedFS.hh):
        // IsText false, RequiresNullTerminator true, IsVolatile true.
        var r = llvm::MemoryBuffer::getFile(
            llvm::Twine(kairo::sref(abs)),
            false,
            true,
            true,
        )

        if r.getError().value() != 0 {
            return
        }

        var text = r.get()->getBuffer()
        var toks: llvm::SmallVector<clang::dependency_directives_scan::Token, 64>
        var dirs: llvm::SmallVector<clang::dependency_directives_scan::Directive, 32>
        // True on a scan error (an unterminated directive): clang reports it
        // when it compiles the file, so this only stops looking.
        if clang::scanSourceForDependencyDirectives(text, &toks, &dirs) {
            return
        }

        var here = Path::parent_of(abs)
        for var i: usize = 0; i < dirs.size(); ++i {
            var k = dirs[i].Kind
            var is_inc = k == clang::dependency_directives_scan::pp_include
                || k == clang::dependency_directives_scan::pp_import
                || k == clang::dependency_directives_scan::pp_include_next
            if !is_inc {
                continue
            }

            var angled = false
            var name   = self._include_name(text, &dirs[i], &angled)
            if name.is_empty() {
                continue
            }

            // An angled header that is not Kairo is a system header: not
            // followed, as the scan does not look into the sysroot.
            if angled && Path::extension_of(name) != ".k" {
                continue
            }

            var hit = if (angled) => (self._resolve_in("", name, self._angle))
                      else => self._resolve_in(here, name, self._dirs)
            if hit.is_empty() {
                continue
            }

            if Path::extension_of(hit) == ".k" {
                var dup = false
                for var j: usize = 0; j < self.found.size(); ++j {
                    if self.found[j] == hit {
                        dup = true
                        break
                    }
                }

                if !dup {
                    self.found.push(hit)
                }

                continue
            }

            self.scan(hit)
        }
    }

    /// The file a directive names, between quotes or angles (`angled`
    /// says which), or "" for a macro-spelled one.
    priv fn _include_name(self,
                          text:   llvm::StringRef,
                          d:      *clang::dependency_directives_scan::Directive,
                          angled: *bool) -> string {
        for var t: usize = 0; t < d->Tokens.size(); ++t {
            var tk = d->Tokens[t]
            if tk.Kind != clang::tok::header_name {
                continue
            }

            if tk.Length < 2 {
                return ""
            }

            var spelled = text.substr(tk.Offset as usize, (tk.Length as usize))
            if (spelled.front() as u8) != ('\x22' as u8) && (spelled.front() as u8) != ('<' as u8) {
                return ""
            }

            *angled = (spelled.front() as u8) == ('<' as u8)
            return string(
                unsafe (((spelled.data() as unsafe *const u8) + 1) as *const u8),
                spelled.size() - 2,
            )
        }

        return ""
    }

    /// `here` (when not ""), then `dirs`; "" when none holds `name`. An
    /// absolute name is itself or nothing.
    priv fn _resolve_in(self,
                        const here: string,
                        const name: string,
                        const dirs: [string]) -> string {
        if !here.is_empty() {
            var first = Path::absolute_if_exists(
                Path::join_str(here, name.copy()),
            )

            if Path::exists_at(first) {
                return first
            }
        }

        for var i: usize = 0; i < dirs.size(); ++i {
            var cand = Path::absolute_if_exists(
                Path::join_str((dirs)[i], name.copy()),
            )

            if Path::exists_at(cand) {
                return cand
            }
        }

        return ""
    }
}
