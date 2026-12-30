// A C++ object that includes a header --emit-headers wrote holds the header's
// inline code and its types' layouts, so it has the Kairo ABI number of the
// compiler that wrote the header, and says whether that run had an oom handler:
// the header's text has settled it. Headers of like runs leave one record in an
// object between them, headers of two that differ leave both. kld compares them.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, clang, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/new
// RUN: cd %S/inputs/header_abi && %kairo left.k right.k --type-check-only --emit-headers=%t.d/h
// RUN: cd %S/inputs/header_abi && %kairo left.k right.k -D__KAIRO_OOM_HANDLER_SET__ --type-check-only --emit-headers=%t.d/set
// RUN: %FileCheck %s --check-prefix=TEXT --input-file=%t.d/h/left.hh
// TEXT:      #ifndef __KAIRO_ABI_HEADER_[[ID:[0-9]+_16]]
// TEXT-NEXT: #define __KAIRO_ABI_HEADER_[[ID]]
// TEXT-NEXT: #if defined(__APPLE__)
// TEXT-NEXT: "__DATA,__kairo_abi"{{.*}} __kairo_abi_header_[[ID]][
// TEXT:      #else
// TEXT-NEXT: "__kairo_abi"{{.*}} __kairo_abi_header_[[ID]][
// TEXT:      #endif
// TEXT-NEXT: #endif

// A header of another compiler has another number, in the macro's name too.
// RUN: sed -E 's/0x49, *3, *[0-9]+,/0x49, 3, 255,/; s/_(HEADER|header)_[0-9]+_/_\1_255_/g' %t.d/h/right.hh > %t.d/new/right.hh

// RUN: printf 'int main() { return left::left(1) + right::right(1); }\n' > %t.d/main.inc
// RUN: printf '#include "h/left.hh"\n#include "h/right.hh"\n#include "main.inc"\n' > %t.d/one.cc
// RUN: printf '#include "h/left.hh"\n#include "set/right.hh"\n#include "main.inc"\n' > %t.d/two.cc
// RUN: printf '#include "h/left.hh"\n#include "new/right.hh"\n#include "main.inc"\n' > %t.d/bad.cc
// RUN: printf '#include "new/right.hh"\nint f() { return right::right(1); }\n' > %t.d/other.cc
// RUN: %kcc -std=c++23 -c %t.d/one.cc -o %t.d/one.o
// RUN: %kcc -std=c++23 -c %t.d/two.cc -o %t.d/two.o
// RUN: %kcc -std=c++23 -c %t.d/bad.cc -o %t.d/bad.o
// RUN: %kcc -std=c++23 -c %t.d/other.cc -o %t.d/other.o
// RUN: python3 %S/../driver/inputs/abi_records.py %t.d/one.o %t.d/two.o %t.d/bad.o %t.d/other.o | %FileCheck %s --check-prefix=RECORDS
// RECORDS:      one.o: allocator records 0, number records 1 {{\[}}[[N:[1-9][0-9]*]]{{\]}}, facts [16],
// RECORDS-NEXT: two.o: allocator records 0, number records 2 {{\[}}[[N]] [[N]]{{\]}}, facts [16 24],
// RECORDS-NEXT: bad.o: allocator records 0, number records 2 {{\[}}[[N]] 255{{\]}}, facts [16 16],
// RECORDS-NEXT: other.o: allocator records 0, number records 1 [255], facts [16],

// RUN: %kcc -c %S/inputs/header_abi/left.k -o %t.d/left.o
// RUN: %kcc -c %S/inputs/header_abi/right.k -o %t.d/right.o
// RUN: %kcc %t.d/one.o %t.d/left.o %t.d/right.o -o %t.d/one
// RUN: %t.d/one; test $? -eq 5
// RUN: %kcc %t.d/two.o %t.d/left.o %t.d/right.o -o %t.d/two
// RUN: %t.d/two; test $? -eq 5

