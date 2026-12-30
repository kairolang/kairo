// An archive that was cut, extended or written with a wrong offset, length or
// count is refused before anything is written. inputs/damaged_archive.py builds
// each case and prints one line for it.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: mkdir -p %t.d
// RUN: %kairo %S/../../../Extras/KaTAR/KTDecompress.k -I %S/../../../Extras/KaTAR -o %t.d/ktextract
// RUN: { python3 -I %S/inputs/damaged_archive.py %t.d/ktextract %t.d/work || true; } | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK-DAG: PASS good{{$}}
// CHECK-DAG: PASS empty_file{{$}}
// CHECK-DAG: PASS not_an_archive{{$}}
// CHECK-DAG: PASS binary_junk{{$}}
// CHECK-DAG: PASS cut_last_byte{{$}}
// CHECK-DAG: PASS cut_after_empty_file{{$}}
// CHECK-DAG: PASS cut_trailer{{$}}
// CHECK-DAG: PASS cut_table{{$}}
// CHECK-DAG: PASS cut_front{{$}}
// CHECK-DAG: PASS appended{{$}}
// CHECK-DAG: PASS length_short{{$}}
// CHECK-DAG: PASS length_long{{$}}
// CHECK-DAG: PASS length_last_short{{$}}
// CHECK-DAG: PASS length_huge{{$}}
// CHECK-DAG: PASS offset_shared{{$}}
// CHECK-DAG: PASS count_short{{$}}
// CHECK-DAG: PASS count_long{{$}}
// CHECK-DAG: PASS table_past_end{{$}}
// CHECK-DAG: PASS dot_dot{{$}}
// CHECK-DAG: PASS absolute{{$}}
