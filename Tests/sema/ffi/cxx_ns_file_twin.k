// A file at lib/detail.k is the C++ namespace lib::detail. A plain `fn` there
// with the C++ signature of a function a header declares in lib::detail would
// be a second C++ declaration of it: a Kairo error at the name, with the
// qualified name as the fix-it, never a backend error. The C++ signature is
// the one the backend writes: `const it: Item` of a record is `const Item&`,
// a plain `it: Item` is `Item`. The qualified form defines the header's
// function; a different C++ signature is an overload.

// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d && { %kairo %S/inputs/cxx_ns_file_twin/bad/lib/detail.k -I %S/inputs/cxx_ns_file_twin/bad --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: cd %t.d && { %kairo %S/inputs/cxx_ns_file_twin/bad/lib/detail.k -I %S/inputs/cxx_ns_file_twin/bad -c -o %t.bad.o 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD
// RUN: cd %t.d && { %kairo %S/inputs/cxx_ns_file_twin/bad_noexcept/lib/detail.k -I %S/inputs/cxx_ns_file_twin/bad_noexcept --type-check-only 2>&1 || true; } | %FileCheck %s
// RUN: cd %t.d && { %kairo %S/inputs/cxx_ns_file_twin/bad_byvalue/lib/detail.k -I %S/inputs/cxx_ns_file_twin/bad_byvalue -c -o %t.bv.o 2>&1 || true; } > %t.bv.txt
// RUN: %FileCheck %s < %t.bv.txt
// RUN: %FileCheck %s --check-prefix=BUILD < %t.bv.txt

// CHECK: detail.k:3:8: error [R001E]: 'twice' has the signature of the C++ function 'lib::detail::twice' a header declares; a plain function cannot redeclare it, define it with its qualified name
// CHECK: fix-it:{{.*}}detail.k":{3:8-3:8}:"lib::detail::"

// BUILD-NOT: CL001E
// BUILD: error [R001E]
// BUILD-NOT: CL001E

// RUN: cd %t.d && %kairo %S/inputs/cxx_ns_file_twin/ok/lib/detail.k -I %S/inputs/cxx_ns_file_twin/ok -c -o %t.ok.o 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: cd %t.d && %kairo %S/inputs/cxx_ns_file_twin/ok_ffi/lib/detail.k -I %S/inputs/cxx_ns_file_twin/ok_ffi -c -o %t.ffi.o 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: cd %t.d && %kairo %S/inputs/cxx_ns_file_twin/ok_byvalue/lib/detail.k -I %S/inputs/cxx_ns_file_twin/ok_byvalue -c -o %t.okbv.o 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty

// OK-NOT: error
