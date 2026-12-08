import point::Point
import show::Show
extend Point { pub fn twice(const self) -> i32 { return self.x * 2 } }
extend Point impl Show { pub fn show(const self) -> i32 { return self.x } }
import std::io::println

fn <T impl Show> shown(const t: T) -> i32 { return t.show() }

fn main() -> i32 {
    var p = Point { x: 21 }
    println(f"{p.twice()} {p.show()} {shown(p)}")
    return 0
}

// Corpus for sema/check/extend_other_file.k: an extend of point.k's Point
// (line 3) and one that makes it conform to show.k's Show (line 4), both in
// a third file.
