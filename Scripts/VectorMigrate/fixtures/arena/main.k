// Vectors held by a record that lives in an arena.
//
// `Node` is built in the compiler's arena, which never runs its
// destructor. `kids` is filled where the node is built and only read
// after: a FrozenList. `notes` grows one call of `note` at a time, and an
// element of `tags` is held while `tags` grows: ArenaLists. `cells` is
// sized and filled where the node is built, and its elements are written
// later: a vector under an allocator scope, which needs an adapter over
// the arena before it can be written. `names` holds strings, which own
// memory an arena never releases: a vector on the global heap.
//
// `Loose` is built by value: its vector is an ordinary one. `Pool` holds
// an arena of its own, and `Leaf` is placed with construct_at in memory
// from the arena, where the walk does not know what destroys it: both
// say less (low confidence).
//
// Nothing here is rewritten: which arena a list uses and where it is
// frozen are a person's choice.

ffi "c++" import "vector"
ffi "c++" import "Native/Placement.hh"

import Memory::ArenaAllocator::ArenaAllocator

class Node {
    pub var kids:  cxx::std::vector<u32>
    pub var notes: cxx::std::vector<u32>
    pub var tags:  cxx::std::vector<u32>
    pub var cells: cxx::std::vector<u32>
    pub var names: cxx::std::vector<string>
    pub var id:    u32                      = 0

    fn Node(self, id: u32) {
        self.id = id
    }
}

class Loose {
    pub var ids: cxx::std::vector<u32>

    fn Loose(self) = default
}

class Pool {
    var     arena: ArenaAllocator        = ArenaAllocator(4096)
    pub var slots: cxx::std::vector<u32>

    fn Pool(self) = default

    pub fn add(self, v: u32) {
        self.slots.push_back(v)
    }
}

class Leaf {
    pub var ids: cxx::std::vector<u32>

    fn Leaf(self) = default
}

fn leaf(arena: *ArenaAllocator) -> unsafe *Leaf {
    var mem: unsafe *void = arena->alloc(sizeof(Leaf), alignof(Leaf))
    return kairo::construct_at<Leaf>(mem)
}

fn leaf_add(l: unsafe *Leaf, v: u32) {
    l->ids.push_back(v)
}

fn build(arena: *ArenaAllocator, n: u32) -> unsafe *Node {
    var unsafe *node = arena->alloc_init<Node>(n)
    node->cells.reserve(n as usize)
    for var i: u32 = 0; i < n; ++i {
        node->kids.push_back(i)
        node->cells.push_back(0)
    }

    return node
}

fn note(node: unsafe *Node, v: u32) {
    node->notes.push_back(v)
}

fn poke(node: unsafe *Node, at: usize, v: u32) {
    node->cells[at] = v
}

fn tag(node: unsafe *Node, v: u32) -> u32 {
    node->tags.push_back(v)
    var *first = &node->tags[0]
    node->tags.push_back(v + 1)
    return *first
}

fn name(node: unsafe *Node, const s: string) {
    node->names.push_back(s.copy())
}

pub fn main() -> i32 {
    var        arena = ArenaAllocator(4096)
    var unsafe *n    = build(&arena, 3)
    note(n, 7)
    note(n, 8)
    poke(n, 1, 4)
    n->tags.reserve(4)
    var first = tag(n, 5)
    name(n, "a")

    var loose = Loose()
    loose.ids.push_back(1)

    var pool = Pool()
    pool.add(2)

    var unsafe *lf = leaf(&arena)
    leaf_add(lf, 3)

    var ok = n->kids.size() == 3
        && n->notes.size() == 2
        && n->cells[1] == 4
        && first == 5
        && n->names.size() == 1
        && loose.ids.size() == 1
        && pool.slots.size() == 1
        && lf->ids.size() == 1
    if ok {
        return 0
    }

    return 1
}
