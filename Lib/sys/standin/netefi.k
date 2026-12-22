/// --- The Kairo Project -------------------- Lib/sys/standin/netefi.k --- ///
///
///   The sockets of UEFI, on the firmware's network protocols: TCP4, TCP6,
///   UDP4 and UDP6 for sockets, DNS4 and DNS6 for names, IP4 Config2 to find
///   an interface and have DHCP configure it. `sys::net` calls these where
///   the other targets call the OS.
///
///   A socket is a child of the service binding of one network interface:
///   `CreateChild`, then the protocol on the child, and `DestroyChild` to
///   close. The interface is chosen when the socket first needs one, by the
///   local address it was bound to, else the first with an IPv4 address; one
///   with none is asked to run DHCP. Every operation is a token with an
///   event; this file starts one and decides by the token's `Status`, which
///   is `EFI_NOT_READY` until the firmware fills it in. The record owns the
///   bytes in flight (a receive buffer and a send buffer), so an operation
///   that is cancelled or abandoned never writes into memory the caller has
///   moved on from, and a send is taken as soon as it is queued, as a
///   kernel's socket buffer takes one.
///
///   Nothing here waits inside the firmware for longer than one event wait,
///   and a wait with threads running is a yield (sock::wait_events).
///   `sys::poll` drives the same record through its `Head` (standin/sock.k).
///
///   The protocols have no half-close, no socket options beyond Nagle's
///   algorithm, and no Unix sockets: see the notes at each function.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::error::*
import module::handle
import os::uefi::dns4 as d4
import os::uefi::dns6 as d6
import os::uefi::ip4config2 as cfg2
import os::uefi::misc as efi_misc
import os::uefi::tcp4 as t4
import os::uefi::tcp6 as t6
import os::uefi::udp4 as u4
import os::uefi::udp6 as u6
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec
import module::os_str::*
import module::standin::sock
import module::time

/// An address as the firmware keeps it. An IPv4 address is `lo`, a.b.c.d as
/// a << 24 | b << 16 | c << 8 | d; an IPv6 address is `hi` and `lo`, the first
/// byte at the top of `hi`.
pub struct Addr {
    pub var v6:    bool = false
    pub var hi:    u64  = 0
    pub var lo:    u64  = 0
    pub var port:  u16  = 0
    pub var scope: u32  = 0
}

/// How a socket call asks for a direction to end.
pub eval SHUT_READ:  u8 = 0
pub eval SHUT_WRITE: u8 = 1
pub eval SHUT_BOTH:  u8 = 2

priv eval TAG:    u32   = 0x4B534B54
priv eval RX_CAP: usize = 8192
priv eval TX_CAP: usize = 8192
// the longest datagram: UDP's own limit
priv eval MAX_DGRAM: usize = 65507

// where a socket is
priv eval NEW:    u8 = 0
priv eval BOUND:  u8 = 1
priv eval LISTEN: u8 = 2
priv eval CONN:   u8 = 3
priv eval CLOSED: u8 = 4

// what the firmware answers while an operation is under way: the token's
// Status is set to it before the call and replaced when the operation ends
priv eval PENDING: efi_base::EFI_STATUS = efi_base::EFI_NOT_READY

// how long a close waits for the connection to end, and how long DHCP gets
priv eval CLOSE_NS: u64 = 1000000000
priv eval DHCP_NS:  u64 = 10000000000

// sys's own code for a local address no interface has (the firmware's EFI_NO_MAPPING says an interface has
// no address yet, which is a network that cannot be reached)
priv eval ADDR_NA_CODE: i32 = 0x40000003

priv struct Sock {
    var head:      sock::Head
    var tag:       u32
    var v6:        bool         = false
    var dgram:     bool         = false
    var state:     u8
    var nonblock:  bool         = false
    var nodelay:   bool         = false
    var reuse:     bool         = false
    var rd_busy:   bool         = false
    var wr_busy:   bool         = false
    var rx_eof:    bool         = false
    var rd_to:     u64
    var wr_to:     u64
    var linger:    i64
    var nic:       unsafe *void
    var sb:        unsafe *void
    var child:     unsafe *void
    var proto:     unsafe *void
    var ev_rd:     unsafe *void
    var ev_wr:     unsafe *void
    var ev_cl:     unsafe *void
    var cl_busy:   bool         = false
    var users:     u32
    var closing:   u32
    var next_free: unsafe *Sock
    var mask:      u32
    var local:     Addr
    var remote:    Addr
    var rx_buf:    unsafe *u8
    var rx_cap:    usize
    var rx_len:    usize
    var rx_off:    usize
    var rx_err:    i32
    var rx_from:   Addr
    var tx_buf:    unsafe *u8
    var tx_cap:    usize
    var tx_err:    i32
    // the tokens of the TCP and UDP protocols of both families share these
    // layouts: an event, a status, then one pointer or a handle
    var rx_tok:    t4::EFI_TCP4_IO_TOKEN
    var tx_tok:    t4::EFI_TCP4_IO_TOKEN
    var ctl_tok:   t4::EFI_TCP4_LISTEN_TOKEN
    var close_tok: t4::EFI_TCP4_CLOSE_TOKEN
    var rxd:       t4::EFI_TCP4_RECEIVE_DATA
    var txd:       t4::EFI_TCP4_TRANSMIT_DATA
    var utx4:      u4::EFI_UDP4_TRANSMIT_DATA
    var utx6:      u6::EFI_UDP6_TRANSMIT_DATA
    var ses4:      u4::EFI_UDP4_SESSION_DATA
    var ses6:      u6::EFI_UDP6_SESSION_DATA
}

// --- the bytes ---------------------------------------------------------------

priv fn cptr(b: [const u8;]) -> unsafe *const u8 {
    if b.size() == 0 {
        return &null
    }

    return unsafe &b[0]
}

priv fn mptr(b: [u8;]) -> unsafe *u8 {
    if b.size() == 0 {
        return &null
    }

    return unsafe &b[0]
}

priv fn zero(p: unsafe *u8, n: usize) unsafe {
    for var i: usize = 0; i < n; ++i {
        *(p + i) = 0
    }
}

// A socket address in the form `sys::net::OsAddr` keeps on UEFI: a family in
// host order (little endian, as every UEFI target is), the port big endian
// at 2, then sockaddr_in's address at 4, or sockaddr_in6's flow label at 4,
// address at 8 and scope id at 24 (28 bytes). False for bytes that are
// neither.
priv fn from_bytes(b: [const u8;], @inout a: Addr) -> bool {
    if b.size() < 8 {
        return false
    }

    const fam = (b[0] as i32) | ((b[1] as i32) << 8)
    a.port = ((b[2] as u16) << 8) | (b[3] as u16)
    if fam == sock::AF_INET {
        a.v6 = false
        a.hi = 0
        a.lo = ((b[4] as u64) << 24) | ((b[5] as u64) << 16) | ((b[6] as u64) << 8) | (b[7] as u64)
        return true
    }

    if fam == sock::AF_INET6 && b.size() >= 24 {
        a.v6 = true
        a.hi = 0
        a.lo = 0
        for var i: usize = 0; i < 8; ++i {
            a.hi = (a.hi << 8) | (b[8 + i] as u64)
            a.lo = (a.lo << 8) | (b[16 + i] as u64)
        }

        a.scope = 0
        if b.size() >= 28 {
            a.scope = (b[24] as u32) | ((b[25] as u32) << 8) | ((b[26] as u32) << 16) | ((b[27] as u32) << 24)
        }

        return true
    }

    return false
}

// `a` as sockaddr bytes in `out`, which holds at least 28; the length
priv fn to_bytes(a: Addr, out: [u8;]) -> usize {
    var fam       = sock::AF_INET
    var n:  usize = 16
    if a.v6 {
        fam = sock::AF_INET6
        n   = 28
    }

    for var i: usize = 0; i < n; ++i {
        out[i] = 0
    }

    out[0] = (fam & 0xFF) as u8
    out[1] = ((fam >> 8) & 0xFF) as u8
    out[2] = (a.port >> 8) as u8
    out[3] = (a.port & 0xFF) as u8
    if a.v6 {
        for var i: usize = 0; i < 8; ++i {
            out[8 + i]  = ((a.hi >> (56 - 8 * i) as u64) & 0xFF) as u8
            out[16 + i] = ((a.lo >> (56 - 8 * i) as u64) & 0xFF) as u8
        }

        for var i: usize = 0; i < 4; ++i {
            out[24 + i] = ((a.scope >> (8 * i) as u32) & 0xFF) as u8
        }
    } else {
        for var i: usize = 0; i < 4; ++i {
            out[4 + i] = ((a.lo >> (24 - 8 * i) as u64) & 0xFF) as u8
        }
    }

    return n
}

priv fn put4(p: unsafe *u8, a: Addr) unsafe {
    for var i: usize = 0; i < 4; ++i {
        *(p + i) = ((a.lo >> (24 - 8 * i) as u64) & 0xFF) as u8
    }
}

priv fn put6(p: unsafe *u8, a: Addr) unsafe {
    for var i: usize = 0; i < 8; ++i {
        *(p + i)     = ((a.hi >> (56 - 8 * i) as u64) & 0xFF) as u8
        *(p + 8 + i) = ((a.lo >> (56 - 8 * i) as u64) & 0xFF) as u8
    }
}

priv fn get4(p: unsafe *const u8, port: u16) unsafe -> Addr {
    var a: Addr
    for var i: usize = 0; i < 4; ++i {
        a.lo = (a.lo << 8) | (*(p + i) as u64)
    }

    a.port = port
    return a
}

priv fn get6(p: unsafe *const u8, port: u16) unsafe -> Addr {
    var a: Addr
    a.v6 = true
    for var i: usize = 0; i < 8; ++i {
        a.hi = (a.hi << 8) | (*(p + i) as u64)
        a.lo = (a.lo << 8) | (*(p + 8 + i) as u64)
    }

    a.port = port
    return a
}

priv fn is_any(a: Addr) -> bool {
    return a.hi == 0 && a.lo == 0
}

// --- the firmware ------------------------------------------------------------

// What a call answers when the firmware has no such thing: no network stack,
// or boot services over.
priv fn no_stack() -> i32 {
    return cold::efi_code(efi_base::EFI_UNSUPPORTED as usize)
}

priv fn no_memory() -> i32 {
    return cold::efi_code(efi_base::EFI_OUT_OF_RESOURCES as usize)
}

priv fn invalid() -> i32 {
    return cold::invalid_input()
}

priv fn not_started() -> i32 {
    return cold::efi_code(efi_base::EFI_NOT_STARTED as usize)
}

priv inline fn failed(r: efi_base::EFI_STATUS) -> bool {
    return (r as isize) < 0
}

priv fn code_of(r: efi_base::EFI_STATUS) -> i32 {
    return cold::efi_code(r as usize)
}

