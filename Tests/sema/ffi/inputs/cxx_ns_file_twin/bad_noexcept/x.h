#pragma once
// The Kairo file at lib/detail.k provides lib::detail::twice.
namespace lib {
struct Item { int v; };
namespace detail { int twice(const Item& it) noexcept; }
}
