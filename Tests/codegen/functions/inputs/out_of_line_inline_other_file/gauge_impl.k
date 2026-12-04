// An inline member's body belongs in its class's file: this one is not
// the definition the in-class declaration needs.

import gauge::*

inline fn Gauge::twice(const self) -> i32 {
    return self.v + self.v
}