// The failure a code names: sys's own conditions first, then the table.
priv fn raise(code: i32) panic(NetError!) {
    match code {
        case cold::BROKEN_PIPE_CODE {
            cold::fail_net_kind(ErrorKind::BrokenPipe, code)
        } case cold::WOULD_BLOCK_CODE {
            cold::fail_net_would_block()
        } case ADDR_NA_CODE {
            cold::fail_net_kind(ErrorKind::AddrNotAvailable, code)
        }
        default { }
    }

    cold::fail_net(code)
}

priv fn new_event(@inout ev: unsafe *void) -> i32 {
    const unsafe *b = handle::efi_boot()
    if b == &null {
        return no_stack()
    }

    const unsafe **ep                      = unsafe &ev
    var          r:   efi_base::EFI_STATUS = 0
    cold::firmware(
        fn ()|b, ep, *r| {
            *r = unsafe b->CreateEvent(0, 0, &null, &null, ep)
        },
    )

    if failed(r) {
        return code_of(r)
    }

    return 0
}

priv fn free_event(ev: unsafe *void) {
    const unsafe *b = handle::efi_boot()
    if ev != &null && b != &null {
        cold::firmware(
            fn ()|b, ev| {
                unsafe b->CloseEvent(ev)
            },
        )
    }
}

// Reads the signal off an event so the next wait on it sees the next one.
priv fn clear_event(ev: unsafe *void) {
    const unsafe *b = handle::efi_boot()
    if ev != &null && b != &null {
        cold::firmware(
            fn ()|b, ev| {
                unsafe b->CheckEvent(ev)
            },
        )
    }
}

// The protocol `g` of handle `h`; null when it has none.
priv fn handle_protocol(h: unsafe *void, g: efi_base::EFI_GUID) -> unsafe *void {
    var          guid              = g
    var          out: unsafe *void = &null
    const unsafe *b                = handle::efi_boot()
    if b == &null || h == &null {
        return &null
    }

    const unsafe *gp                         = unsafe &guid
    const unsafe **outp                      = unsafe &out
    var          r:     efi_base::EFI_STATUS = 0
    cold::firmware(
        fn ()|b, h, gp, outp, *r| {
            *r = unsafe b->HandleProtocol(h, gp, outp)
        },
    )

    if failed(r) {
        return &null
    }

    return out
}

// The handles that carry protocol `g`, in a pool block the caller frees;
// null with none.
priv fn locate(g: efi_base::EFI_GUID, @inout n: u64) -> unsafe *unsafe *void {
    var guid                       = g
    var list: unsafe *unsafe *void = &null
    var got:  cold::EfiUintn       = 0
    n = 0
    const unsafe *b = handle::efi_boot()
    if b == &null {
        return &null
    }

    const unsafe *gp                        = unsafe &guid
    const unsafe *np                        = unsafe &got
    const unsafe ***lp                      = unsafe &list
    var          r:    efi_base::EFI_STATUS = 0
    cold::firmware(
        fn ()|b, gp, np, lp, *r| {
            *r = unsafe b->LocateHandleBuffer(
                efi_spec::ByProtocol,
                gp,
                &null,
                np,
                lp,
            )
        },
    )

    if failed(r) {
        return &null
    }

    n = got
    return list
}

priv fn free_pool(p: unsafe *void) {
    const unsafe *b = handle::efi_boot()
    if p != &null && b != &null {
        cold::firmware(
            fn ()|b, p| {
                unsafe b->FreePool(p)
            },
        )
    }
}

// --- interfaces --------------------------------------------------------------

priv fn sb_guid(v6: bool, dgram: bool) -> efi_base::EFI_GUID {
    if dgram {
        return if v6 => u6::EFI_UDP6_SERVICE_BINDING_PROTOCOL_GUID
               else => u4::EFI_UDP4_SERVICE_BINDING_PROTOCOL_GUID
    }

    return if v6 => t6::EFI_TCP6_SERVICE_BINDING_PROTOCOL_GUID
           else => t4::EFI_TCP4_SERVICE_BINDING_PROTOCOL_GUID
}

priv fn proto_guid(v6: bool, dgram: bool) -> efi_base::EFI_GUID {
    if dgram {
        return if v6 => u6::EFI_UDP6_PROTOCOL_GUID else => u4::EFI_UDP4_PROTOCOL_GUID
    }

    return if v6 => t6::EFI_TCP6_PROTOCOL_GUID else => t4::EFI_TCP4_PROTOCOL_GUID
}

// What a network interface's IP4 Config2 (IP6 Config with `v6`; the two
// protocols' GetData match) says of data type `kind`, in a buffer the call
// sizes from the firmware's own answer (EFI_BUFFER_TOO_SMALL names the size).
// The buffer, to be freed with free_raw(.., *cap, 8); null when the data is
// not there.
priv fn config_data(cp:         unsafe *void,
                    v6:         bool,
                    kind:       u32,
                    @inout cap: usize,
                    @inout got: usize) unsafe -> unsafe *u8 {
    var buf: unsafe *u8 = &null
    cap = 0
    got = 0
    for var round: i32 = 0; round < 4; ++round {
        var          size: cold::EfiUintn       = cap as cold::EfiUintn
        const unsafe *sp                        = unsafe &size
        const unsafe *bp                        = unsafe (buf as unsafe *void)
        var          r:    efi_base::EFI_STATUS = 0
        if v6 {
            const unsafe *p6 = (cp as unsafe *efi_misc::EFI_IP6_CONFIG_PROTOCOL)
            const        k6  = kind as efi_misc::EFI_IP6_CONFIG_DATA_TYPE
            cold::firmware(
                fn ()|p6, k6, sp, bp, *r| {
                    *r = unsafe p6->GetData(p6, k6, sp, bp)
                },
            )
        } else {
            const unsafe *p4 = (cp as unsafe *cfg2::EFI_IP4_CONFIG2_PROTOCOL)
            const        k4  = kind as cfg2::EFI_IP4_CONFIG2_DATA_TYPE
            cold::firmware(
                fn ()|p4, k4, sp, bp, *r| {
                    *r = unsafe p4->GetData(p4, k4, sp, bp)
                },
            )
        }

        if !failed(r) {
            got = size as usize
            return buf
        }

        if r != efi_base::EFI_BUFFER_TOO_SMALL || (size as usize) <= cap {
            break
        }

        if buf != &null {
            @free(size: cap, align: 8) buf
        }

        cap = size as usize
        buf = @alloc(size: cap, align: 8)
        if buf == &null {
            cap = 0
            return &null
        }
    }

    if buf != &null {
        @free(size: cap, align: 8) buf
    }

    cap = 0
    return &null
}

// The IPv4 station address and mask of a network interface; 0 for either
// when it has none or no configuration protocol.
priv fn station_of(nic: unsafe *void, @inout mask: u32) -> u32 {
    mask = 0
    const unsafe *cp = unsafe (handle_protocol(nic, cfg2::EFI_IP4_CONFIG2_PROTOCOL_GUID) as unsafe *cfg2::EFI_IP4_CONFIG2_PROTOCOL)
    if cp == &null {
        return 0
    }

    var cap: usize = 0
    var got: usize = 0
    const unsafe *buf = unsafe config_data(
        unsafe (cp as unsafe *void),
        false,
        cfg2::Ip4Config2DataTypeInterfaceInfo as u32,
        &cap,
        &got,
    )

    if buf == &null {
        return 0
    }

    var ip: u32 = 0
    unsafe {
        const unsafe *info = (buf as unsafe *cfg2::EFI_IP4_CONFIG2_INTERFACE_INFO)
        for var i: usize = 0; i < 4; ++i {
            ip   = (ip << 8) | (info->StationAddress.Addr[i] as u32)
            mask = (mask << 8) | (info->SubnetMask.Addr[i] as u32)
        }

        @free(size: cap, align: 8) buf
    }

    return ip
}

// One step of waiting for an interface's configuration: false once DHCP_NS
// has gone by since `start`.
priv fn config_wait(start: u64) -> bool {
    if time::monotonic_ns() - start >= DHCP_NS {
        return false
    }

    var none: unsafe *void = &null
    sock::wait_events(unsafe &none, 0, 50000000)
    return true
}

// Waits for an interface's DHCP to give it an address; the address, or 0.
// The interface is left alone when it was set up by hand (the policy is
// static and a manual address is stored): the policy is kept across resets,
// so changing it would change the machine's configuration for good. An
// interface on the static policy with no manual address is taken as not
// configured, and is asked for DHCP: the firmware's IP4 driver makes the
// same change itself when an instance that uses the default address is
// configured on such an interface.
priv fn dhcp(nic: unsafe *void, @inout mask: u32) -> u32 {
    const unsafe *cp = unsafe (handle_protocol(nic, cfg2::EFI_IP4_CONFIG2_PROTOCOL_GUID) as unsafe *cfg2::EFI_IP4_CONFIG2_PROTOCOL)
    if cp == &null {
        return 0
    }

    var cap:     usize = 0
    var got:     usize = 0
    var dhcp_now       = false
    unsafe {
        const unsafe *pol = config_data(
            (cp as unsafe *void),
            false,
            cfg2::Ip4Config2DataTypePolicy as u32,
            &cap,
            &got,
        )

        if pol != &null {
            dhcp_now = *(pol as unsafe *u32) == (cfg2::Ip4Config2PolicyDhcp as u32)
            @free(size: cap, align: 8) pol
        }

        if !dhcp_now {
            const unsafe *man = config_data(
                (cp as unsafe *void),
                false,
                cfg2::Ip4Config2DataTypeManualAddress as u32,
                &cap,
                &got,
            )

            if man != &null {
                @free(size: cap, align: 8) man
                if got != 0 {
                    return 0
                }
            }
        }
    }

    if !dhcp_now {
        var          policy: u32                  = cfg2::Ip4Config2PolicyDhcp as u32
        const unsafe *pp                          = unsafe (&policy as unsafe *void)
        var          r:      efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|cp, pp, *r| {
                *r = unsafe cp->SetData(
                    cp,
                    cfg2::Ip4Config2DataTypePolicy,
                    4,
                    pp,
                )
            },
        )

        // EFI_NOT_READY: the configuration is under way
        if failed(r) && r != efi_base::EFI_NOT_READY {
            return 0
        }
    }

    const start = time::monotonic_ns()
    loop {
        const ip = station_of(nic, &mask)
        if ip != 0 {
            return ip
        }

        if !config_wait(start) {
            return 0
        }
    }
}

