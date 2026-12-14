#pragma once

/* No include of its own: the shared header set this joins reaches musl's
 * <bits/alltypes.h> through other headers, for a slice without timespec. */
inline int plain_one() { return 1; }
