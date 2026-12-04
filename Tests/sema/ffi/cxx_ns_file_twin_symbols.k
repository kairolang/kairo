// The accepted shapes of cxx_ns_file_twin.k, by the symbols they define: the
// qualified definition is the header's lib::detail::twice(const Item&), a
// plain by-value fn beside it is its own twice(Item), and a plain `const`
// record parameter against a header's by-value twice(Item) is twice(const
// Item&), its own overload.

// REQUIRES: llvm-nm
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d && %kairo %S/inputs/cxx_ns_file_twin/ok/lib/detail.k -I %S/inputs/cxx_ns_file_twin/ok -c -o %t.ok.o
// RUN: %nm -C %t.ok.o | %FileCheck %s --check-prefix=OK
// RUN: cd %t.d && %kairo %S/inputs/cxx_ns_file_twin/ok_byvalue/lib/detail.k -I %S/inputs/cxx_ns_file_twin/ok_byvalue -c -o %t.okbv.o
// RUN: %nm -C %t.okbv.o | %FileCheck %s --check-prefix=BYVALUE

// OK-DAG: T lib::detail::twice(lib::Item)
// OK-DAG: T lib::detail::twice(lib::Item const&)

// BYVALUE-NOT: twice(lib::Item){{$}}
// BYVALUE: T lib::detail::twice(lib::Item const&)
// BYVALUE-NOT: twice(lib::Item){{$}}