// Whether IP6 Config reports an address of the interface beyond its
// link-local one.
priv fn global6(cp: unsafe *efi_misc::EFI_IP6_CONFIG_PROTOCOL) -> bool {
    var cap:  usize = 0
    var got:  usize = 0
    var found       = false
    unsafe {
        const unsafe *buf = config_data(
            (cp as unsafe *void),
            true,
            efi_misc::Ip6ConfigDataTypeInterfaceInfo as u32,
            &cap,
            &got,
        )

        if buf == &null {
            return false
        }

        const unsafe *info = (buf as unsafe *efi_misc::EFI_IP6_CONFIG_INTERFACE_INFO)
        for var i: u32 = 0; i < info->AddressInfoCount; ++i {
            const unsafe *a = info->AddressInfo + i as usize
            const        b0 = a->Address.Addr[0]
            const        b1 = a->Address.Addr[1]
            // fe80::/10 is link-local, every interface has one
            if !(b0 == 0xFE && (b1 & 0xC0) == 0x80) {
                found = true
            }
        }

        @free(size: cap, align: 8) buf
    }

    return found
}

// Whether an interface has, or gets within DHCP_NS, an IPv6 address beyond
// its link-local one. IP6 Config's policy starts as manual, under which
// router advertisements configure nothing; an interface on the manual
// policy with no manual address is switched to automatic, as the firmware's
// own IPv6 boot paths do, and the change is kept across resets as IPv4's
// is. One with manual addresses is left alone. An interface without IP6
// Config is used as it is.
priv fn auto6(nic: unsafe *void) -> bool {
    const unsafe *cp = unsafe (handle_protocol(nic, efi_misc::EFI_IP6_CONFIG_PROTOCOL_GUID) as unsafe *efi_misc::EFI_IP6_CONFIG_PROTOCOL)
    if cp == &null {
        return true
    }

    if global6(cp) {
        return true
    }

    var cap:    usize = 0
    var got:    usize = 0
    var is_auto       = false
    unsafe {
        const unsafe *pol = config_data(
            (cp as unsafe *void),
            true,
            efi_misc::Ip6ConfigDataTypePolicy as u32,
            &cap,
            &got,
        )

        if pol != &null {
            is_auto = *(pol as unsafe *u32) == (efi_misc::Ip6ConfigPolicyAutomatic as u32)
            @free(size: cap, align: 8) pol
        }

        if !is_auto {
            const unsafe *man = config_data(
                (cp as unsafe *void),
                true,
                efi_misc::Ip6ConfigDataTypeManualAddress as u32,
                &cap,
                &got,
            )

            if man != &null {
                @free(size: cap, align: 8) man
                if got != 0 {
                    return false
                }
            }
        }
    }

    if !is_auto {
        var          policy: u32                  = efi_misc::Ip6ConfigPolicyAutomatic as u32
        const unsafe *pp                          = unsafe (&policy as unsafe *void)
        var          r:      efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|cp, pp, *r| {
                *r = unsafe cp->SetData(
                    cp,
                    efi_misc::Ip6ConfigDataTypePolicy,
                    4,
                    pp,
                )
            },
        )

        // EFI_NOT_READY: the configuration is under way
        if failed(r) && r != efi_base::EFI_NOT_READY {
            return false
        }
    }

    const start = time::monotonic_ns()
    loop {
        if global6(cp) {
            return true
        }

        if !config_wait(start) {
            return false
        }
    }
}

// The interface a socket or a lookup uses: with a local IPv4 address `want`,
// the one that has it; else the first with an address, else the first after
// DHCP. IPv6 takes the first, once it has an address beyond its link-local
// one (auto6).
priv fn pick_nic(v6:          bool,
                 g:           efi_base::EFI_GUID,
                 want:        u32,
                 @inout nic:  unsafe *void,
                 @inout mask: u32) -> i32 {
    var          n:     u64 = 0
    const unsafe **list     = locate(g, &n)
    if list == &null || n == 0 {
        free_pool(unsafe (list as unsafe *void))
        return no_stack()
    }

    var chosen: unsafe *void = &null
    var cmask:  u32          = 0
    unsafe {
        if v6 {
            if auto6(*list) {
                chosen = *list
            }
        } else {
            var first: unsafe *void = &null
            for var i: u64 = 0; i < n; ++i {
                const unsafe *cand     = *(list + i)
                var          m:    u32 = 0
                const        ip        = station_of(cand, &m)
                if first == &null {
                    first = cand
                }

                if want != 0 {
                    if ip == want {
                        chosen = cand
                        cmask  = m
                        break
                    }
                } else if ip != 0 && chosen == &null {
                    chosen = cand
                    cmask  = m
                }
            }

            if chosen == &null && want == 0 && first != &null {
                if dhcp(first, &cmask) != 0 {
                    chosen = first
                }
            }
        }
    }

    free_pool(unsafe (list as unsafe *void))
    if chosen == &null {
        // no interface has the address asked for: not available; one with
        // no address at all (EFI_NO_MAPPING): no network to send into
        if want != 0 {
            return ADDR_NA_CODE
        }

        return cold::efi_code(efi_base::EFI_NO_MAPPING as usize)
    }

    nic  = chosen
    mask = cmask
    return 0
}

// --- the record --------------------------------------------------------------

priv inline fn sock_of(h: isize) -> unsafe *Sock {
    return unsafe ((((h & ~(3 as isize)) as usize)) as unsafe *Sock)
}

// A handle that is not one of ours is a caller's bug, as a bad descriptor is
// on a hosted target.
priv fn live(h: isize) -> unsafe *Sock {
    if !sock::is_sock(h) {
        crash!("sys: a call was given a handle that is not open")
    }

    const unsafe *s = sock_of(h)
    unsafe {
        if s->tag != TAG {
            crash!("sys: a call was given a handle that is not open")
        }
    }

    return s
}

priv inline fn handle_of(s: unsafe *Sock) -> isize {
    return ((s as usize) | 2) as isize
}

// Records are never returned to the heap: a closed one goes on this list
// and the next socket takes it, so a stale handle reads a record that is
// still there (tag 0 while it waits, a crash for a caller's bug) and never
// freed memory.
priv static free_socks: unsafe *Sock = &null
priv static free_lock:  u32          = 0
priv static leaked_n:   usize        = 0

priv fn lock_free() {
    var none: unsafe *void = &null
    loop {
        var z: u32 = 0
        if __builtin_atomic_cas(
            &free_lock,
            &z,
            1,
            false,
            MemoryOrder::Acquire,
            MemoryOrder::Relaxed,
        ) {
            return
        }

        sock::wait_events(unsafe &none, 0, 0)
    }
}

priv fn unlock_free() {
    __builtin_atomic_store(&free_lock, 0, MemoryOrder::Release)
}

/// How many sockets were left allocated, with their child and events,
/// because the firmware would not reset their instance: it may still hold
/// their tokens and buffers, so nothing of them is freed.
pub fn leaked() -> usize {
    return leaked_n
}

// A zeroed record; null when the heap has no room.
priv fn alloc_sock(v6: bool, dgram: bool) -> unsafe *Sock {
    var p: unsafe *u8 = &null
    lock_free()
    unsafe {
        if free_socks != &null {
            p          = (free_socks as unsafe *u8)
            free_socks = free_socks->next_free
        }
    }

    unlock_free()
    if p == &null {
        p = @alloc(size: sizeof Sock, align: 16)
    }

    if p == &null {
        return &null
    }

    unsafe {
        zero(p, sizeof Sock)
        const unsafe *s = (p as unsafe *Sock)
        s->tag       = TAG
        s->v6        = v6
        s->dgram     = dgram
        s->linger    = -1
        s->head.step = step
        s->head.drop = drop_head
        return s
    }
}

// The record's buffers go back to the heap; the record waits for the next
// socket.
priv fn free_sock(s: unsafe *Sock) unsafe {
    if s->rx_buf != &null {
        @free(size: s->rx_cap, align: 8) s->rx_buf
        s->rx_buf = &null
    }

    if s->tx_buf != &null {
        @free(size: s->tx_cap, align: 8) s->tx_buf
        s->tx_buf = &null
    }

    s->tag = 0
    lock_free()
    s->next_free = free_socks
    free_socks   = s
    unlock_free()
}

// A call's hold on a socket: its handle must be open, and a close waits for
// every hold to end before it takes the record down.
priv class Use {
    priv var _s: unsafe *Sock = &null

    priv fn Use(self, h: isize) {
        const unsafe *p = live(h)
        unsafe {
            __builtin_atomic_fetch_add(&p->users, 1, MemoryOrder::AcqRel)
            if __builtin_atomic_load(&p->closing, MemoryOrder::Acquire) != 0 {
                __builtin_atomic_fetch_sub(&p->users, 1, MemoryOrder::AcqRel)
                crash!("sys: a call was given a handle that is not open")
            }
        }

        self._s = p
    }

    @copy fn Use(self, const other: Self) = delete
    @move fn Use(self, other: Self) = delete

    pub fn sock(self) -> unsafe *Sock {
        return self._s
    }

    pub fn op finally(self) {
        unsafe {
            __builtin_atomic_fetch_sub(&self._s->users, 1, MemoryOrder::AcqRel)
        }
    }
}

/// A new socket: a stream when `dgram` is false, over IPv6 when `v6`. No
/// firmware call is made until the socket needs an interface. Raises
/// `OutOfMemory` when the heap has no room.
pub fn open(v6: bool, dgram: bool) panic(NetError!) -> isize {
    const unsafe *s = alloc_sock(v6, dgram)
    if s == &null {
        raise(no_memory())
    }

    return handle_of(s)
}

// Makes a child of the interface's service binding `sbg` and gets its
// protocol `pg`; the binding, the child and the protocol, and the code.
priv fn child_of(nic:          unsafe *void,
                 sbg:          efi_base::EFI_GUID,
                 pg:           efi_base::EFI_GUID,
                 @inout sbp:   unsafe *void,
                 @inout child: unsafe *void,
                 @inout proto: unsafe *void) -> i32 {
    sbp = handle_protocol(nic, sbg)
    if sbp == &null {
        return no_stack()
    }

    const unsafe *bp = unsafe (sbp as unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL)
    var          made: unsafe *void         = &null
    const unsafe **cp                       = unsafe &made
    var          r:    efi_base::EFI_STATUS = 0
    cold::firmware(
        fn ()|bp, cp, *r| {
            *r = unsafe bp->CreateChild(bp, cp)
        },
    )

    if failed(r) {
        return code_of(r)
    }

    child = made
    proto = handle_protocol(made, pg)
    if proto == &null {
        destroy_raw(sbp, made)
        child = &null
        return no_stack()
    }

    return 0
}

priv fn destroy_raw(sbp: unsafe *void, child: unsafe *void) {
    if child != &null && sbp != &null && handle::efi_boot() != &null {
        const unsafe *bp = unsafe (sbp as unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL)
        cold::firmware(
            fn ()|bp, child| {
                unsafe bp->DestroyChild(bp, child)
            },
        )
    }
}

