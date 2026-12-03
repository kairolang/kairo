// A record declared in a function body is named with the function in its
// path, so two functions' records of one name have two names, and it
// keeps that name inside another type.
class <T> Box {
    pub var item: T
}

fn first() -> i32 {
    class Counter {
        pub var n: i32 = 7

        fn bump(self) -> i32 {
            self.n += 1
            return self.n
        }
    }

    var v_one = Counter()
    var v_many: [Counter] = [Counter()]
    var v_maybe: Counter? = Counter()
    var v_boxed = Box<Counter> { item: Counter() }
    return v_one.bump() + (v_many.size() as i32) + v_boxed.item.n
}

fn second() -> f64 {
    class Counter {
        pub var a: f64 = 1.5
        pub var b: f64 = 2.5
    }

    var v_two = Counter()
    var v_twos: [Counter] = [Counter()]
    return v_two.a + v_two.b + (v_twos.size() as f64)
}

fn main() -> i32 {
    return first() + (second() as i32)
}

// --- lit wiring ---
// REQUIRES: dwarfdump
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe --cache-dir %t.cache
// RUN: %t.exe; test $? -eq 21
//
// RUN: %dwarfdump --regex --name='^v_' %t.exe | grep -E 'DW_AT_(name|type)' | %FileCheck %s --check-prefix=VAR
// VAR:      DW_AT_name{{.*}}("v_one")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names_local_records::first::Counter")
// VAR-NEXT: DW_AT_name{{.*}}("v_many")
// VAR-NEXT: DW_AT_type{{.*}} "[kairo_names_local_records::first::Counter]")
// VAR-NEXT: DW_AT_name{{.*}}("v_maybe")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names_local_records::first::Counter?")
// VAR-NEXT: DW_AT_name{{.*}}("v_boxed")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names_local_records::Box<kairo_names_local_records::first::Counter>")
// VAR-NEXT: DW_AT_name{{.*}}("v_two")
// VAR-NEXT: DW_AT_type{{.*}} "kairo_names_local_records::second::Counter")
// VAR-NEXT: DW_AT_name{{.*}}("v_twos")
// VAR-NEXT: DW_AT_type{{.*}} "[kairo_names_local_records::second::Counter]")
//
// Each `Counter` has its own fields, and a member is named through its record.
// RUN: %dwarfdump --name='kairo_names_local_records::first::Counter' --name='kairo_names_local_records::second::Counter' -c %t.exe | grep -E 'DW_TAG_(class_type|member)|DW_AT_name' | %FileCheck %s --check-prefix=FIELDS
// FIELDS:      DW_TAG_class_type
// FIELDS-NEXT: DW_AT_name{{.*}}("kairo_names_local_records::first::Counter")
// FIELDS-NEXT: DW_TAG_member
// FIELDS-NEXT: DW_AT_name{{.*}}("n")
// FIELDS:      DW_TAG_class_type
// FIELDS-NEXT: DW_AT_name{{.*}}("kairo_names_local_records::second::Counter")
// FIELDS-NEXT: DW_TAG_member
// FIELDS-NEXT: DW_AT_name{{.*}}("a")
// FIELDS-NEXT: DW_TAG_member
// FIELDS-NEXT: DW_AT_name{{.*}}("b")
//
// RUN: %dwarfdump --name='first::Counter::bump' %t.exe | grep -E 'DW_AT_(name|linkage_name)' | %FileCheck %s --check-prefix=FN --implicit-check-not=DW_AT_linkage_name
// FN: DW_AT_name{{.*}}("first::Counter::bump")
