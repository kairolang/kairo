/// --- The Kairo Project ------------------------------- Lib/sys/dl.k --- ///
///
///   sys::dl: loading a shared library and finding a symbol in it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::os_str::*

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
}

/// A loaded library. Moves, never copies; dropping it unloads the library
/// and ignores what the OS says. The program's own image is never unloaded.
///
/// Join every thread that has used a Kairo library before you unload it: a
/// thread that ends while the library is being unloaded can crash the program.
pub class Library {
    priv var _raw:   usize = 0
    priv var _owned: bool  = false

    priv fn Library(self, raw: usize, owned: bool) {
        self._raw   = raw
        self._owned = owned
    }

    /// Takes the library from `other`, which no longer owns it.
    @move
    pub fn Library(self, other: Self) {
        self._raw    = other._raw
        self._owned  = other._owned
        other._raw   = 0
        other._owned = false
    }

    /// Unloads the library, unless it is the program's own image.
    pub fn op finally(self) {
        if self._owned {
            unload(self._raw)
        }
    }

    /// Loads the library at `path`. A name with no directory in it is
    /// searched for where the OS searches (which differs by OS, and on
    /// Windows leaves the current directory out); its failure is an
    /// `IoError` of kind `Other`, since no one file is at fault.
    pub static fn open(path: OsStr) panic(FsError!) -> Library {
        return Library(load(path), true)
    }

    /// The running program itself, for finding the symbols it exports.
    pub static fn this_program() -> Library {
        return Library(program(), false)
    }

    /// The address of `name` in the library, or null when the library has
    /// no such symbol. `name` is the bytes the linker knows, unchanged on
    /// every OS. A symbol whose own value is null reads as absent. Turning
    /// the address into a pointer or a function is the caller's unsafe step.
    pub fn symbol(const self, name: OsStr) -> usize? {
        return find(self._raw, name)
    }

    /// Gives the library's handle up without unloading.
    prot static fn release(@move lib: Library) -> usize {
        const r     = lib._raw
        const owned = lib._owned
        lib._raw   = 0
        lib._owned = false
        if !owned {
            return 0
        }

        return r
    }
}

/// Unloads `lib` and reports a failure the destructor would ignore. The
/// OS may keep a library it still needs mapped.
pub fn close(@move lib: Library) panic(FsError!) {
    const raw = Library::release(lib)
    if raw != 0 && !unload(raw) {
        panic IoError { kind: ErrorKind::Other, code: 0 }
    }
}

//@ posix:   hand
//@ windows: LoadLibraryExW(path, null, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS) => unsafe (r as usize)
priv fn load(path: OsStr) panic(FsError!) -> usize

//@ posix:   dlopen(null, RTLD_NOW) => unsafe (r as usize)
//@ windows: GetModuleHandleW(null) => unsafe (r as usize)
//@ on any => crash
priv fn program() -> usize

//@ posix:   dlsym(unsafe (lib as unsafe *void), name) => unsafe (r as usize)
//@ windows: GetProcAddress(unsafe (lib as HMODULE), name) => unsafe (r as usize)
priv fn find(lib: usize, name: OsStr) -> usize?

//@ posix:   dlclose(unsafe (lib as unsafe *void)) => true
//@ windows: FreeLibrary(unsafe (lib as HMODULE)) => true
//@ on any => false
priv fn unload(lib: usize) -> bool

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    // dlopen sets no errno. A name with a '/' in it is one file, so asking
    // about that file gives its own NotFound or PermissionDenied; anything
    // else (a searched name, a file that does not load) is kind Other.
    priv fn load_posix(path: OsStr) panic(FsError!) -> usize {
        var name = CPath(path)
        if name.invalid() {
            cold::fail_fs(cold::invalid_input())
        }

        const unsafe *p = unsafe name.c_ptr()
        const unsafe *lib = unsafe posix_libc::dlopen(
            p,
            posix_misc::RTLD_NOW | posix_misc::RTLD_LOCAL,
        )

        if lib != &null {
            return unsafe (lib as usize)
        }

        var   is_path = false
        const b       = path.bytes()
        for var i: usize = 0; i < b.size(); ++i {
            if b[i] == 0x2F {
                is_path = true
            }
        }

        if is_path
            && unsafe posix_libc::faccessat(
                posix_fcntl::AT_FDCWD,
                p,
                posix_misc::R_OK,
                0,
            ) == -1 {
            cold::fs_errno()
        }

        panic IoError { kind: ErrorKind::Other, code: 0 }
    }
}