priv fn make_child(s: unsafe *Sock) unsafe -> i32 {
    if s->child != &null {
        return 0
    }

    return child_of(
        s->nic,
        sb_guid(s->v6, s->dgram),
        proto_guid(s->v6, s->dgram),
        &s->sb,
        &s->child,
        &s->proto,
    )
}

priv fn destroy_child(s: unsafe *Sock) unsafe {
    destroy_raw(s->sb, s->child)
    s->child = &null
    s->proto = &null
}

// The interface and the child, once.
priv fn ready(s: unsafe *Sock, want: u32) unsafe -> i32 {
    if s->nic == &null {
        const c = pick_nic(
            s->v6,
            sb_guid(s->v6, s->dgram),
            want,
            &s->nic,
            &s->mask,
        )

        if c != 0 {
            return c
        }
    }

    return make_child(s)
}

// --- the protocol calls: one function each, the family chosen inside ---------

// A configure that failed: a port in use is EFI_ACCESS_DENIED or
// EFI_ALREADY_STARTED here, and says so as one code.
priv fn configure_code(r: efi_base::EFI_STATUS) -> i32 {
    if r == efi_base::EFI_ACCESS_DENIED {
        return code_of(efi_base::EFI_ALREADY_STARTED)
    }

    return code_of(r)
}

// The control option every TCP instance is configured with. The firmware
// reads every field of an option it is given and takes a zero boolean as
// off, so the booleans carry the stack's own defaults (timestamps and window
// scaling on) and Nagle's algorithm follows set_nodelay; a zero number is the
// stack's default. TimeWaitTimeout 0 turns TIME_WAIT off, as the firmware's
// own TCP users configure it: the close token is signalled only once the
// connection is CLOSED, and TIME_WAIT would hold that back past the bound a
// close waits. EFI_TCP6_OPTION has this record's layout.
priv fn tcp_option(opt: unsafe *t4::EFI_TCP4_OPTION, nodelay: bool) unsafe {
    zero((opt as unsafe *u8), sizeof t4::EFI_TCP4_OPTION)
    opt->EnableNagle         = (!nodelay) as u8
    opt->EnableTimeStamp     = 1
    opt->EnableWindowScaling = 1
}

// Configures the child, or resets it. TCP: active or passive.
priv fn tcp_configure(s: unsafe *Sock, active: bool, reset: bool) unsafe -> efi_base::EFI_STATUS {
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        if reset {
            cold::firmware(
                fn ()|p, *r| {
                    *r = unsafe p->Configure(p, &null)
                },
            )

            return r
        }

        var cfg: t6::EFI_TCP6_CONFIG_DATA
        var opt: t6::EFI_TCP6_OPTION
        zero((unsafe &cfg as unsafe *u8), sizeof t6::EFI_TCP6_CONFIG_DATA)
        cfg.HopLimit = 64
        put6(unsafe &cfg.AccessPoint.StationAddress.Addr[0], s->local)
        cfg.AccessPoint.StationPort = s->local.port
        if active {
            put6(unsafe &cfg.AccessPoint.RemoteAddress.Addr[0], s->remote)
            cfg.AccessPoint.RemotePort = s->remote.port
            cfg.AccessPoint.ActiveFlag = 1
        }

        tcp_option(
            ((unsafe &opt as unsafe *void) as unsafe *t4::EFI_TCP4_OPTION),
            s->nodelay,
        )

        cfg.ControlOption = unsafe &opt

        const unsafe *cp = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->Configure(p, cp)
            },
        )

        return r
    }

    const unsafe *p = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
    if reset {
        cold::firmware(
            fn ()|p, *r| {
                *r = unsafe p->Configure(p, &null)
            },
        )

        return r
    }

    var cfg: t4::EFI_TCP4_CONFIG_DATA
    var opt: t4::EFI_TCP4_OPTION
    zero((unsafe &cfg as unsafe *u8), sizeof t4::EFI_TCP4_CONFIG_DATA)
    cfg.TimeToLive = 64
    // the address a socket binds to is its interface's own (pick_nic chose the interface by it), so the
    // default address is that address, and the instance needs no route of its own
    cfg.AccessPoint.UseDefaultAddress = 1
    cfg.AccessPoint.StationPort       = s->local.port
    if active {
        put4(unsafe &cfg.AccessPoint.RemoteAddress.Addr[0], s->remote)
        cfg.AccessPoint.RemotePort = s->remote.port
        cfg.AccessPoint.ActiveFlag = 1
    }

    tcp_option(unsafe &opt, s->nodelay)
    cfg.ControlOption = unsafe &opt

    const unsafe *cp = unsafe &cfg
    cold::firmware(
        fn ()|p, cp, *r| {
            *r = unsafe p->Configure(p, cp)
        },
    )

    return r
}

// UDP: a configuration with the station address and port, no remote.
priv fn udp_configure(s: unsafe *Sock, reset: bool) unsafe -> efi_base::EFI_STATUS {
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p = (s->proto as unsafe *u6::EFI_UDP6_PROTOCOL)
        if reset {
            cold::firmware(
                fn ()|p, *r| {
                    *r = unsafe p->Configure(p, &null)
                },
            )

            return r
        }

        var cfg: u6::EFI_UDP6_CONFIG_DATA
        zero((unsafe &cfg as unsafe *u8), sizeof u6::EFI_UDP6_CONFIG_DATA)
        cfg.AcceptAnyPort      = 0
        cfg.AllowDuplicatePort = s->reuse as u8
        cfg.HopLimit           = 64
        put6(unsafe &cfg.StationAddress.Addr[0], s->local)
        cfg.StationPort = s->local.port
        const unsafe *cp = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->Configure(p, cp)
            },
        )

        return r
    }

    const unsafe *p = (s->proto as unsafe *u4::EFI_UDP4_PROTOCOL)
    if reset {
        cold::firmware(
            fn ()|p, *r| {
                *r = unsafe p->Configure(p, &null)
            },
        )

        return r
    }

    var cfg: u4::EFI_UDP4_CONFIG_DATA
    zero((unsafe &cfg as unsafe *u8), sizeof u4::EFI_UDP4_CONFIG_DATA)
    cfg.AcceptAnyPort      = 0
    cfg.AllowDuplicatePort = s->reuse as u8
    cfg.TimeToLive         = 64
    cfg.UseDefaultAddress  = 1
    cfg.StationPort        = s->local.port
    const unsafe *cp = unsafe &cfg
    cold::firmware(
        fn ()|p, cp, *r| {
            *r = unsafe p->Configure(p, cp)
        },
    )

    return r
}

// What the instance is configured with now: the local address and port,
// which holds the port the stack chose for a bind to 0, and for a connected
// TCP socket the remote.
priv fn refresh(s: unsafe *Sock) unsafe {
    var r: efi_base::EFI_STATUS = 0
    if s->dgram {
        if s->v6 {
            const unsafe *p                            = (s->proto as unsafe *u6::EFI_UDP6_PROTOCOL)
            var          cfg: u6::EFI_UDP6_CONFIG_DATA
            const unsafe *cp                           = unsafe &cfg
            cold::firmware(
                fn ()|p, cp, *r| {
                    *r = unsafe p->GetModeData(p, cp, &null, &null, &null)
                },
            )

            if !failed(r) {
                s->local = get6(
                    unsafe &cfg.StationAddress.Addr[0],
                    cfg.StationPort,
                )
            }
        } else {
            const unsafe *p                            = (s->proto as unsafe *u4::EFI_UDP4_PROTOCOL)
            var          cfg: u4::EFI_UDP4_CONFIG_DATA
            const unsafe *cp                           = unsafe &cfg
            cold::firmware(
                fn ()|p, cp, *r| {
                    *r = unsafe p->GetModeData(p, cp, &null, &null, &null)
                },
            )

            if !failed(r) {
                s->local = get4(
                    unsafe &cfg.StationAddress.Addr[0],
                    cfg.StationPort,
                )
            }
        }

        return
    }

    if s->v6 {
        const unsafe *p                            = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        var          cfg: t6::EFI_TCP6_CONFIG_DATA
        const unsafe *cp                           = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->GetModeData(p, &null, cp, &null, &null, &null)
            },
        )

        if !failed(r) {
            s->local = get6(
                unsafe &cfg.AccessPoint.StationAddress.Addr[0],
                cfg.AccessPoint.StationPort,
            )

            if s->state == CONN {
                s->remote = get6(
                    unsafe &cfg.AccessPoint.RemoteAddress.Addr[0],
                    cfg.AccessPoint.RemotePort,
                )
            }
        }
    } else {
        const unsafe *p                            = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        var          cfg: t4::EFI_TCP4_CONFIG_DATA
        const unsafe *cp                           = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->GetModeData(p, &null, cp, &null, &null, &null)
            },
        )

        if !failed(r) {
            s->local = get4(
                unsafe &cfg.AccessPoint.StationAddress.Addr[0],
                cfg.AccessPoint.StationPort,
            )

            if s->state == CONN {
                s->remote = get4(
                    unsafe &cfg.AccessPoint.RemoteAddress.Addr[0],
                    cfg.AccessPoint.RemotePort,
                )
            }
        }
    }
}

// The event of a direction, made on first use; its code.
priv fn event_of(s: unsafe *Sock, write: bool, @inout ev: unsafe *void) unsafe -> i32 {
    if write {
        if s->ev_wr == &null {
            const c = new_event(&s->ev_wr)
            if c != 0 {
                return c
            }
        }

        ev = s->ev_wr
        return 0
    }

    if s->ev_rd == &null {
        const c = new_event(&s->ev_rd)
        if c != 0 {
            return c
        }
    }

    ev = s->ev_rd
    return 0
}

// The status the firmware has put in a token, PENDING while the operation
// is under way.
priv fn status_of(tok: unsafe *t4::EFI_TCP4_COMPLETION_TOKEN) unsafe -> efi_base::EFI_STATUS {
    return tok->Status
}

// Ends a direction's operation: its event is read clear, the head no longer
// offers it, and the direction is free.
priv fn settle(s: unsafe *Sock, write: bool) unsafe {
    if write {
        clear_event(s->ev_wr)
        s->head.events[1] = &null
        s->wr_busy        = false
    } else {
        clear_event(s->ev_rd)
        s->head.events[0] = &null
        s->rd_busy        = false
    }
}

// --- bind, listen, connect, accept --------------------------------------------

/// Gives the socket the local address `addr` (sockaddr bytes). A stream
/// keeps it until `listen` or `connect` configure the firmware's instance; a
/// datagram socket is configured now, so a port in use shows here.
pub fn bind(h: isize, addr: [const u8;]) panic(NetError!) {
    var          g       = Use(h)
    const unsafe *s      = g.sock()
    var          a: Addr
    if !from_bytes(addr, &a) {
        raise(invalid())
    }

    unsafe {
        if s->state != NEW {
            raise(code_of(efi_base::EFI_ALREADY_STARTED))
        }

        if a.v6 != s->v6 {
            raise(invalid())
        }

        s->local = a
        if s->dgram {
            var c = ready(s, if s->v6 => 0 as u32 else => a.lo as u32)
            if c == 0 {
                const r = udp_configure(s, false)
                if failed(r) {
                    c = configure_code(r)
                }
            }

            if c != 0 {
                raise(c)
            }

            refresh(s)
        }

        s->state = BOUND
    }
}

