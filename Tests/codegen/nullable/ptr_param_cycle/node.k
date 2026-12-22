import links

pub class Node {
    pub var v: i32

    pub fn is(self, m: *Node) -> bool {
        return links::same(&self, m)
    }
}
