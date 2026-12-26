/* --- The Kairo Project ----------------------- Compiler/Native/Win32.hh --- */
/*
 *   The compiler's Win32 calls, as plain-typed functions.
 *
 *   No header a Kairo module imports may include <windows.h>: ffi puts every
 *   name a header brings into the importing module's lookup, and Win32's (a
 *   winnt.h enumerator `TokenSource` against the Preprocessor's class, the
 *   GENERIC_READ family of macros ffi cannot name) broke the Windows build of
 *   the compiler. <windows.h> lives in Win32.cpp alone, which build.py compiles
 *   into every binary; off Windows it compiles to nothing, and nothing calls
 *   these there (every call sits under `_WIN32` / `defined!(_WIN32)`).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#pragma once

#include <cstddef>

namespace kairo::win32 {

/// Reads the file at UTF-8 path \p path (\p len bytes, not NUL-terminated) into
/// private memory, followed by one zero byte, and closes it: no handle or view
/// of the file outlives the call, so the file can be rewritten, replaced or
/// deleted while the bytes are in use. On success *data / *size are the bytes
/// and their count; an empty file succeeds with *size 0 and *data a static,
/// non-null empty buffer that free_file must not be given. false when the file
/// cannot be opened, sized or read.
bool read_file(const char *path, size_t len, unsigned char **data, size_t *size);

/// Frees the bytes read_file returned.
void free_file(void *data);

/// The file id, size, times and kind (FileSystem.hh's StatKey, field by field)
/// of the file or directory at UTF-8 path \p path, links followed. The outputs
/// are left as they are when it cannot be opened.
void file_facts(const char *path, size_t len, unsigned long long *dev, unsigned long long *ino,
                unsigned long long *size, unsigned long long *mtime, unsigned long long *ctime,
                unsigned *kind);

/// Whether the directory \p path is a junction or a symbolic link.
bool is_dir_link(const char *path, size_t len);

/// Whether \p path is on an NTFS or ReFS volume of this machine: the file
/// systems that keep a change time no tool sets back.
bool on_local_fs(const char *path, size_t len);

/// Puts the file \p from in the place of the file \p to, which keeps its access
/// list, attributes and streams (ReplaceFileW). 0, or the system's error.
unsigned long replace_file(const char *from, size_t from_len, const char *to, size_t to_len);

/// Console input and output code pages to UTF-8 (Locale.hh's init).
void console_utf8();

/// stdin, stdout and stderr to binary mode. The CRT opens them in text mode,
/// which writes every \n as \r\n and reads \r\n as \n: a dump then differs
/// from the same dump on other hosts, and a byte-counted frame (kals's LSP
/// Content-Length) no longer matches its body. Before the first byte moves.
void stdio_binary();

/// Starts a detached thread running fn(arg) with a \p stack_bytes stack
/// reservation (Thread.hh's pool workers). false when the thread cannot be
/// created; \p fn is then never called.
bool spawn_thread(void (*fn)(void *), void *arg, size_t stack_bytes);

/// Runs fn(arg) on a new thread with a \p stack_bytes stack reservation and
/// returns when it has finished (Thread.hh's execute_on_big_stack). false when
/// the thread cannot be created; \p fn is then never called.
bool run_on_thread(void (*fn)(void *), void *arg, size_t stack_bytes);

/// Turns on ANSI escape processing for stderr's console and reports its width
/// in *cols. false when stderr is not a console that takes it (the progress
/// line then stays off).
bool enable_vt_stderr(int *cols);

}  // namespace kairo::win32