/// Makes the stream socket accept connections. The queue of connections
/// waiting is the firmware's own, whatever `backlog` says.
pub fn listen(h: isize, backlog: i32) panic(NetError!) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        if s->dgram {
            raise(cold::efi_code(efi_base::EFI_UNSUPPORTED as usize))
        }

        var c = ready(s, if s->v6 => 0 as u32 else => s->local.lo as u32)
        if c == 0 {
            const r = tcp_configure(s, false, false)
            if failed(r) {
                c = configure_code(r)
            }
        }

        if c != 0 {
            raise(c)
        }

        refresh(s)
        s->state = LISTEN
    }
}

// Starts a connect and returns once the firmware has the request.
priv fn connect_start(s: unsafe *Sock) unsafe -> i32 {
    var ev: unsafe *void = &null
    var c                = event_of(s, true, &ev)
    if c != 0 {
        return c
    }

    s->ctl_tok.CompletionToken.Event  = ev
    s->ctl_tok.CompletionToken.Status = PENDING
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->ctl_tok as unsafe *t6::EFI_TCP6_CONNECTION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Connect(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        const unsafe *tp = (unsafe &s->ctl_tok as unsafe *t4::EFI_TCP4_CONNECTION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Connect(p, tp)
            },
        )
    }

    if failed(r) {
        return code_of(r)
    }

    s->wr_busy        = true
    s->head.events[1] = ev
    return 0
}

// Starts an accept.
priv fn accept_start(s: unsafe *Sock) unsafe -> i32 {
    var   ev: unsafe *void = &null
    const c                = event_of(s, false, &ev)
    if c != 0 {
        return c
    }

    s->ctl_tok.CompletionToken.Event  = ev
    s->ctl_tok.CompletionToken.Status = PENDING
    s->ctl_tok.NewChildHandle         = &null
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->ctl_tok as unsafe *t6::EFI_TCP6_LISTEN_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Accept(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        const unsafe *tp = unsafe &s->ctl_tok
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Accept(p, tp)
            },
        )
    }

    if failed(r) {
        return code_of(r)
    }

    s->rd_busy        = true
    s->head.events[0] = ev
    return 0
}

// One try at a connect to the sockaddr bytes `to`: 0 once connected, WAIT
// while the handshake is under way, the code negated for a failure. The
// connect and the accept of one stream share a token (a stream is active or
// passive), told apart by the direction each holds.
priv fn connect_try(s: unsafe *Sock, to: [const u8;]) unsafe -> isize {
    if !s->wr_busy {
        if s->state == CONN {
            return 0
        }

        if s->state == LISTEN || s->dgram {
            return -(code_of(efi_base::EFI_ALREADY_STARTED) as isize)
        }

        // a closed stream cannot be connected again: its close token may
        // still be the firmware's
        if s->state == CLOSED {
            return -(invalid() as isize)
        }

        if !from_bytes(to, &s->remote) || s->remote.v6 != s->v6 {
            return -(invalid() as isize)
        }

        var c = ready(s, if s->v6 => 0 as u32 else => s->local.lo as u32)
        if c == 0 {
            // a connect starts from an instance that is not configured
            tcp_configure(s, false, true)
            const r = tcp_configure(s, true, false)
            if failed(r) {
                c = configure_code(r)
            }
        }

        if c == 0 {
            c = connect_start(s)
        }

        if c != 0 {
            return -(c as isize)
        }
    }

    const st = status_of(unsafe &s->ctl_tok.CompletionToken)
    if st == PENDING {
        return sock::WAIT
    }

    settle(s, true)
    if failed(st) {
        return -(code_of(st) as isize)
    }

    s->state = CONN
    refresh(s)
    return 0
}

// An accepted connection becomes a socket of its own; its handle, or the
// code negated.
priv fn adopt_child(s: unsafe *Sock, child: unsafe *void) unsafe -> isize {
    const unsafe *n = alloc_sock(s->v6, false)
    if n == &null {
        return -(no_memory() as isize)
    }

    n->nic   = s->nic
    n->sb    = s->sb
    n->child = child
    n->mask  = s->mask
    n->proto = handle_protocol(child, proto_guid(s->v6, false))
    if n->proto == &null {
        destroy_child(n)
        free_sock(n)
        return -(no_stack() as isize)
    }

    n->state = CONN
    refresh(n)
    return handle_of(n)
}

priv fn accept_try(s:       unsafe *Sock,
                   at:      unsafe *u8,
                   n:       usize,
                   alen:    unsafe *u32,
                   newsock: unsafe *isize) unsafe -> isize {
    if s->state != LISTEN {
        return -(not_started() as isize)
    }

    if !s->rd_busy {
        const c = accept_start(s)
        if c != 0 {
            return -(c as isize)
        }
    }

    const st = status_of(unsafe &s->ctl_tok.CompletionToken)
    if st == PENDING {
        return sock::WAIT
    }

    settle(s, false)
    if failed(st) {
        return -(code_of(st) as isize)
    }

    const hn = adopt_child(s, s->ctl_tok.NewChildHandle)
    if hn < 0 {
        return hn
    }

    if newsock != &null {
        *newsock = hn
    }

    const unsafe *ns        = sock_of(hn)
    var          len: usize = 0
    if at != &null && n >= 28 {
        const out: [u8;] = unsafe Slice<u8>(at, n)
        len = to_bytes(ns->remote, out)
    }

    if alen != &null {
        *alen = len as u32
    }

    return len as isize
}

// --- send and receive --------------------------------------------------------

// A buffer of at least `need` bytes in `*p`, replaced when too small; false
// when the heap has no room.
priv fn room(p: unsafe *unsafe *u8, cap: unsafe *usize, need: usize) unsafe -> bool {
    if *cap >= need {
        return true
    }

    if *p != &null {
        @free(size: *cap, align: 8) *p
        *p   = &null
        *cap = 0
    }

    const unsafe *n = @alloc(size: need, align: 8)
    if n == &null {
        return false
    }

    *p   = n
    *cap = need
    return true
}

// Starts a stream receive into the record's own buffer.
priv fn tcp_rx_start(s: unsafe *Sock) unsafe -> i32 {
    if !room(unsafe &s->rx_buf, unsafe &s->rx_cap, RX_CAP) {
        return no_memory()
    }

    var   ev: unsafe *void = &null
    const c                = event_of(s, false, &ev)
    if c != 0 {
        return c
    }

    s->rxd.UrgentFlag                                     = 0
    s->rxd.DataLength                                     = RX_CAP as u32
    s->rxd.FragmentCount                                  = 1
    s->rxd.FragmentTable[0].FragmentLength                = RX_CAP as u32
    s->rxd.FragmentTable[0].FragmentBuffer                = (s->rx_buf as unsafe *void)
    s->rx_tok.CompletionToken.Event                       = ev
    s->rx_tok.CompletionToken.Status                      = PENDING
    *((unsafe &s->rx_tok.Packet) as unsafe *unsafe *void) = (unsafe &s->rxd) as unsafe *void
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->rx_tok as unsafe *t6::EFI_TCP6_IO_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Receive(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        const unsafe *tp = unsafe &s->rx_tok
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Receive(p, tp)
            },
        )
    }

    if failed(r) {
        return code_of(r)
    }

    s->rd_busy        = true
    s->head.events[0] = ev
    return 0
}

// Starts a datagram receive: the firmware gives its own buffer.
priv fn udp_rx_start(s: unsafe *Sock) unsafe -> i32 {
    var   ev: unsafe *void = &null
    const c                = event_of(s, false, &ev)
    if c != 0 {
        return c
    }

    s->rx_tok.CompletionToken.Event                       = ev
    s->rx_tok.CompletionToken.Status                      = PENDING
    *((unsafe &s->rx_tok.Packet) as unsafe *unsafe *void) = &null
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *u6::EFI_UDP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->rx_tok as unsafe *u6::EFI_UDP6_COMPLETION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Receive(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *u4::EFI_UDP4_PROTOCOL)
        const unsafe *tp = (unsafe &s->rx_tok as unsafe *u4::EFI_UDP4_COMPLETION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Receive(p, tp)
            },
        )
    }

    if failed(r) {
        return code_of(r)
    }

    s->rd_busy        = true
    s->head.events[0] = ev
    return 0
}

// Copies the fragments of a received datagram into the record's buffer;
// false when the heap has no room.
priv fn udp_rx_copy(s:     unsafe *Sock,
                    frags: unsafe *u4::EFI_UDP4_FRAGMENT_DATA,
                    count: u32,
                    len:   usize) unsafe -> bool {
    if !room(unsafe &s->rx_buf, unsafe &s->rx_cap, len + 1) {
        return false
    }

    var at: usize = 0
    for var i: u32 = 0; i < count; ++i {
        const unsafe *f   = frags + i
        const unsafe *src = (f->FragmentBuffer as unsafe *u8)
        for var k: usize = 0; k < f->FragmentLength as usize && at < len; ++k {
            *(s->rx_buf + at) = *(src + k)
            ++at
        }
    }

    return true
}

// Takes a finished datagram receive into the record's buffer and hands the
// firmware's back; its code.
priv fn udp_rx_take(s: unsafe *Sock) unsafe -> i32 {
    var len:     usize        = 0
    var from:    Addr
    var recycle: unsafe *void = &null
    var ok                    = true
    if s->v6 {
        const unsafe *d = *((unsafe &s->rx_tok.Packet) as unsafe *unsafe *u6::EFI_UDP6_RECEIVE_DATA)
        len = d->DataLength as usize
        from = get6(
            unsafe &d->UdpSession.SourceAddress.Addr[0],
            d->UdpSession.SourcePort,
        )

        recycle = d->RecycleSignal
        // the v6 fragment record is the v4 one's layout: a length, a pointer
        ok = udp_rx_copy(
            s,
            (unsafe &d->FragmentTable[0]) as unsafe *u4::EFI_UDP4_FRAGMENT_DATA,
            d->FragmentCount,
            len,
        )
    } else {
        const unsafe *d = *((unsafe &s->rx_tok.Packet) as unsafe *unsafe *u4::EFI_UDP4_RECEIVE_DATA)
        len = d->DataLength as usize
        from = get4(
            unsafe &d->UdpSession.SourceAddress.Addr[0],
            d->UdpSession.SourcePort,
        )

        recycle = d->RecycleSignal
        ok = udp_rx_copy(s, unsafe &d->FragmentTable[0], d->FragmentCount, len)
    }

    // the driver reuses its buffer once this event is signaled
    const unsafe *b = handle::efi_boot()
    if recycle != &null && b != &null {
        cold::firmware(
            fn ()|b, recycle| {
                unsafe b->SignalEvent(recycle)
            },
        )
    }

    if !ok {
        return no_memory()
    }

    s->rx_len  = len
    s->rx_off  = 0
    s->rx_from = from
    return 0
}

