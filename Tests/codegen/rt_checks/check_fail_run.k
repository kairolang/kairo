// The messages of Lib/rt/check_fail.c and where each failure goes: the
// runtime's crash entries, the program's crash handler when the driver says it
// has one, and a trap when the driver says the image has nothing to end a
// crash with. A message is cut at 4096 bytes, an empty one adds no ": ", and a
// failure inside the handler leaves the first message as it was.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, run-x86_64-linux-gnu
// DEFINE: %{cc} = %kcc --target=x86_64-linux-gnu -O2 -iquote %S/../../../Lib %S/inputs/check_fail_main.c %S/../../../Lib/rt/check_fail.c
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %{cc} %S/../../../Lib/rt/crash.c -o %t.d/rt
// RUN: %{cc} -DKAIRO_RT_CRASH_HANDLER -DTEST_HANDLER -o %t.d/handler
// RUN: %{cc} -DKAIRO_RT_CRASH_TRAPS -o %t.d/trap
//
// RUN: %t.d/rt index > %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt negative >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt zero >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt tens >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt widest >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt length >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt bytes >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt assert >> %t.d/out 2>&1; test $? -eq 134
// RUN: %t.d/rt assert-empty >> %t.d/out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=MSG --match-full-lines < %t.d/out
// MSG: index 7 is out of bounds for length 4
// MSG-NEXT: index -3 is out of bounds for length 4
// MSG-NEXT: index 0 is out of bounds for length 0
// MSG-NEXT: index 1000000 is out of bounds for length 999999
// MSG-NEXT: index -9223372036854775808 is out of bounds for length 18446744073709551615
// MSG-NEXT: array length -5 is negative
// MSG-NEXT: 24 0
// MSG-NEXT: array of 18446744073709551615 elements of 2 bytes does not fit in memory
// MSG-NEXT: here: assert n: value was 3
// MSG-NEXT: here: assert n
//
// Each length is the message's and its newline.
// RUN: %t.d/rt long-text > %t.d/cut 2>&1; test $(wc -c < %t.d/cut) -eq 257
// RUN: %t.d/rt assert-cut > %t.d/cut 2>&1; test $(wc -c < %t.d/cut) -eq 4097
// RUN: %FileCheck %s --check-prefix=CUT --match-full-lines < %t.d/cut
// CUT: {{a+}}: {{m+}}
// RUN: %t.d/rt assert-long-at > %t.d/cut 2>&1; test $(wc -c < %t.d/cut) -eq 4097
// RUN: %FileCheck %s --check-prefix=AT --match-full-lines < %t.d/cut
// AT: {{a+}}
// RUN: %t.d/rt assert-full > %t.d/cut 2>&1; test $(wc -c < %t.d/cut) -eq 4095
// RUN: %FileCheck %s --check-prefix=AT --match-full-lines < %t.d/cut
//
// RUN: %t.d/handler negative > %t.d/h 2>&1; test $? -eq 134
// RUN: %t.d/handler assert >> %t.d/h 2>&1; test $? -eq 134
// RUN: %t.d/handler assert-nested >> %t.d/h 2>&1; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=HANDLER --match-full-lines < %t.d/h
// HANDLER: handler 134 38 [index -3 is out of bounds for length 4]
// HANDLER-NEXT: handler 134 27 [here: assert n: value was 3]
// HANDLER-NEXT: handler 134 12 [outer: first]
// HANDLER-NEXT: handler 134 5 [inner]
// HANDLER-NEXT: outer: first
//
// RUN: %t.d/trap index > %t.d/t 2>&1; test $? -eq 132
// RUN: test ! -s %t.d/t
// RUN: %t.d/trap assert > %t.d/t 2>&1; test $? -eq 132
// RUN: test ! -s %t.d/t
