// A move out of a member, or of what a pointer names.
//
// C++ leaves the source empty and usable; a Kairo vector is moved from. So
// such a move holds its class until a person has read the function and
// put the move on the release list: the source is assigned again, or
// dropped, before anything reads it.
//
// `found` is taken and assigned an empty vector on the next line, and
// `parked` is moved twice through a pointer whose queue is dropped right
// after: both are listed, with how many moves were read, and convert.
// `late` is moved and nobody has read it: held. `seen` is listed with one
// move and the file has two, so somebody added one since: held, and the
// reason says so.

ffi "c++" import "vector"

import std

class Queue {
    pub var found:  cxx::std::vector<u32>
    pub var parked: cxx::std::vector<u32>
    pub var late:   cxx::std::vector<u32>
    pub var seen:   cxx::std::vector<u32>

    fn Queue(self) = default

    pub fn take(self) -> cxx::std::vector<u32> {
        var out = std::move(self.found)
        self.found = cxx::std::vector<u32>()
        return out
    }

    pub fn take_late(self) -> cxx::std::vector<u32> {
        var out = std::move(self.late)
        return out
    }

    pub fn take_seen(self, twice: bool) -> cxx::std::vector<u32> {
        if twice {
            var first = std::move(self.seen)
            self.seen = cxx::std::vector<u32>()
            return first
        }

        var out = std::move(self.seen)
        self.seen = cxx::std::vector<u32>()
        return out
    }
}

fn drain(q: *Queue, all: bool) -> cxx::std::vector<u32> {
    if all {
        var every = std::move(q->parked)
        return every
    }

    var some = std::move(q->parked)
    return some
}

pub fn main() -> i32 {
    var q = Queue()
    q.found.push_back(1)
    q.parked.push_back(2)
    q.seen.push_back(4)
    var a = q.take()
    var c = q.take_seen(false)
    if q.found.size() != 0 || q.seen.size() != 0 {
        return 2
    }

    // The last use of each queue: one whose member was moved and not
    // assigned again is moved from, and the compiler refuses a later use.
    var d = drain(&q, true)
    var l = Queue()
    l.late.push_back(3)
    var b = l.take_late()
    if a.size() + b.size() + c.size() + d.size() == 4 {
        return 0
    }

    return 1
}