// Hands `n` bytes of what the record holds to the caller; a datagram is one
// read, and what does not fit is dropped.
priv fn take_rx(s: unsafe *Sock, at: unsafe *u8, n: usize, from: unsafe *Addr) unsafe -> isize {
    const have = s->rx_len - s->rx_off
    const take = if have < n => have else => n
    for var i: usize = 0; i < take; ++i {
        *(at + i) = *(s->rx_buf + s->rx_off + i)
    }

    if from != &null {
        *from = s->rx_from
    }

    if s->dgram {
        s->rx_len = 0
        s->rx_off = 0
    } else {
        s->rx_off += take
        if s->rx_off >= s->rx_len {
            s->rx_off = 0
            s->rx_len = 0
        }
    }

    return take as isize
}

// A datagram socket that was never bound gets an interface, a child and an
// ephemeral port the first time it is used.
priv fn dgram_ready(s: unsafe *Sock) unsafe -> i32 {
    if s->state != NEW {
        return 0
    }

    var c = ready(s, 0)
    if c == 0 {
        const r = udp_configure(s, false)
        if failed(r) {
            c = configure_code(r)
        }
    }

    if c != 0 {
        return c
    }

    refresh(s)
    s->state = BOUND
    return 0
}

// One try at a receive, into `at` for `n` bytes; `from` gets a datagram's
// sender. What the record holds comes first; then the operation in flight,
// started if there is none. Bytes, 0 at the end of a stream, WAIT, or the
// code negated.
priv fn recv_try(s: unsafe *Sock, at: unsafe *u8, n: usize, from: unsafe *Addr) unsafe -> isize {
    if s->dgram {
        const c = dgram_ready(s)
        if c != 0 {
            return -(c as isize)
        }
    } else if s->state != CONN {
        return -(not_started() as isize)
    }

    loop {
        if s->rx_off < s->rx_len {
            return take_rx(s, at, n, from)
        }

        if s->rx_err != 0 {
            const c = s->rx_err
            s->rx_err = 0
            s->rx_eof = true
            return -(c as isize)
        }

        if s->rx_eof {
            return 0
        }

        if !s->rd_busy {
            const c = if s->dgram => udp_rx_start(s) else => tcp_rx_start(s)
            if c != 0 {
                return -(c as isize)
            }
        }

        const st = status_of(unsafe &s->rx_tok.CompletionToken)
        if st == PENDING {
            return sock::WAIT
        }

        settle(s, false)
        if failed(st) {
            if st == efi_base::EFI_CONNECTION_FIN {
                s->rx_eof = true
            } else {
                s->rx_err = code_of(st)
            }

            continue
        }

        if s->dgram {
            const c = udp_rx_take(s)
            if c != 0 {
                return -(c as isize)
            }

            // an empty datagram is a read of 0 that is not the end
            if s->rx_len == 0 {
                if from != &null {
                    *from = s->rx_from
                }

                return 0
            }
        } else {
            s->rx_len = (s->rxd.DataLength) as usize
            s->rx_off = 0
        }
    }
}

// Whether the transmit in flight has finished; its failure is kept for the
// next send, once.
priv fn tx_reap(s: unsafe *Sock) unsafe -> bool {
    if !s->wr_busy {
        return true
    }

    const st = status_of(unsafe &s->tx_tok.CompletionToken)
    if st == PENDING {
        return false
    }

    settle(s, true)
    if failed(st) && s->tx_err == 0 {
        // a peer that is gone, as a send to it says
        if st == efi_base::EFI_CONNECTION_RESET || st == efi_base::EFI_CONNECTION_FIN {
            s->tx_err = cold::BROKEN_PIPE_CODE
        } else {
            s->tx_err = code_of(st)
        }
    }

    return true
}

// A send's own failure as the call reports it.
priv fn send_code(r: efi_base::EFI_STATUS) -> i32 {
    if r == efi_base::EFI_CONNECTION_RESET || r == efi_base::EFI_CONNECTION_FIN {
        return cold::BROKEN_PIPE_CODE
    }

    return code_of(r)
}

// One try at a send on a stream: queued whole up to the buffer's size.
priv fn send_try(s: unsafe *Sock, at: unsafe *const u8, n: usize) unsafe -> isize {
    if s->state != CONN {
        return -(not_started() as isize)
    }

    if !tx_reap(s) {
        return sock::WAIT
    }

    if s->tx_err != 0 {
        const c = s->tx_err
        s->tx_err = 0
        return -(c as isize)
    }

    if n == 0 {
        return 0
    }

    if !room(unsafe &s->tx_buf, unsafe &s->tx_cap, TX_CAP) {
        return -(no_memory() as isize)
    }

    var   ev: unsafe *void = &null
    const c                = event_of(s, true, &ev)
    if c != 0 {
        return -(c as isize)
    }

    const take = if n < TX_CAP => n else => TX_CAP
    for var i: usize = 0; i < take; ++i {
        *(s->tx_buf + i) = *(at + i)
    }

    s->txd.Push                                           = 1
    s->txd.Urgent                                         = 0
    s->txd.DataLength                                     = take as u32
    s->txd.FragmentCount                                  = 1
    s->txd.FragmentTable[0].FragmentLength                = take as u32
    s->txd.FragmentTable[0].FragmentBuffer                = (s->tx_buf as unsafe *void)
    s->tx_tok.CompletionToken.Event                       = ev
    s->tx_tok.CompletionToken.Status                      = PENDING
    *((unsafe &s->tx_tok.Packet) as unsafe *unsafe *void) = (unsafe &s->txd) as unsafe *void
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->tx_tok as unsafe *t6::EFI_TCP6_IO_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Transmit(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        const unsafe *tp = unsafe &s->tx_tok
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Transmit(p, tp)
            },
        )
    }

    if failed(r) {
        return -(send_code(r) as isize)
    }

    s->wr_busy        = true
    s->head.events[1] = ev
    return take as isize
}

// One try at a datagram send to `to`: the datagram goes whole or not at all.
priv fn send_to_try(s: unsafe *Sock, at: unsafe *const u8, n: usize, to: Addr) unsafe -> isize {
    const c0 = dgram_ready(s)
    if c0 != 0 {
        return -(c0 as isize)
    }

    if !tx_reap(s) {
        return sock::WAIT
    }

    if s->tx_err != 0 {
        const c = s->tx_err
        s->tx_err = 0
        return -(c as isize)
    }

    if n > MAX_DGRAM || to.v6 != s->v6 {
        return -(invalid() as isize)
    }

    if !room(
        unsafe &s->tx_buf,
        unsafe &s->tx_cap,
        if n == 0 => 1 as usize else => n,
    ) {
        return -(no_memory() as isize)
    }

    var   ev: unsafe *void = &null
    const c                = event_of(s, true, &ev)
    if c != 0 {
        return -(c as isize)
    }

    for var i: usize = 0; i < n; ++i {
        *(s->tx_buf + i) = *(at + i)
    }

    s->tx_tok.CompletionToken.Event  = ev
    s->tx_tok.CompletionToken.Status = PENDING
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        zero((unsafe &s->ses6 as unsafe *u8), sizeof u6::EFI_UDP6_SESSION_DATA)
        put6(unsafe &s->ses6.DestinationAddress.Addr[0], to)
        s->ses6.DestinationPort                               = to.port
        s->utx6.UdpSessionData                                = unsafe &s->ses6
        s->utx6.DataLength                                    = n as u32
        s->utx6.FragmentCount                                 = 1
        s->utx6.FragmentTable[0].FragmentLength               = n as u32
        s->utx6.FragmentTable[0].FragmentBuffer               = (s->tx_buf as unsafe *void)
        *((unsafe &s->tx_tok.Packet) as unsafe *unsafe *void) = (unsafe &s->utx6) as unsafe *void
        const unsafe *p  = (s->proto as unsafe *u6::EFI_UDP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->tx_tok as unsafe *u6::EFI_UDP6_COMPLETION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Transmit(p, tp)
            },
        )
    } else {
        zero((unsafe &s->ses4 as unsafe *u8), sizeof u4::EFI_UDP4_SESSION_DATA)
        put4(unsafe &s->ses4.DestinationAddress.Addr[0], to)
        s->ses4.DestinationPort                               = to.port
        s->utx4.UdpSessionData                                = unsafe &s->ses4
        s->utx4.GatewayAddress                                = &null
        s->utx4.DataLength                                    = n as u32
        s->utx4.FragmentCount                                 = 1
        s->utx4.FragmentTable[0].FragmentLength               = n as u32
        s->utx4.FragmentTable[0].FragmentBuffer               = (s->tx_buf as unsafe *void)
        *((unsafe &s->tx_tok.Packet) as unsafe *unsafe *void) = (unsafe &s->utx4) as unsafe *void
        const unsafe *p  = (s->proto as unsafe *u4::EFI_UDP4_PROTOCOL)
        const unsafe *tp = (unsafe &s->tx_tok as unsafe *u4::EFI_UDP4_COMPLETION_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Transmit(p, tp)
            },
        )
    }

    if failed(r) {
        return -(code_of(r) as isize)
    }

    s->wr_busy        = true
    s->head.events[1] = ev
    return n as isize
}

// --- what sys::poll drives ----------------------------------------------------

// One try at the operation `what`, for sys::poll: a receive or send into or
// from the caller's bytes, an accept into the peer's room, or a connect to
// the address bytes. A stream or a connected datagram socket.
priv fn step(hd:      unsafe *sock::Head,
             what:    u8,
             at:      unsafe *u8,
             n:       usize,
             alen:    unsafe *u32,
             newsock: unsafe *isize) -> isize {
    const unsafe *s = unsafe (hd as unsafe *Sock)
    unsafe {
        match what {
            case sock::RECV {
                return recv_try(s, at, n, &null)
            } case sock::SEND {
                if s->dgram {
                    if is_any(s->remote) {
                        return -(not_started() as isize)
                    }

                    return send_to_try(s, at, n, s->remote)
                }

                return send_try(s, at, n)
            } case sock::ACCEPT {
                return accept_try(s, at, n, alen, newsock)
            }
            default { }
        }

        const b: [const u8;] = Slice<const u8>(at, n)
        return connect_try(s, b)
    }
}

// An accepted socket nobody took, closed by sys::poll.
priv fn drop_head(hd: unsafe *sock::Head) {
    try {
        close(handle_of(unsafe (hd as unsafe *Sock)))
    } catch { }
}

