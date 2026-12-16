// A specialization of an imported generic function does not hide the function
// from its own file: a call there names the primary, inferred or written, and
// the specialization's body runs for its arguments.

// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S/inputs/fn_spec_importer && %kairo wildcard.k -o %t.d/wildcard
// RUN: %t.d/wildcard
// RUN: cd %S/inputs/fn_spec_importer && %kairo named.k -o %t.d/named
// RUN: %t.d/named
