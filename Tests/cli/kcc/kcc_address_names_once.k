// The name a generic body's f-string hole prints for a type without a text
// (`Plain @ 0x...`) reaches C++ as a declaration keyed on the type. One C++
// translation unit has each once, however many instances and modules in it
// print the type: clang compares a repeated function with everything declared
// under its name, and the interface PCH holds the instances of a whole build.

// --- lit wiring ---
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d

// Two modules in one stream of tokens, which can carry no include guard.
// RUN: cd %S/inputs/address_names && %kcc -std=c++23 -E host.cc -o %t.d/host.ii
// RUN: %FileCheck %s --check-prefix=PLAIN --input-file=%t.d/host.ii
// RUN: %FileCheck %s --check-prefix=BOX --input-file=%t.d/host.ii
// RUN: %FileCheck %s --check-prefix=TAG --input-file=%t.d/host.ii
// PLAIN-COUNT-1: __kairo_fmt_name ( __kairo_fmt_tag < :: left :: Plain > *
// PLAIN-NOT:     __kairo_fmt_name ( __kairo_fmt_tag < :: left :: Plain > *
// BOX-COUNT-1:   __kairo_fmt_name ( __kairo_fmt_tag < :: left :: Box < :: left :: Plain > > *
// BOX-NOT:       __kairo_fmt_name ( __kairo_fmt_tag < :: left :: Box < :: left :: Plain > > *
// TAG-COUNT-1:   struct __kairo_fmt_tag ;
// TAG-NOT:       struct __kairo_fmt_tag ;

// Each header has its own, guarded: a C++ file may include one or both.
// RUN: cd %S/inputs/address_names && %kairo right.k --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR --input-file=%t.d/h/left.hh
// RUN: %FileCheck %s --check-prefix=HDR --input-file=%t.d/h/right.hh
// HDR:       #ifndef [[T:__KAIRO_FN_[0-9a-f]+]]
// HDR-NEXT:  #define [[T]]
// HDR-NEXT:  struct __kairo_fmt_tag;
// HDR-NEXT:  struct __kairo_fmt_str;
// HDR-NEXT:  #endif
// HDR-NEXT:  #ifndef [[G:__KAIRO_FN_[0-9a-f]+]]
// HDR-NEXT:  #define [[G]]
// HDR-NEXT:  __kairo_fmt_name(__kairo_fmt_tag<::left::Plain>*
// HDR-NEXT:  #endif
// HDR-NOT:   __kairo_fmt_name(__kairo_fmt_tag<::left::Plain>*

// The bodies find the names, in objects compiled against one interface PCH
// and in a C++ host's.
// RUN: cd %S/inputs/address_names && %kairo main.k -o %t.d/main --cache-dir %t.d/c --interface-pch=on
// RUN: %t.d/main | %FileCheck %s --check-prefix=RUN-OUT --match-full-lines
// RUN-OUT:      Plain @ 0x{{[0-9a-f]+}}
// RUN-OUT-NEXT: <Plain @ 0x{{[0-9a-f]+}}>
// RUN-OUT-NEXT: [Box<Plain> @ 0x{{[0-9a-f]+}}]
// RUN: cd %S/inputs/address_names && %kcc -std=c++23 host.cc left.k right.k -o %t.d/host
// RUN: %t.d/host
