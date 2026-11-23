// The address of an element, and cxx::std::move.
//
// A local that borrows an element converts with its vector when the
// vector does not grow while the local lives (`calm`). A growth before
// the local's block ends (`busy`), an address stored in a member
// (`Cache`) or returned (`first_of`) keeps the class as it is.
//
// A move becomes a plain transfer when its source is a local, a by-value
// parameter or a field of one, and is not read again (`src`, `build`,
// `Pack`). A source read again (`again`), moved by each round of a
// loop (`chunk`) or a member of self (`Queue`) keeps the class.

ffi "c++" import "vector"
ffi "c++" import "utility"

class Cache {
    pub var rows: cxx::std::vector<u32>
    pub var last: unsafe *u32           = &null

    fn Cache(self) = default

    pub fn remember(self) {
        self.last = unsafe &self.rows[0]
    }
}

class Queue {
    pub var pending: cxx::std::vector<u32>

    fn Queue(self) = default

    pub fn drain(self) -> cxx::std::vector<u32> {
        return cxx::std::move(self.pending)
    }
}

class Pack {
    pub var ids: cxx::std::vector<u32>

    fn Pack(self) = default

    @move
    fn Pack(self, other: Self) {
        self.ids = cxx::std::move(other.ids)
    }
}

fn first_of(xs: unsafe *cxx::std::vector<u32>) -> unsafe *u32 {
    return unsafe &(*xs)[0]
}

fn build() -> cxx::std::vector<u32> {
    var out = cxx::std::vector<u32>()
    out.push_back(3)
    return cxx::std::move(out)
}

pub fn main() -> i32 {
    var calm = cxx::std::vector<u32>()
    calm.push_back(1)
    calm.push_back(2)
    var sum: u32 = 0
    for var i: usize = 0; i < calm.size(); ++i {
        var *e = &calm[i]
        sum += *e
    }

    var busy = cxx::std::vector<u32>()
    busy.reserve(4)
    busy.push_back(10)
    var *head = &busy[0]
    busy.push_back(20)
    sum += *head

    var cache = Cache()
    cache.rows.push_back(5)
    cache.remember()

    var owned = cxx::std::vector<u32>()
    owned.push_back(6)
    var unsafe *f = first_of(unsafe &owned)

    var src = cxx::std::vector<u32>()
    src.push_back(7)
    var dst = cxx::std::move(src)

    var again = cxx::std::vector<u32>()
    again.push_back(8)
    var got = cxx::std::move(again)
    again.push_back(9)

    var chunk = cxx::std::vector<u32>()
    chunk.push_back(1)
    var rounds: usize = 0
    for var i: u32 = 0; i < 2; ++i {
        var part = cxx::std::move(chunk)
        rounds += part.size()
    }

    var q = Queue()
    q.pending.push_back(1)
    var drained = q.drain()

    var p = Pack()
    p.ids.push_back(4)
    var moved = p

    var made = build()

    var ok = sum == 13
        && *cache.last == 5
        && *f == 6
        && dst.size() == 1
        && got.size() == 1
        && again.size() == 1
        && rounds == 1
        && drained.size() == 1
        && q.pending.empty()
        && moved.ids.size() == 1
        && made.size() == 1
    if ok {
        return 0
    }

    return 1
}