// --- the blocking calls --------------------------------------------------------

// A try came back with `r` (WAIT or a failure) on a direction: raises the
// failure, a would-block on a non-blocking socket, or `TimedOut` once
// `limit_ns` since `start` have passed (0: no limit); else waits for the
// direction's event and returns to be tried again.
priv fn wait_or_raise(s: unsafe *Sock, r: isize, write: bool, limit_ns: u64, start: u64) unsafe panic(NetError!) {
    // a close in another thread is waiting for this call to let go
    if __builtin_atomic_load(&s->closing, MemoryOrder::Acquire) != 0 {
        cold::fail_net_kind(
            ErrorKind::ConnectionAborted,
            code_of(efi_base::EFI_ABORTED),
        )
    }

    if r != sock::WAIT {
        raise((-r) as i32)
    }

    if s->nonblock {
        raise(cold::WOULD_BLOCK_CODE)
    }

    var left: u64 = 0
    if limit_ns != 0 {
        const used = time::monotonic_ns() - start
        if used >= limit_ns {
            raise(code_of(efi_base::EFI_TIMEOUT))
        }

        left = limit_ns - used
    }

    const unsafe *ev = s->head.events[if write => 1 else => 0]
    if ev == &null {
        return
    }

    sock::wait_events(unsafe &s->head.events[if write => 1 else => 0], 1, left)
}

/// Connects the stream socket to `to` (sockaddr bytes) and waits until it is
/// connected, refused or timed out.
pub fn connect(h: isize, to: [const u8;]) panic(NetError!) {
    var          g     = Use(h)
    const unsafe *s    = g.sock()
    const        start = time::monotonic_ns()
    unsafe {
        loop {
            const r = connect_try(s, to)
            if r == 0 {
                return
            }

            try {
                wait_or_raise(s, r, true, s->wr_to, start)
            } catch e {
                // a connect that failed or ran out of time leaves the socket
                // as it was before: no instance in use
                if s->wr_busy && !s->nonblock {
                    abort_connect(s)
                }

                panic e
            }
        }
    }
}

priv fn abort_connect(s: unsafe *Sock) unsafe {
    tcp_configure(s, false, true)
    settle(s, true)
}

/// Takes the next connection of the listening socket; `peer` gets its
/// address as sockaddr bytes (28 bytes at least), whose length goes in
/// `plen`. The new socket is blocking.
pub fn accept(h: isize, peer: [u8;], @inout plen: usize) panic(NetError!) -> isize {
    var          g           = Use(h)
    const unsafe *s          = g.sock()
    const        start       = time::monotonic_ns()
    var          ns:   isize = -1
    var          len:  u32   = 0
    unsafe {
        loop {
            const r = accept_try(
                s,
                mptr(peer),
                peer.size(),
                unsafe &len,
                unsafe &ns,
            )

            if r >= 0 {
                plen = len as usize
                return ns
            }

            wait_or_raise(s, r, false, s->rd_to, start)
        }
    }
}

/// Receives up to `buf.size()` bytes; 0 once the peer has closed.
pub fn recv(h: isize, buf: [u8;]) panic(NetError!) -> usize {
    var          g     = Use(h)
    const unsafe *s    = g.sock()
    const        start = time::monotonic_ns()
    unsafe {
        loop {
            const r = recv_try(s, mptr(buf), buf.size(), &null)
            if r >= 0 {
                return r as usize
            }

            wait_or_raise(s, r, false, s->rd_to, start)
        }
    }
}

/// Receives one datagram into `buf`; `from` gets its sender as sockaddr
/// bytes (28 at least), whose length is returned beside the size.
pub fn recv_from(h: isize, buf: [u8;], from: [u8;], @inout flen: usize) panic(NetError!) -> usize {
    var          g          = Use(h)
    const unsafe *s         = g.sock()
    const        start      = time::monotonic_ns()
    var          a:    Addr
    unsafe {
        loop {
            const r = recv_try(s, mptr(buf), buf.size(), unsafe &a)
            if r >= 0 {
                flen = to_bytes(a, from)
                return r as usize
            }

            wait_or_raise(s, r, false, s->rd_to, start)
        }
    }
}

/// Sends what the stream socket takes of `bytes` and returns how many; a
/// connected datagram socket sends `bytes` as one datagram.
pub fn send(h: isize, bytes: [const u8;]) panic(NetError!) -> usize {
    var          g     = Use(h)
    const unsafe *s    = g.sock()
    const        start = time::monotonic_ns()
    unsafe {
        loop {
            var          r:  isize = 0
            const unsafe *at       = cptr(bytes)
            if s->dgram {
                r = if is_any(s->remote) => -(not_started() as isize)
                    else => send_to_try(s, at, bytes.size(), s->remote)
            } else {
                r = send_try(s, at, bytes.size())
            }

            if r >= 0 {
                return r as usize
            }

            wait_or_raise(s, r, true, s->wr_to, start)
        }
    }
}

/// Sends `bytes` as one datagram to `to` (sockaddr bytes).
pub fn send_to(h: isize, bytes: [const u8;], to: [const u8;]) panic(NetError!) -> usize {
    var          g       = Use(h)
    const unsafe *s      = g.sock()
    var          a: Addr
    if !s->dgram || !from_bytes(to, &a) {
        raise(invalid())
    }

    const start = time::monotonic_ns()
    unsafe {
        loop {
            const r = send_to_try(s, cptr(bytes), bytes.size(), a)
            if r >= 0 {
                return r as usize
            }

            wait_or_raise(s, r, true, s->wr_to, start)
        }
    }
}

/// Connects a datagram socket: later `send` and `recv` use `to`. Nothing is
/// sent. Raises for a stream, which `connect` takes.
pub fn set_remote(h: isize, to: [const u8;]) panic(NetError!) {
    var          g       = Use(h)
    const unsafe *s      = g.sock()
    var          a: Addr
    if !s->dgram || !from_bytes(to, &a) || a.v6 != s->v6 {
        raise(invalid())
    }

    unsafe {
        s->remote = a
    }
}

/// Ends a direction: `SHUT_WRITE` and `SHUT_BOTH` close the connection
/// gracefully, since the firmware's TCP has no half-close; `SHUT_READ` only
/// marks the receive side as ended.
pub fn shutdown(h: isize, how: u8) panic(NetError!) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        if s->dgram || s->state != CONN {
            raise(code_of(efi_base::EFI_NOT_STARTED))
        }

        if how == SHUT_READ {
            s->rx_eof = true
            return
        }

        const c = close_stream(s)
        if c != 0 {
            raise(c)
        }
    }
}

// The address of the socket's own end, as sockaddr bytes in `out`.
pub fn local_addr(h: isize, out: [u8;]) panic(NetError!) -> usize {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        return to_bytes(s->local, out)
    }
}

/// The address of the other end of a connected socket.
pub fn peer_addr(h: isize, out: [u8;]) panic(NetError!) -> usize {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        if s->state != CONN || (s->dgram && is_any(s->remote)) {
            cold::fail_net_kind(ErrorKind::NotConnected, not_started())
        }

        return to_bytes(s->remote, out)
    }
}

// --- close ----------------------------------------------------------------------

// Waits at most `ns` for the direction's operation to finish.
priv fn finish_within(s: unsafe *Sock, write: bool, ns: u64) unsafe {
    const start = time::monotonic_ns()
    loop {
        if write {
            if tx_reap(s) {
                return
            }
        } else if !s->rd_busy {
            return
        }

        const used = time::monotonic_ns() - start
        if used >= ns {
            return
        }

        sock::wait_events(
            unsafe &s->head.events[if write => 1 else => 0],
            1,
            ns - used,
        )
    }
}

// A graceful close of a connected stream: what is queued goes first, then
// the close token. Linger 0 aborts instead; a linger of n seconds bounds
// the wait. The code of a failure.
priv fn close_stream(s: unsafe *Sock) unsafe -> i32 {
    if s->state != CONN {
        return 0
    }

    var bound = CLOSE_NS
    if s->linger >= 0 {
        bound = (s->linger as u64) * 1000000000
    }

    finish_within(s, true, bound)
    if s->ev_cl == &null {
        const c0 = new_event(&s->ev_cl)
        if c0 != 0 {
            return c0
        }
    }

    const ev = s->ev_cl
    s->close_tok.CompletionToken.Event  = ev
    s->close_tok.CompletionToken.Status = PENDING
    s->close_tok.AbortOnClose           = (s->linger == 0) as u8
    var r: efi_base::EFI_STATUS = 0
    if s->v6 {
        const unsafe *p  = (s->proto as unsafe *t6::EFI_TCP6_PROTOCOL)
        const unsafe *tp = (unsafe &s->close_tok as unsafe *t6::EFI_TCP6_CLOSE_TOKEN)
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Close(p, tp)
            },
        )
    } else {
        const unsafe *p  = (s->proto as unsafe *t4::EFI_TCP4_PROTOCOL)
        const unsafe *tp = unsafe &s->close_tok
        cold::firmware(
            fn ()|p, tp, *r| {
                *r = unsafe p->Close(p, tp)
            },
        )
    }

    if failed(r) {
        return code_of(r)
    }

    // From here the firmware owns the close token, and the stream carries no
    // more data: nothing of this socket's sending or receiving goes on it.
    // A token still pending after the wait stays the firmware's until the
    // instance is reset, which aborts it; it is neither read nor reused.
    s->cl_busy = true
    s->state   = CLOSED
    const start              = time::monotonic_ns()
    var   evs:  unsafe *void = ev
    loop {
        if status_of(unsafe &s->close_tok.CompletionToken) != PENDING {
            break
        }

        const used = time::monotonic_ns() - start
        if used >= bound {
            return 0
        }

        sock::wait_events(unsafe &evs, 1, bound - used)
    }

    const st = status_of(unsafe &s->close_tok.CompletionToken)
    clear_event(ev)
    s->cl_busy = false
    if failed(st) {
        return code_of(st)
    }

    return 0
}

// A datagram the firmware handed over and nobody took: its buffer goes back
// before the instance is reset.
priv fn udp_recycle(s: unsafe *Sock) unsafe {
    if !s->dgram || !s->rd_busy {
        return
    }

    const st = status_of(unsafe &s->rx_tok.CompletionToken)
    if st == PENDING || failed(st) {
        return
    }

    // the v6 receive record starts the same way as the v4 one
    const unsafe *d = *((unsafe &s->rx_tok.Packet) as unsafe *unsafe *u4::EFI_UDP4_RECEIVE_DATA)
    const unsafe *b = handle::efi_boot()
    if d != &null && d->RecycleSignal != &null && b != &null {
        const recycle = d->RecycleSignal
        cold::firmware(
            fn ()|b, recycle| {
                unsafe b->SignalEvent(recycle)
            },
        )
    }
}