// RUN: { %kcc %t.d/bad.o %t.d/left.o %t.d/right.o -o %t.d/bad 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: error [L008E]: {{[^ ]*}}bad.o holds objects built for Kairo ABI {{[0-9]+}} and for Kairo ABI 255; rebuild them with one compiler
// RUN: { %kcc %t.d/one.o %t.d/other.o %t.d/left.o %t.d/right.o -o %t.d/bad 2>&1 || true; } | %FileCheck %s --check-prefix=OTHER
// OTHER: error [L008E]: {{[^ ]*}}one.o was built for Kairo ABI {{[0-9]+}}, but [[B:[^ ]*other\.o]] for Kairo ABI 255; rebuild {{[^ ]*}}one.o with the compiler that built [[B]]
// RUN: test ! -e %t.d/bad

// The record does not make the object Kairo code: a C++ program with nothing
// else of Kairo's does not take the Kairo library.
// RUN: printf '#include "h/left.hh"\nint main() { return 0; }\n' > %t.d/alone.cc
// RUN: %kcc -std=c++23 -c %t.d/alone.cc -o %t.d/alone.o
// RUN: %kcc -### %t.d/alone.o -o %t.d/alone 2>&1 | %FileCheck %s --check-prefix=ALONE --implicit-check-not='<kairo-library>'
// ALONE: alone.o

// A handler in the program settles the headers of its run as the macro does.
// The C++ file has a generic body that allocates.
// RUN: cd %S/inputs/header_abi && %kairo cell.k --type-check-only --emit-headers=%t.d/without
// RUN: cd %S/inputs/header_abi && %kairo oom.k --type-check-only --emit-headers=%t.d/with
// RUN: printf '#include "cell.hh"\nextern "C" int host() { return cell::boxed<int>(4); }\n' > %t.d/host.cc
// RUN: %kcc -std=c++23 -I %t.d/without -c %t.d/host.cc -o %t.d/without.o
// RUN: %kcc -std=c++23 -I %t.d/with -c %t.d/host.cc -o %t.d/with.o
// RUN: python3 %S/../driver/inputs/abi_records.py %t.d/without.o %t.d/with.o | %FileCheck %s --check-prefix=OOM
// OOM:      without.o: allocator records 0, number records 1 [{{[0-9]+}}], facts [16],
// OOM-NEXT: with.o: allocator records 0, number records 1 [{{[0-9]+}}], facts [24],
// RUN: %kairo %S/inputs/header_abi/oom.k %t.d/with.o -o %t.d/oom --cache-dir %t.d/c
// RUN: %t.d/oom; test $? -eq 9

// The target of the C++ compile decides the section: a header written for one
// object format leaves its record in an object of another.
// RUN: printf '#include "h/left.hh"\n' > %t.d/cross.cc
// RUN: %clangxx --target=arm64-apple-macosx11.0 -std=c++23 -c %t.d/cross.cc -o %t.d/macho.o
// RUN: %clangxx --target=x86_64-pc-windows-msvc -std=c++23 -c %t.d/cross.cc -o %t.d/coff.o
// RUN: %clangxx --target=aarch64-unknown-none-elf -std=c++23 -c %t.d/cross.cc -o %t.d/elf.o
// RUN: python3 %S/../driver/inputs/abi_records.py %t.d/macho.o %t.d/coff.o %t.d/elf.o | %FileCheck %s --check-prefix=CROSS
// CROSS:      macho.o: allocator records 0, number records 1 [{{[0-9]+}}], facts [16],
// CROSS-NEXT: coff.o: allocator records 0, number records 1 [{{[0-9]+}}], facts [16],
// CROSS-NEXT: elf.o: allocator records 0, number records 1 [{{[0-9]+}}], facts [16],

// The language server's headers are read and never compiled to an object.
// RUN: cd %S/inputs/header_abi && %kairo left.k --type-check-only --emit-headers=%t.d/lines --emit-headers-line-directives
// RUN: %FileCheck %s --check-prefix=LINES --input-file=%t.d/lines/left.hh --implicit-check-not=KAIRO_ABI_HEADER
// LINES: left(signed int x)
