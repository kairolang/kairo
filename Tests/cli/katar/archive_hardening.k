// ktextract reads archives it did not write. A trailer with fewer than three
// newlines has no table before it, a count larger than the file is forged, a
// name that is a file in one entry and a directory in the next must not raise
// an uncaught exception, and a name that Windows reads as an alternate data
// stream, a device or a trimmed component is refused on every host, since an
// archive made here is extracted there. inputs/archive_hardening.py builds each
// archive by hand and prints one line per case.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/archive_hardening.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS empty_archive
// CHECK-DAG: PASS bare_trailer_offset
// CHECK-DAG: PASS bare_trailer_count
// CHECK-DAG: PASS huge_count
// CHECK-DAG: PASS file_then_dir
// CHECK-DAG: PASS dest_is_file
// CHECK-DAG: PASS ads
// CHECK-DAG: PASS ads_nested
// CHECK-DAG: PASS ads_default
// CHECK-DAG: PASS dev_con
// CHECK-DAG: PASS dev_nul_ext
// CHECK-DAG: PASS dev_nested
// CHECK-DAG: PASS dev_lpt
// CHECK-DAG: PASS dev_prn_dir
// CHECK-DAG: PASS dev_conin
// CHECK-DAG: PASS dev_space_ext
// CHECK-DAG: PASS dev_aux_dot
// CHECK-DAG: PASS trailing_dot
// CHECK-DAG: PASS trailing_space
// CHECK-DAG: PASS dots
// CHECK-DAG: PASS near_misses
