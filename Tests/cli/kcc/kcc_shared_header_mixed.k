// A Kairo shared library used by its written header (kcc_shared_header_only.k)
// in a program that has other Kairo code: a second library, a .k file that a C++
// file includes, a Kairo `main`. Each image has its own copy of the builtin
// library, and a string or a list crosses from one to the other. A library that is
// named by its path brings the Kairo library into the program, one named by `-l`
// does not

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// UNSUPPORTED: host-windows
// DEFINE: %{in} = %S/inputs/shared_header_only
// DEFINE: %{link} = -Ih -L. -lkit -Wl,-rpath,%t.d
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kairo %{in}/kit.k -I %{in} --shared -o libkit.so --emit-headers h --cache-dir c
// RUN: %kairo %{in}/other.k -I %{in} --shared -o libother.so --emit-headers h --cache-dir c
// RUN: %kcc -O0 %{in}/both.cpp -L. -lother %{link} -o both0 && ./both0 | %FileCheck %s --check-prefix=BOTH --match-full-lines
// RUN: %kcc -O2 %{in}/both.cpp -L. -lother %{link} -o both2 && ./both2 | %FileCheck %s --check-prefix=BOTH --match-full-lines
// RUN: %kcc -O2 %{in}/both.cpp libother.so libkit.so -Ih -Wl,-rpath,%t.d -o both3 && ./both3 | %FileCheck %s --check-prefix=BOTH --match-full-lines
// BOTH:      a string from the other library, long as well
// BOTH-NEXT: a string that is longer than any inline buffer could hold
// BOTH-NEXT: hello hello
// BOTH-NEXT: 45 115
// RUN: %kcc -O0 %{in}/mixed.cpp %{in}/view.cpp %{link} -o mixed0 && ./mixed0 | %FileCheck %s --check-prefixes=VIEW,MIXED --match-full-lines
// RUN: %kcc -O2 %{in}/mixed.cpp %{in}/view.cpp %{link} -o mixed2 && ./mixed2 | %FileCheck %s --check-prefixes=VIEW,MIXED --match-full-lines
// RUN: %kcc -O0 %{in}/kairo_main.k %{in}/view.cpp %{link} -o main0 && ./main0 | %FileCheck %s --check-prefixes=VIEW,MAIN --match-full-lines
// RUN: %kcc -O2 %{in}/kairo_main.k %{in}/view.cpp %{link} -o main2 && ./main2 | %FileCheck %s --check-prefixes=VIEW,MAIN --match-full-lines
// VIEW:       hello 5
// VIEW-NEXT:  a string that is longer than any inline buffer could hold 57
// VIEW:       hello made here, 30
// MIXED-NEXT: own 165 a string of the program, too long for a buffer in place
// MAIN-NEXT:  3 55
