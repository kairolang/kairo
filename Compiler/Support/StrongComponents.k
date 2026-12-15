/// --- The Kairo Project ------------------- Support/StrongComponents.k --- ///
///
///   The strongly connected components of a directed graph.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The component of each node of a graph, named by the component's lowest
/// node: `i` and `j` reach each other exactly when their answers are equal.
/// Node `i`'s edges are `adj[adj_at[i] .. adj_at[i + 1])`, so `adj_at` holds
/// one entry more than there are nodes. Linear in nodes and edges (Tarjan),
/// with its own stack: an import chain can be deeper than a thread's.
pub fn strong_components(const adj_at: [usize], const adj: [usize]) -> [usize] {
    var n              = adj_at.size() - 1
    var comp:  [usize]
    var order: [usize]                     ///< from 1 in visit order; 0: not met.
    var low:   [usize]
    var edge:  [usize]                     ///< the next edge of each node to follow.
    comp.resize(n, usize::MAX)
    order.resize(n, 0 as usize)
    low.resize(n, 0 as usize)
    for var i: usize = 0; i < n; ++i {
        edge.push(adj_at[i])
    }

    var met:  usize   = 0
    var walk: [usize]
    var held: [usize]     ///< met, and in no finished component yet.
    for var root: usize = 0; root < n; ++root {
        if order[root] != 0 {
            continue
        }

        walk.push(root)
        while walk.size() > 0 {
            var v = walk[walk.size() - 1]
            if order[v] == 0 {
                met += 1
                order[v] = met
                low[v]   = met
                held.push(v)
            }

            if edge[v] < adj_at[v + 1] {
                var w = adj[edge[v]]
                edge[v] += 1
                if order[w] == 0 {
                    walk.push(w)
                } else if comp[w] == usize::MAX && order[w] < low[v] {
                    low[v] = order[w]
                }

                continue
            }

            walk.pop()
            if walk.size() > 0 && low[v] < low[walk[walk.size() - 1]] {
                low[walk[walk.size() - 1]] = low[v]
            }

            if low[v] != order[v] {
                continue
            }

            // `v` is the first met of its component: the rest is above it.
            var at    = held.size() - 1
            var first = held[at]
            while held[at] != v {
                at -= 1
                if held[at] < first {
                    first = held[at]
                }
            }

            while held.size() > at {
                comp[held[held.size() - 1]] = first
                held.pop()
            }
        }
    }

    return comp
}
