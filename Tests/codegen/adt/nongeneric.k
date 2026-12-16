// A non-generic ADT's lifecycle is known when it is declared, so its record
// carries exactly the one form of each special member its payloads allow,
// with nothing left for C++ to choose: Note holds a COPY record with a
// written copy constructor, so every one has a body that copies, moves or
// destroys the live payload; Owned holds a string, which is MOVE, so its
// copies are deleted and its move and destructor have bodies; Point holds
// only integers, so every one is the defaulted, trivial one -- and its tag
// sits in its payloads' common prefix, so it has no helper switching on one.

class Txt {
    pub var s: string
    pub fn Txt(self, const s: string) { self.s = s.copy() }
    @copy pub fn Txt(self, const other: Self) { self.s = other.s.copy() }
    pub fn size(const self) -> usize { return self.s.size() }
}

enum Note { Text { s: Txt, n: i32 }, Code { c: i32 }, Blank }
enum Point { At { x: i32, y: i32 }, Origin }
enum Owned { Text { s: string }, Blank }

fn weight(const x: Note) -> i32 = match x {
    case .Text(const s, const n) => (s.size() as i32) * 10 + n
    case .Code(const c)          => c
    case .Blank                  => 0
}

fn sum(p: Point) -> i32 = match p {
    case .At(var x, var y) => x + y
    case .Origin           => 0
}

fn len(const o: Owned) -> i32 = match o {
    case .Text(const s) => s.size() as i32
    case .Blank         => 0
}

fn main() -> i32 {
    var a = Note::Text { s: Txt("abc"), n: 4 }
    var b = a                                   // 34
    var c = Note::Code { c: 5 }
    c = a                                       // across tags: 34
    var d: Note = .Blank
    a = d                                       // 0
    var p = Point::At { x: 1, y: 2 }
    var q = p
    q = Point::Origin
    var o = Owned::Text { s: "abcdefg" }
    var o2 = o                                  // a move: 7
    return weight(a) + weight(b) + weight(c) + sum(p) + sum(q) + len(o2)    // 0 + 34 + 34 + 3 + 0 + 7 == 78
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// Each record's special members are consecutive, one of each, and nothing
// in this file's records is constrained (the preamble's helpers ahead of
// them, the niche trait's and the variadic payload union's, are). Point
// comes first: Note waits for the Txt record it holds, Owned for the
// string.
// RUN: { %kairo %s --type-check-only --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=CXX %datamodel
// CXX-LABEL: CXX PREAMBLE fid {{[0-9]+}}: {{.*}}nongeneric.k
// CXX:       struct __kairo_niche<T> {
// CXX:       struct Point {
// CXX:       Point(::__kairo_adt_variant<1>) noexcept : __kairo_t {
// CXX-NEXT:  __kairo_Tag::Origin }
// CXX-NEXT:  {
// CXX-NEXT:  }
// CXX-NEXT:  Point(const Point&) = default;
// CXX-NEXT:  Point(Point&&) = default;
// CXX-NEXT:  Point& operator=(const Point&) = default;
// CXX-NEXT:  Point& operator=(Point&&) = default;
// CXX-NEXT:  ~Point() = default;
// CXX-NEXT:  static constexpr [[CXX_U64]] __kairo_niche_count = 254;
// CXX-NOT:   requires
// CXX:       {{^ *}}};{{$}}
// CXX:       struct Note {
// CXX:       Note(::__kairo_adt_variant<2>) noexcept : __kairo_tag(__kairo_Tag::Blank) {
// CXX-NEXT:  }
// CXX-NEXT:  Note(const Note& o) noexcept : __kairo_tag(o{{ ?}}.{{ ?}}__kairo_tag) {
// CXX-NEXT:  __kairo_construct_from(o);
// CXX-NEXT:  }
// CXX-NEXT:  Note(Note&& o) noexcept : __kairo_tag(o{{ ?}}.{{ ?}}__kairo_tag) {
// CXX-NEXT:  __kairo_construct_from(static_cast<Note&&>(o));
// CXX-NEXT:  }
// CXX-NEXT:  Note& operator=(const Note& o) noexcept {
// CXX-NOT:   {{requires|= default|= delete|Note\(}}
// CXX:       Note& operator=(Note&& o) noexcept {
// CXX-NOT:   {{requires|= default|= delete|Note\(}}
// CXX:       ~Note() noexcept {
// CXX-NEXT:  __kairo_destroy();
// CXX-NEXT:  }
// CXX-NEXT:  private{{ ?}}:
// CXX-NOT:   requires
// CXX:       {{^ *}}};{{$}}
// CXX:       struct Owned {
// CXX:       Owned(::__kairo_adt_variant<1>) noexcept : __kairo_tag(__kairo_Tag::Blank) {
// CXX-NEXT:  }
// CXX-NEXT:  Owned(const Owned&) = delete;
// CXX-NEXT:  Owned(Owned&& o) noexcept : __kairo_tag(o{{ ?}}.{{ ?}}__kairo_tag) {
// CXX-NEXT:  __kairo_construct_from(static_cast<Owned&&>(o));
// CXX-NEXT:  }
// CXX-NEXT:  Owned& operator=(const Owned&) = delete;
// CXX-NEXT:  Owned& operator=(Owned&& o) noexcept {
// CXX-NOT:   {{requires|= default|Owned\(}}
// CXX:       ~Owned() noexcept {
// CXX-NEXT:  __kairo_destroy();
// CXX-NEXT:  }
// CXX-NEXT:  private{{ ?}}:
// CXX-NOT:   requires
// CXX:       {{^ *}}};{{$}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 78