/// Closes the socket. Other threads' calls on it end first (they raise
/// `ConnectionAborted`), then the connection closes gracefully and the
/// instance is reset and its child destroyed. The socket is gone whatever the
/// answer: a failure of the graceful close is raised after everything is
/// released. When the firmware will not reset the instance it may still hold
/// the tokens and buffers, so the record and the child are left allocated.
pub fn close(h: isize) panic(NetError!) {
    const unsafe *s     = live(h)
    var          c: i32 = 0
    unsafe {
        __builtin_atomic_fetch_add(&s->users, 1, MemoryOrder::AcqRel)
        var zero_word: u32 = 0
        if !__builtin_atomic_cas(
            &s->closing,
            &zero_word,
            1,
            false,
            MemoryOrder::AcqRel,
            MemoryOrder::Relaxed,
        ) {
            crash!("sys: a call was given a handle that is not open")
        }

        var none: unsafe *void = &null
        while __builtin_atomic_load(&s->users, MemoryOrder::Acquire) > 1 {
            sock::wait_events(unsafe &none, 0, 1000000)
        }

        var stuck = false
        if s->child != &null {
            var r: efi_base::EFI_STATUS = 0
            if s->dgram {
                udp_recycle(s)
                r = udp_configure(s, true)
            } else {
                c = close_stream(s)
                r = tcp_configure(s, false, true)
                // an accept that finished and nobody took has made a child
                if !failed(r) && s->state == LISTEN && s->rd_busy {
                    const st = status_of(unsafe &s->ctl_tok.CompletionToken)
                    if st != PENDING && !failed(st) {
                        destroy_raw(s->sb, s->ctl_tok.NewChildHandle)
                    }
                }
            }

            if failed(r) {
                stuck = true
                c     = code_of(r)
            }
        }

        if stuck {
            // the firmware may still write into the record's tokens and
            // buffers, and the child is still its own
            ++leaked_n
        } else {
            destroy_child(s)
            free_event(s->ev_rd)
            free_event(s->ev_wr)
            free_event(s->ev_cl)
            free_sock(s)
        }
    }

    if c != 0 {
        raise(c)
    }
}

// --- options ---------------------------------------------------------------------

/// Whether small writes go at once (TCP_NODELAY). The firmware takes the
/// setting with the connection's configuration: set before `connect` or
/// `listen` it applies; after, it is recorded and the connection keeps what
/// it was configured with.
pub fn set_nodelay(h: isize, on: bool) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        s->nodelay = on
    }
}

pub fn nodelay(h: isize) -> bool {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        return s->nodelay
    }
}

/// Lets a datagram socket bind a port another holds (AllowDuplicatePort),
/// taken at `bind`; a stream has no such setting.
pub fn set_reuse(h: isize, on: bool) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        s->reuse = on
    }
}

pub fn set_nonblocking(h: isize, on: bool) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        s->nonblock = on
    }
}

/// How long a read or a write may wait, in nanoseconds; 0: no limit.
pub fn set_timeout(h: isize, ns: u64, write: bool) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        if write {
            s->wr_to = ns
        } else {
            s->rd_to = ns
        }
    }
}

/// How long `close` waits for queued data to go: `seconds` (0 drops it and
/// resets the connection), or -1 for the default.
pub fn set_linger(h: isize, seconds: i64) {
    var          g  = Use(h)
    const unsafe *s = g.sock()
    unsafe {
        s->linger = seconds
    }
}

// --- name lookup -------------------------------------------------------------------

// How long a lookup may take in all; the resolver has its own retries inside
priv eval DNS_NS: u64 = 20000000000

// Asks the DNS service of one family for the addresses of `name` and pushes
// each into `out` with `port`. The code of a failure.
priv fn dns_query(v6: bool, name: unsafe *u16, port: u16, @inout out: [Addr]) unsafe -> i32 {
    const sbg = if v6 => d6::EFI_DNS6_SERVICE_BINDING_PROTOCOL_GUID
                else => d4::EFI_DNS4_SERVICE_BINDING_PROTOCOL_GUID
    const pg = if v6 => d6::EFI_DNS6_PROTOCOL_GUID else => d4::EFI_DNS4_PROTOCOL_GUID
    var nic:  unsafe *void = &null
    var mask: u32          = 0
    var c                  = pick_nic(v6, sbg, 0, &nic, &mask)
    if c != 0 {
        return c
    }

    var sbp:   unsafe *void = &null
    var child: unsafe *void = &null
    var proto: unsafe *void = &null
    c = child_of(nic, sbg, pg, &sbp, &child, &proto)
    if c != 0 {
        return c
    }

    var ev: unsafe *void = &null
    c = new_event(&ev)
    if c != 0 {
        destroy_raw(sbp, child)
        return c
    }

    var r:     efi_base::EFI_STATUS = 0
    var st:    efi_base::EFI_STATUS = PENDING
    var list:  unsafe *void         = &null
    var data:  unsafe *void         = &null
    var count: u32                  = 0
    if v6 {
        const unsafe *p                            = (proto as unsafe *d6::EFI_DNS6_PROTOCOL)
        var          cfg: d6::EFI_DNS6_CONFIG_DATA
        zero((unsafe &cfg as unsafe *u8), sizeof d6::EFI_DNS6_CONFIG_DATA)
        cfg.Protocol = 17
        const unsafe *cp = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->Configure(p, cp)
            },
        )

        if !failed(r) {
            var tok: d6::EFI_DNS6_COMPLETION_TOKEN
            zero(
                (unsafe &tok as unsafe *u8),
                sizeof d6::EFI_DNS6_COMPLETION_TOKEN,
            )

            tok.Event  = ev
            tok.Status = PENDING
            const unsafe *tp = unsafe &tok
            cold::firmware(
                fn ()|p, name, tp, *r| {
                    *r = unsafe p->HostNameToIp(p, name, tp)
                },
            )

            if !failed(r) {
                st = dns_wait(
                    ev,
                    unsafe (&tok.Status as unsafe *efi_base::EFI_STATUS),
                )

                if st == PENDING {
                    cold::firmware(
                        fn ()|p, tp| {
                            unsafe p->Cancel(p, tp)
                        },
                    )

                    st = efi_base::EFI_TIMEOUT
                } else if !failed(st) {
                    const unsafe *d = *((unsafe &tok.RspData) as unsafe *unsafe *d6::DNS6_HOST_TO_ADDR_DATA)
                    data  = (d as unsafe *void)
                    list  = (d->IpList as unsafe *void)
                    count = d->IpCount
                    const unsafe *ips = (d->IpList as unsafe *u8)
                    for var i: u32 = 0; i < count; ++i {
                        out.push(get6(ips + (i as usize) * 16, port))
                    }
                }
            } else {
                st = r
            }

            cold::firmware(
                fn ()|p| {
                    unsafe p->Configure(p, &null)
                },
            )
        } else {
            st = r
        }
    } else {
        const unsafe *p                            = (proto as unsafe *d4::EFI_DNS4_PROTOCOL)
        var          cfg: d4::EFI_DNS4_CONFIG_DATA
        zero((unsafe &cfg as unsafe *u8), sizeof d4::EFI_DNS4_CONFIG_DATA)
        cfg.UseDefaultSetting = 1
        cfg.Protocol          = 17
        const unsafe *cp = unsafe &cfg
        cold::firmware(
            fn ()|p, cp, *r| {
                *r = unsafe p->Configure(p, cp)
            },
        )

        if !failed(r) {
            var tok: d4::EFI_DNS4_COMPLETION_TOKEN
            zero(
                (unsafe &tok as unsafe *u8),
                sizeof d4::EFI_DNS4_COMPLETION_TOKEN,
            )

            tok.Event  = ev
            tok.Status = PENDING
            const unsafe *tp = unsafe &tok
            cold::firmware(
                fn ()|p, name, tp, *r| {
                    *r = unsafe p->HostNameToIp(p, name, tp)
                },
            )

            if !failed(r) {
                st = dns_wait(
                    ev,
                    unsafe (&tok.Status as unsafe *efi_base::EFI_STATUS),
                )

                if st == PENDING {
                    cold::firmware(
                        fn ()|p, tp| {
                            unsafe p->Cancel(p, tp)
                        },
                    )

                    st = efi_base::EFI_TIMEOUT
                } else if !failed(st) {
                    const unsafe *d = *((unsafe &tok.RspData) as unsafe *unsafe *d4::DNS_HOST_TO_ADDR_DATA)
                    data  = (d as unsafe *void)
                    list  = (d->IpList as unsafe *void)
                    count = d->IpCount
                    const unsafe *ips = (d->IpList as unsafe *u8)
                    for var i: u32 = 0; i < count; ++i {
                        out.push(get4(ips + (i as usize) * 4, port))
                    }
                }
            } else {
                st = r
            }

            cold::firmware(
                fn ()|p| {
                    unsafe p->Configure(p, &null)
                },
            )
        } else {
            st = r
        }
    }

    // the driver's answer is the caller's to free
    free_pool(list)
    free_pool(data)
    free_event(ev)
    destroy_raw(sbp, child)
    if failed(st) {
        return code_of(st)
    }

    return 0
}

// Waits until the token's status leaves PENDING or the lookup's time is up;
// the status, PENDING for the time.
priv fn dns_wait(ev:     unsafe *void,
                 status: unsafe *efi_base::EFI_STATUS) unsafe -> efi_base::EFI_STATUS {
    const      start = time::monotonic_ns()
    var unsafe *e    = ev
    loop {
        if *status != PENDING {
            clear_event(ev)
            return *status
        }

        const used = time::monotonic_ns() - start
        if used >= DNS_NS {
            return PENDING
        }

        sock::wait_events(unsafe &e, 1, DNS_NS - used)
    }
}

/// The addresses `host` names, IPv4 first, each with `port`, pushed onto
/// `out`. Raises what the resolver answered when no family gave one: its
/// `NotFound` for a name that has no address, `TimedOut`, or `Unsupported`
/// when the firmware has no DNS service.
pub fn lookup(host: [const u8;], port: u16, @inout out: [Addr]) panic(NetError!) {
    var name = WPath(OsStr::from_bytes(host))
    if name.invalid() {
        raise(invalid())
    }

    const unsafe *np        = unsafe (name.c_ptr() as unsafe *const u16 as unsafe *u16)
    var          first: i32 = 0
    var          any        = false
    unsafe {
        for var f: u32 = 0; f < 2; ++f {
            const before = out.size()
            const c      = dns_query(f == 1, np, port, &out)
            if c == 0 && out.size() > before {
                any = true
            } else if first == 0 {
                first = if c != 0 => c else => cold::efi_code(efi_base::EFI_NOT_FOUND as usize)
            }
        }
    }

    if !any {
        raise(first)
    }
}
