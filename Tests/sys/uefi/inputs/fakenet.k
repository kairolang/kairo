// A network stack of the firmware's protocol shape, for a machine whose
// firmware has none: the service bindings of TCP4, UDP4 and DNS4, the TCP4,
// UDP4 and DNS4 protocols they make children of, and IP4 Config2, installed
// on one handle. Everything stays in the program: a TCP connect finds a
// listener of the same program, a datagram goes to a UDP instance bound to
// the port, and the one name DNS knows is "fake.test". The calls follow the
// protocols' contract, as the EDK2 network stack keeps it: an operation
// returns EFI_SUCCESS, and its token's Status and event say how it ended.

import os::uefi::dns4 as d4
import os::uefi::ip4config2 as cfg2
import os::uefi::misc as efi_misc
import os::uefi::tcp4 as t4
import os::uefi::udp4 as u4
import os::uefi::uefibasetype::{EFI_HANDLE, EFI_STATUS, EFI_SUCCESS, EFI_GUID}
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec
import os::uefi::uefispec::EFI_SYSTEM_TABLE

pub eval STATION: u32 = 0x0A00020F    // 10.0.2.15
pub eval NAME_ADDR: u32 = 0x0A000263  // 10.0.2.99

priv eval MAX: usize = 16
priv eval CAP: usize = 8192

priv eval FREE:   u8 = 0
priv eval IDLE:   u8 = 1
priv eval LISTEN: u8 = 2
priv eval OPEN:   u8 = 3
priv eval CLOSED: u8 = 4

priv static bs: unsafe *efi_spec::EFI_BOOT_SERVICES = &null

// What the test can ask of the stack, and what it can ask the stack about.
priv static delay:        u32  = 0      // timer ticks (1 ms) between a call and its token's end
priv static stall_close:  bool = false  // a Close token that never ends on its own
priv static abort_status: efi_base::EFI_STATUS = efi_base::EFI_ABORTED  // how a reset ends what is in flight
priv static refuse_reset: bool = false  // Configure(NULL) answers EFI_DEVICE_ERROR and does nothing
priv static viol:         u32  = 0      // a token submitted while the same token was in flight, or ended twice
priv static lost_rec:     u32  = 0      // datagrams still not recycled when their instance was reset or destroyed
priv static died_pend:    u32  = 0      // tokens still in flight when their instance was destroyed
priv static dhcp_sets:    u32  = 0      // SetData(policy)
priv static cfg_policy:   u32  = 0      // 0 static, 1 DHCP
priv static cfg_manual:   bool = false  // a manual address is stored
priv static cfg_ready:    bool = true   // the interface has its address

priv struct Later {
    var used:   bool = false
    var kind:   u8   = 0          // 0 the token ends, 1 a TCP transmit, 2 a TCP close, 3 DHCP gives the address
    var ticks:  u32  = 0
    var tok:    unsafe *void = &null
    var status: efi_base::EFI_STATUS = 0
    var inst:   unsafe *void = &null
}

priv static laters:  [Later; 64]
priv static flight:  [unsafe *void; 64]
priv static tick_ev: unsafe *void = &null
priv static cur:     unsafe *void = &null   // the instance whose call is running: what a deferred end belongs to

// --- helpers -----------------------------------------------------------------

priv struct Done {
    var event:  unsafe *void
    var status: efi_base::EFI_STATUS
}

// A token the stack now holds. A token put in again while it is still held
// is a caller that reused what is the firmware's.
priv fn hold(tok: unsafe *void) unsafe {
    var free: i32 = -1
    for var i: usize = 0; i < 64; ++i {
        if flight[i] == tok {
            ++viol
            return
        }

        if flight[i] == &null && free < 0 {
            free = i as i32
        }
    }

    if free >= 0 {
        flight[free as usize] = tok
    }
}

// Ends a token now: the status first, then the event. A token that is not
// held ended already.
priv fn done(tok: unsafe *void, status: efi_base::EFI_STATUS) unsafe {
    var held = false
    for var i: usize = 0; i < 64; ++i {
        if flight[i] == tok {
            flight[i] = &null
            held = true
        }
    }

    if !held {
        ++viol
        return
    }

    const unsafe *t = (tok as unsafe *Done)
    t->status = status
    const unsafe *ev = t->event
    unsafe { bs->SignalEvent(ev) }
}

priv fn later(kind: u8, tok: unsafe *void, status: efi_base::EFI_STATUS, inst: unsafe *void, ticks: u32) unsafe {
    for var i: usize = 0; i < 64; ++i {
        if !laters[i].used {
            laters[i].used   = true
            laters[i].kind   = kind
            laters[i].ticks  = ticks
            laters[i].tok    = tok
            laters[i].status = status
            laters[i].inst   = inst
            return
        }
    }
}

// Ends a token, `delay` ticks from now when the test asked for that.
priv fn finish(tok: unsafe *void, status: efi_base::EFI_STATUS) unsafe {
    if delay == 0 {
        done(tok, status)
    } else {
        later(0, tok, status, cur, delay)
    }
}

// Whatever of an instance's is still to end ends as aborted.
priv fn abort_laters(inst: unsafe *void) unsafe {
    for var i: usize = 0; i < 64; ++i {
        if laters[i].used && laters[i].inst == inst {
            laters[i].used = false
            done(laters[i].tok, abort_status)
        }
    }
}

priv fn install(handle: unsafe *unsafe *void, g: EFI_GUID, ifc: unsafe *void) unsafe -> efi_base::EFI_STATUS {
    var guid = g
    return bs->InstallProtocolInterface(handle, unsafe &guid, efi_spec::EFI_NATIVE_INTERFACE, ifc)
}

priv fn uninstall(h: unsafe *void, g: EFI_GUID, ifc: unsafe *void) unsafe {
    var guid = g
    bs->UninstallProtocolInterface(h, unsafe &guid, ifc)
}

priv fn put_ip(p: unsafe *u8, ip: u32) unsafe {
    for var i: usize = 0; i < 4; ++i {
        *(p + i) = ((ip >> (24 - 8 * i) as u32) & 0xFF) as u8
    }
}

// --- TCP ---------------------------------------------------------------------

priv struct Tcp {
    var proto:   t4::EFI_TCP4_PROTOCOL
    var state:   u8     = 0
    var fin:     bool   = false
    var lport:   u16    = 0
    var rport:   u16    = 0
    var handle:  unsafe *void = &null
    var peer:    unsafe *Tcp  = &null
    var rxlen:   usize  = 0
    var rx:      [u8; 32768]
    var rx_tok:  unsafe *void = &null
    var acc_tok: unsafe *void = &null
    var cl_tok:  unsafe *void = &null
    var configured: bool = false
    var nback:   usize  = 0
    var backlog: [unsafe *Tcp; 4]
}

priv static tcps: [Tcp; 16]
priv static next_port: u16 = 49152

priv fn tcp_of(me: unsafe *t4::EFI_TCP4_PROTOCOL) -> unsafe *Tcp {
    return unsafe (me as unsafe *Tcp)
}

// Fills a pending receive from what has arrived.
priv fn tcp_deliver(t: unsafe *Tcp) unsafe {
    cur = (t as unsafe *void)
    const unsafe *tok = (t->rx_tok as unsafe *t4::EFI_TCP4_IO_TOKEN)
    if tok == &null {
        return
    }

    if t->rxlen == 0 {
        if t->fin {
            t->rx_tok = &null
            finish((tok as unsafe *void), efi_base::EFI_CONNECTION_FIN)
        }

        return
    }

    const unsafe *rd = *((unsafe &tok->Packet) as unsafe *unsafe *t4::EFI_TCP4_RECEIVE_DATA)
    var room = rd->FragmentTable[0].FragmentLength as usize
    var n    = if t->rxlen < room => t->rxlen else => room
    const unsafe *dst = (rd->FragmentTable[0].FragmentBuffer as unsafe *u8)
    for var i: usize = 0; i < n; ++i {
        *(dst + i) = t->rx[i]
    }

    for var i: usize = 0; i + n < t->rxlen; ++i {
        t->rx[i] = t->rx[i + n]
    }

    t->rxlen    -= n
    rd->DataLength = n as u32
    t->rx_tok = &null
    finish((tok as unsafe *void), EFI_SUCCESS)
}

priv fn tcp_new(h: unsafe *unsafe *void) unsafe -> unsafe *Tcp {
    for var i: usize = 0; i < 16; ++i {
        if tcps[i].state == FREE {
            const unsafe *t = unsafe &tcps[i]
            t->state   = IDLE
            t->fin     = false
            t->rxlen   = 0
            t->peer    = &null
            t->rx_tok  = &null
            t->acc_tok = &null
            t->cl_tok  = &null
            t->configured = false
            t->nback   = 0
            t->lport   = 0
            t->rport   = 0
            t->proto.Configure   = tcp_configure
            t->proto.GetModeData = tcp_mode
            t->proto.Connect     = tcp_connect
            t->proto.Accept      = tcp_accept
            t->proto.Transmit    = tcp_transmit
            t->proto.Receive     = tcp_receive
            t->proto.Close       = tcp_close
            t->handle = &null
            if install(h, t4::EFI_TCP4_PROTOCOL_GUID, (t as unsafe *void)) != EFI_SUCCESS {
                t->state = FREE
                return &null
            }

            t->handle = *h
            return t
        }
    }

    return &null
}

// Everything an instance has in flight ends as aborted.
priv fn tcp_abort(t: unsafe *Tcp) unsafe {
    abort_laters((t as unsafe *void))
    if t->rx_tok != &null {
        const k = t->rx_tok
        t->rx_tok = &null
        done(k, abort_status)
    }

    if t->acc_tok != &null {
        const k = t->acc_tok
        t->acc_tok = &null
        done(k, abort_status)
    }

    if t->cl_tok != &null {
        const k = t->cl_tok
        t->cl_tok = &null
        done(k, abort_status)
    }
}

ffi "c" fn tcp_configure(me: unsafe *t4::EFI_TCP4_PROTOCOL, cfg: unsafe *t4::EFI_TCP4_CONFIG_DATA) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        if cfg == &null {
            if refuse_reset {
                return efi_base::EFI_DEVICE_ERROR
            }

            // a reset ends every operation under way
            tcp_abort(t)
            if t->peer != &null {
                t->peer->peer = &null
                t->peer->fin  = true
                tcp_deliver(t->peer)
            }

            t->peer       = &null
            t->state      = IDLE
            t->configured = false
            return EFI_SUCCESS
        }

        if t->configured {
            return efi_base::EFI_ACCESS_DENIED
        }

        // without the default address the instance needs one of its own
        if cfg->AccessPoint.UseDefaultAddress == 0 && cfg->AccessPoint.StationAddress.Addr[0] == 0 {
            return efi_base::EFI_INVALID_PARAMETER
        }

        if cfg->AccessPoint.UseDefaultAddress != 0 && !cfg_ready {
            return efi_base::EFI_NO_MAPPING
        }

        t->lport = cfg->AccessPoint.StationPort
        if t->lport == 0 {
            t->lport = next_port
            ++next_port
        }

        t->rport = cfg->AccessPoint.RemotePort
        if cfg->AccessPoint.ActiveFlag == 0 {
            for var i: usize = 0; i < 16; ++i {
                if tcps[i].state == LISTEN && tcps[i].lport == t->lport {
                    return efi_base::EFI_ACCESS_DENIED
                }
            }

            t->state = LISTEN
        } else {
            t->state = IDLE
        }

        t->configured = true
        return EFI_SUCCESS
    }
}

ffi "c" fn tcp_mode(me: unsafe *t4::EFI_TCP4_PROTOCOL, st: unsafe *t4::EFI_TCP4_CONNECTION_STATE, cfg: unsafe *t4::EFI_TCP4_CONFIG_DATA, ip: unsafe *efi_misc::EFI_IP4_MODE_DATA, mnp: unsafe *efi_misc::EFI_MANAGED_NETWORK_CONFIG_DATA, snp: unsafe *efi_misc::EFI_SIMPLE_NETWORK_MODE) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        if cfg != &null {
            put_ip(unsafe &cfg->AccessPoint.StationAddress.Addr[0], STATION)
            cfg->AccessPoint.StationPort = t->lport
            cfg->AccessPoint.RemotePort  = t->rport
            put_ip(unsafe &cfg->AccessPoint.RemoteAddress.Addr[0], STATION)
            cfg->AccessPoint.ActiveFlag = if t->state == LISTEN => 0 else => 1
        }
    }

    return EFI_SUCCESS
}

ffi "c" fn tcp_connect(me: unsafe *t4::EFI_TCP4_PROTOCOL, tok: unsafe *t4::EFI_TCP4_CONNECTION_TOKEN) -> EFI_STATUS {
    const unsafe *c = tcp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        var listener: unsafe *Tcp = &null
        for var i: usize = 0; i < 16; ++i {
            if tcps[i].state == LISTEN && tcps[i].lport == c->rport {
                listener = unsafe &tcps[i]
            }
        }

        if listener == &null {
            cur = (c as unsafe *void)
            finish((tok as unsafe *void), efi_base::EFI_CONNECTION_REFUSED)
            return EFI_SUCCESS
        }

        var h: unsafe *void = &null
        const unsafe *srv = tcp_new(unsafe &h)
        if srv == &null {
            cur = (c as unsafe *void)
            finish((tok as unsafe *void), efi_base::EFI_OUT_OF_RESOURCES)
            return EFI_SUCCESS
        }

        srv->lport      = c->rport
        srv->rport      = c->lport
        srv->state      = OPEN
        srv->configured = true
        srv->peer       = c
        c->peer         = srv
        c->state        = OPEN
        cur = (listener as unsafe *void)
        if listener->acc_tok != &null {
            const k = (listener->acc_tok as unsafe *t4::EFI_TCP4_LISTEN_TOKEN)
            listener->acc_tok = &null
            k->NewChildHandle = srv->handle
            finish((k as unsafe *void), EFI_SUCCESS)
        } else if listener->nback < 4 {
            listener->backlog[listener->nback] = srv
            ++listener->nback
        }

        cur = (c as unsafe *void)
        finish((tok as unsafe *void), EFI_SUCCESS)
        return EFI_SUCCESS
    }
}

ffi "c" fn tcp_accept(me: unsafe *t4::EFI_TCP4_PROTOCOL, tok: unsafe *t4::EFI_TCP4_LISTEN_TOKEN) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        if t->nback > 0 {
            const unsafe *srv = t->backlog[0]
            for var i: usize = 1; i < t->nback; ++i {
                t->backlog[i - 1] = t->backlog[i]
            }

            --t->nback
            tok->NewChildHandle = srv->handle
            cur = (t as unsafe *void)
            finish((tok as unsafe *void), EFI_SUCCESS)
        } else {
            t->acc_tok = (tok as unsafe *void)
        }

        return EFI_SUCCESS
    }
}

// The bytes of a transmit go to the peer when the token ends, from the
// caller's buffer as it is then.
priv fn tcp_tx_end(t: unsafe *Tcp, tok: unsafe *t4::EFI_TCP4_IO_TOKEN) unsafe {
    const unsafe *td = *((unsafe &tok->Packet) as unsafe *unsafe *t4::EFI_TCP4_TRANSMIT_DATA)
    const unsafe *p = t->peer
    if p == &null || p->state != OPEN {
        done((tok as unsafe *void), efi_base::EFI_CONNECTION_RESET)
        return
    }

    const src = (td->FragmentTable[0].FragmentBuffer as unsafe *u8)
    const n = td->FragmentTable[0].FragmentLength as usize
    var k: usize = 0
    while k < n && p->rxlen < 32768 {
        p->rx[p->rxlen] = *(src + k)
        ++p->rxlen
        ++k
    }

    tcp_deliver(p)
    done((tok as unsafe *void), EFI_SUCCESS)
}

ffi "c" fn tcp_transmit(me: unsafe *t4::EFI_TCP4_PROTOCOL, tok: unsafe *t4::EFI_TCP4_IO_TOKEN) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        if delay == 0 {
            tcp_tx_end(t, tok)
        } else {
            later(1, (tok as unsafe *void), EFI_SUCCESS, (t as unsafe *void), delay)
        }

        return EFI_SUCCESS
    }
}

ffi "c" fn tcp_receive(me: unsafe *t4::EFI_TCP4_PROTOCOL, tok: unsafe *t4::EFI_TCP4_IO_TOKEN) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        t->rx_tok = (tok as unsafe *void)
        tcp_deliver(t)
        return EFI_SUCCESS
    }
}

// A close ends: the peer sees the end of the stream.
priv fn tcp_close_end(t: unsafe *Tcp, tok: unsafe *void) unsafe {
    if t->peer != &null {
        t->peer->fin = true
        tcp_deliver(t->peer)
    }

    t->state = CLOSED
    t->cl_tok = &null
    done(tok, EFI_SUCCESS)
}

ffi "c" fn tcp_close(me: unsafe *t4::EFI_TCP4_PROTOCOL, tok: unsafe *t4::EFI_TCP4_CLOSE_TOKEN) -> EFI_STATUS {
    const unsafe *t = tcp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        t->cl_tok = (tok as unsafe *void)
        if stall_close {
            // the connection waits out its time-wait: the token ends only when the instance is reset
        } else if delay == 0 {
            tcp_close_end(t, (tok as unsafe *void))
        } else {
            later(2, (tok as unsafe *void), EFI_SUCCESS, (t as unsafe *void), delay)
        }

        return EFI_SUCCESS
    }
}

// --- UDP ---------------------------------------------------------------------

priv struct Udp {
    var proto:   u4::EFI_UDP4_PROTOCOL
    var used:    bool   = false
    var lport:   u16    = 0
    var handle:  unsafe *void = &null
    var dup:     bool   = false
    var count:   usize  = 0
    var data:    [u8; 2048]
    var len:     usize  = 0
    var from:    u16    = 0
    var rx_tok:  unsafe *void = &null
    var recycle: unsafe *void = &null
    var configured: bool = false
    var any_port:   bool = false
    var rd_out:     bool = false
    var rd:      u4::EFI_UDP4_RECEIVE_DATA
}

priv static udps: [Udp; 8]

priv fn udp_of(me: unsafe *u4::EFI_UDP4_PROTOCOL) -> unsafe *Udp {
    return unsafe (me as unsafe *Udp)
}

// Whether the datagram the instance handed out last was given back.
priv fn udp_recycled(u: unsafe *Udp) unsafe -> bool {
    if !u->rd_out {
        return true
    }

    if bs->CheckEvent(u->recycle) == EFI_SUCCESS {
        u->rd_out = false
        return true
    }

    return false
}

priv fn udp_deliver(u: unsafe *Udp) unsafe {
    if u->rx_tok == &null || u->count == 0 {
        return
    }

    // the driver owns the buffer until the recycle event: no second datagram in it
    if !udp_recycled(u) {
        ++viol
    }

    cur = (u as unsafe *void)
    const unsafe *tok = (u->rx_tok as unsafe *u4::EFI_UDP4_COMPLETION_TOKEN)
    u->rx_tok = &null
    put_ip(unsafe &u->rd.UdpSession.SourceAddress.Addr[0], STATION)
    u->rd.UdpSession.SourcePort = u->from
    u->rd.RecycleSignal         = u->recycle
    u->rd.DataLength            = u->len as u32
    u->rd.FragmentCount         = 1
    u->rd.FragmentTable[0].FragmentLength = u->len as u32
    u->rd.FragmentTable[0].FragmentBuffer = (unsafe &u->data[0]) as unsafe *void
    *((unsafe &tok->Packet) as unsafe *unsafe *u4::EFI_UDP4_RECEIVE_DATA) = unsafe &u->rd
    u->count  = 0
    u->rd_out = true
    finish((tok as unsafe *void), EFI_SUCCESS)
}

// An instance reset or destroyed: what it has in flight ends as aborted, and a
// datagram handed out and not given back is a leak of the driver's buffer.
priv fn udp_abort(u: unsafe *Udp) unsafe {
    abort_laters((u as unsafe *void))
    if u->rx_tok != &null {
        const k = u->rx_tok
        u->rx_tok = &null
        done(k, abort_status)
    }

    if !udp_recycled(u) {
        ++lost_rec
        u->rd_out = false
    }
}

ffi "c" fn udp_configure(me: unsafe *u4::EFI_UDP4_PROTOCOL, cfg: unsafe *u4::EFI_UDP4_CONFIG_DATA) -> EFI_STATUS {
    const unsafe *u = udp_of(me)
    unsafe {
        if cfg == &null {
            if refuse_reset {
                return efi_base::EFI_DEVICE_ERROR
            }

            udp_abort(u)
            u->lport      = 0
            u->configured = false
            return EFI_SUCCESS
        }

        // an instance in use is reset before it is configured again
        if u->configured {
            return efi_base::EFI_ACCESS_DENIED
        }

        if cfg->UseDefaultAddress == 0 && cfg->StationAddress.Addr[0] == 0 {
            return efi_base::EFI_INVALID_PARAMETER
        }

        if cfg->UseDefaultAddress != 0 && !cfg_ready {
            return efi_base::EFI_NO_MAPPING
        }

        // AcceptAnyPort: every datagram, whatever its port, and StationPort is not looked at
        var port: u16 = 0
        if cfg->AcceptAnyPort == 0 {
            port = cfg->StationPort
            if port == 0 {
                port = next_port
                ++next_port
            }

            for var i: usize = 0; i < 8; ++i {
                if udps[i].used && udps[i].configured && !udps[i].any_port && udps[i].lport == port
                    && (unsafe &udps[i] as unsafe *Udp) != u && cfg->AllowDuplicatePort == 0 {
                    return efi_base::EFI_ACCESS_DENIED
                }
            }
        }

        u->lport      = port
        u->any_port   = cfg->AcceptAnyPort != 0
        u->configured = true
        return EFI_SUCCESS
    }
}

ffi "c" fn udp_mode(me: unsafe *u4::EFI_UDP4_PROTOCOL, cfg: unsafe *u4::EFI_UDP4_CONFIG_DATA, ip: unsafe *efi_misc::EFI_IP4_MODE_DATA, mnp: unsafe *efi_misc::EFI_MANAGED_NETWORK_CONFIG_DATA, snp: unsafe *efi_misc::EFI_SIMPLE_NETWORK_MODE) -> EFI_STATUS {
    const unsafe *u = udp_of(me)
    unsafe {
        if cfg != &null {
            put_ip(unsafe &cfg->StationAddress.Addr[0], STATION)
            cfg->StationPort = u->lport
        }
    }

    return EFI_SUCCESS
}

ffi "c" fn udp_transmit(me: unsafe *u4::EFI_UDP4_PROTOCOL, tok: unsafe *u4::EFI_UDP4_COMPLETION_TOKEN) -> EFI_STATUS {
    const unsafe *u = udp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        const unsafe *td = *((unsafe &tok->Packet) as unsafe *unsafe *u4::EFI_UDP4_TRANSMIT_DATA)
        const dport = td->UdpSessionData->DestinationPort
        for var i: usize = 0; i < 8; ++i {
            if udps[i].used && udps[i].configured && (udps[i].any_port || udps[i].lport == dport) {
                const unsafe *d = unsafe &udps[i]
                const n = td->FragmentTable[0].FragmentLength as usize
                const src = (td->FragmentTable[0].FragmentBuffer as unsafe *u8)
                const m = if n < 2048 => n else => 2048
                for var k: usize = 0; k < m; ++k {
                    d->data[k] = *(src + k)
                }

                d->len   = m
                d->from  = u->lport
                d->count = 1
                cur = (u as unsafe *void)
                udp_deliver(d)
                break
            }
        }

        cur = (u as unsafe *void)
        finish((tok as unsafe *void), EFI_SUCCESS)
        return EFI_SUCCESS
    }
}

ffi "c" fn udp_receive(me: unsafe *u4::EFI_UDP4_PROTOCOL, tok: unsafe *u4::EFI_UDP4_COMPLETION_TOKEN) -> EFI_STATUS {
    const unsafe *u = udp_of(me)
    unsafe {
        hold((tok as unsafe *void))
        u->rx_tok = (tok as unsafe *void)
        udp_deliver(u)
        return EFI_SUCCESS
    }
}

// --- DNS ---------------------------------------------------------------------

priv struct Dns {
    var proto:  d4::EFI_DNS4_PROTOCOL
    var used:   bool = false
    var handle: unsafe *void = &null
}

priv static dnss: [Dns; 4]

ffi "c" fn dns_configure(me: unsafe *d4::EFI_DNS4_PROTOCOL, cfg: unsafe *d4::EFI_DNS4_CONFIG_DATA) -> EFI_STATUS {
    return EFI_SUCCESS
}

ffi "c" fn dns_lookup(me: unsafe *d4::EFI_DNS4_PROTOCOL, name: unsafe *u16, tok: unsafe *d4::EFI_DNS4_COMPLETION_TOKEN) -> EFI_STATUS {
    unsafe {
        hold((tok as unsafe *void))
        cur = &null
        var same = true
        const want = b"fake.test"
        for var i: usize = 0; i <= want.size(); ++i {
            const c = *(name + i)
            if i < want.size() {
                if c != want[i] as u16 { same = false }
            } else if c != 0 {
                same = false
            }
        }

        if !same {
            finish((tok as unsafe *void), efi_base::EFI_NOT_FOUND)
            return EFI_SUCCESS
        }

        var data: unsafe *void = &null
        var list: unsafe *void = &null
        bs->AllocatePool(efi_misc::EfiBootServicesData, (sizeof d4::DNS_HOST_TO_ADDR_DATA) as u64, unsafe &data)
        bs->AllocatePool(efi_misc::EfiBootServicesData, 4, unsafe &list)
        const unsafe *d = (data as unsafe *d4::DNS_HOST_TO_ADDR_DATA)
        put_ip((list as unsafe *u8), NAME_ADDR)
        d->IpCount = 1
        *((unsafe &d->IpList) as unsafe *unsafe *void) = list
        *((unsafe &tok->RspData) as unsafe *unsafe *d4::DNS_HOST_TO_ADDR_DATA) = d
        finish((tok as unsafe *void), EFI_SUCCESS)
        return EFI_SUCCESS
    }
}

// --- IP4 Config2 ---------------------------------------------------------------

priv static ipcfg: cfg2::EFI_IP4_CONFIG2_PROTOCOL

// What IP4 Config2 answers. The interface info asks for more room than its
// own record, as the firmware's does with its route table behind it.
ffi "c" fn cfg_get(me: unsafe *cfg2::EFI_IP4_CONFIG2_PROTOCOL, kind: cfg2::EFI_IP4_CONFIG2_DATA_TYPE, size: unsafe *u64, data: unsafe *void) -> EFI_STATUS {
    unsafe {
        if kind == cfg2::Ip4Config2DataTypePolicy {
            if *size < 4 {
                *size = 4
                return efi_base::EFI_BUFFER_TOO_SMALL
            }

            *(data as unsafe *u32) = cfg_policy
            *size = 4
            return EFI_SUCCESS
        }

        if kind == cfg2::Ip4Config2DataTypeManualAddress {
            if !cfg_manual {
                *size = 0
                return efi_base::EFI_NOT_FOUND
            }

            if *size < 8 {
                *size = 8
                return efi_base::EFI_BUFFER_TOO_SMALL
            }

            put_ip((data as unsafe *u8), STATION)
            put_ip(((data as unsafe *u8) + 4), 0xFFFFFF00)
            *size = 8
            return EFI_SUCCESS
        }

        const need: u64 = 700
        if *size < need {
            *size = need
            return efi_base::EFI_BUFFER_TOO_SMALL
        }

        const unsafe *i = (data as unsafe *cfg2::EFI_IP4_CONFIG2_INTERFACE_INFO)
        if cfg_ready {
            put_ip(unsafe &i->StationAddress.Addr[0], STATION)
            put_ip(unsafe &i->SubnetMask.Addr[0], 0xFFFFFF00)
        } else {
            put_ip(unsafe &i->StationAddress.Addr[0], 0)
            put_ip(unsafe &i->SubnetMask.Addr[0], 0)
        }

        i->RouteTableSize = 0
        *size = need
        return EFI_SUCCESS
    }
}

ffi "c" fn cfg_set(me: unsafe *cfg2::EFI_IP4_CONFIG2_PROTOCOL, kind: cfg2::EFI_IP4_CONFIG2_DATA_TYPE, size: u64, data: unsafe *void) -> EFI_STATUS {
    unsafe {
        if kind == cfg2::Ip4Config2DataTypePolicy {
            ++dhcp_sets
            cfg_policy = *(data as unsafe *u32)
            // DHCP answers some ticks later; EFI_NOT_READY says the work is under way
            if cfg_policy == 1 && !cfg_ready {
                later(3, &null, EFI_SUCCESS, &null, 5)
                return efi_base::EFI_NOT_READY
            }
        }
    }

    return EFI_SUCCESS
}

// --- service bindings ----------------------------------------------------------

priv static sb_tcp: efi_misc::EFI_SERVICE_BINDING_PROTOCOL
priv static sb_udp: efi_misc::EFI_SERVICE_BINDING_PROTOCOL
priv static sb_dns: efi_misc::EFI_SERVICE_BINDING_PROTOCOL

ffi "c" fn tcp_create(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *unsafe *void) -> EFI_STATUS {
    unsafe {
        const unsafe *t = tcp_new(child)
        return if t == &null => efi_base::EFI_OUT_OF_RESOURCES else => EFI_SUCCESS
    }
}

ffi "c" fn tcp_destroy(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *void) -> EFI_STATUS {
    unsafe {
        for var i: usize = 0; i < 16; ++i {
            if tcps[i].state != FREE && tcps[i].handle == child {
                const unsafe *t = unsafe &tcps[i]
                if t->rx_tok != &null || t->acc_tok != &null || t->cl_tok != &null {
                    ++died_pend
                }

                tcp_abort(t)
                if t->peer != &null && t->peer->peer == t {
                    t->peer->peer = &null
                    t->peer->fin  = true
                    tcp_deliver(t->peer)
                }

                uninstall(child, t4::EFI_TCP4_PROTOCOL_GUID, (t as unsafe *void))
                t->state = FREE
            }
        }
    }

    return EFI_SUCCESS
}

ffi "c" fn udp_create(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *unsafe *void) -> EFI_STATUS {
    unsafe {
        for var i: usize = 0; i < 8; ++i {
            if !udps[i].used {
                const unsafe *u = unsafe &udps[i]
                u->used  = true
                u->count = 0
                u->rx_tok = &null
                u->configured = false
                u->any_port   = false
                u->rd_out     = false
                u->proto.Configure   = udp_configure
                u->proto.GetModeData = udp_mode
                u->proto.Transmit    = udp_transmit
                u->proto.Receive     = udp_receive
                var ev: unsafe *void = &null
                bs->CreateEvent(0, 0, &null, &null, unsafe &ev)
                u->recycle = ev
                const r = install(child, u4::EFI_UDP4_PROTOCOL_GUID, (u as unsafe *void))
                u->handle = *child
                return r
            }
        }
    }

    return efi_base::EFI_OUT_OF_RESOURCES
}

ffi "c" fn udp_destroy(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *void) -> EFI_STATUS {
    unsafe {
        for var i: usize = 0; i < 8; ++i {
            if udps[i].used && udps[i].handle == child {
                const unsafe *u = unsafe &udps[i]
                if u->rx_tok != &null {
                    ++died_pend
                }

                udp_abort(u)
                uninstall(child, u4::EFI_UDP4_PROTOCOL_GUID, (u as unsafe *void))
                bs->CloseEvent(u->recycle)
                u->used = false
            }
        }
    }

    return EFI_SUCCESS
}

ffi "c" fn dns_create(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *unsafe *void) -> EFI_STATUS {
    unsafe {
        for var i: usize = 0; i < 4; ++i {
            if !dnss[i].used {
                const unsafe *d = unsafe &dnss[i]
                d->used = true
                d->proto.Configure    = dns_configure
                d->proto.HostNameToIp = dns_lookup
                const r = install(child, d4::EFI_DNS4_PROTOCOL_GUID, (d as unsafe *void))
                d->handle = *child
                return r
            }
        }
    }

    return efi_base::EFI_OUT_OF_RESOURCES
}

ffi "c" fn dns_destroy(me: unsafe *efi_misc::EFI_SERVICE_BINDING_PROTOCOL, child: unsafe *void) -> EFI_STATUS {
    unsafe {
        for var i: usize = 0; i < 4; ++i {
            if dnss[i].used && dnss[i].handle == child {
                const unsafe *d = unsafe &dnss[i]
                uninstall(child, d4::EFI_DNS4_PROTOCOL_GUID, (d as unsafe *void))
                d->used = false
            }
        }
    }

    return EFI_SUCCESS
}

/// Installs the stack on a new handle.
pub fn install_stack(st: unsafe *EFI_SYSTEM_TABLE) unsafe -> bool {
    bs = st->BootServices
    bs->CreateEvent(efi_spec::EVT_TIMER | (efi_spec::EVT_NOTIFY_SIGNAL as u32), efi_spec::TPL_CALLBACK as u64, tick, &null, unsafe &tick_ev)
    bs->SetTimer(tick_ev, efi_spec::TimerPeriodic, 10000)
    ipcfg.GetData = cfg_get
    ipcfg.SetData = cfg_set
    sb_tcp.CreateChild  = tcp_create
    sb_tcp.DestroyChild = tcp_destroy
    sb_udp.CreateChild  = udp_create
    sb_udp.DestroyChild = udp_destroy
    sb_dns.CreateChild  = dns_create
    sb_dns.DestroyChild = dns_destroy
    var nic: unsafe *void = &null
    const unsafe **np = unsafe &nic
    return install(np, cfg2::EFI_IP4_CONFIG2_PROTOCOL_GUID, (unsafe &ipcfg as unsafe *void)) == EFI_SUCCESS
        && install(np, t4::EFI_TCP4_SERVICE_BINDING_PROTOCOL_GUID, (unsafe &sb_tcp as unsafe *void)) == EFI_SUCCESS
        && install(np, u4::EFI_UDP4_SERVICE_BINDING_PROTOCOL_GUID, (unsafe &sb_udp as unsafe *void)) == EFI_SUCCESS
        && install(np, d4::EFI_DNS4_SERVICE_BINDING_PROTOCOL_GUID, (unsafe &sb_dns as unsafe *void)) == EFI_SUCCESS
}

// The stack's clock: every millisecond, what was put off by `delay` comes
// closer, and ends when it is due.
ffi "c" fn tick(ev: unsafe *void, ctx: unsafe *void) {
    unsafe {
        for var i: usize = 0; i < 64; ++i {
            if laters[i].used {
                if laters[i].ticks > 1 {
                    --laters[i].ticks
                } else {
                    laters[i].used = false
                    const k = laters[i].kind
                    const unsafe *t = (laters[i].inst as unsafe *Tcp)
                    if k == 0 {
                        done(laters[i].tok, laters[i].status)
                    } else if k == 1 {
                        tcp_tx_end(t, (laters[i].tok as unsafe *t4::EFI_TCP4_IO_TOKEN))
                    } else if k == 2 {
                        tcp_close_end(t, laters[i].tok)
                    } else {
                        cfg_ready = true
                    }
                }
            }
        }
    }
}

// --- what a test sets and asks -------------------------------------------------

/// Ends of operations come `ticks` milliseconds late (0: with the call).
pub fn set_delay(ticks: u32) {
    delay = ticks
}

/// A Close token that does not end by itself.
pub fn set_stall_close(on: bool) {
    stall_close = on
}

/// Configure(NULL) fails with EFI_DEVICE_ERROR and does nothing.
pub fn set_refuse_reset(on: bool) {
    refuse_reset = on
}

/// The interface's state: 0 has its address; 1 has none and takes DHCP
/// (the address comes with the policy set to DHCP, some ticks later);
/// 2 has none and is set up by hand (policy static, a manual address stored).
pub fn set_interface(mode: u32) {
    cfg_ready  = mode == 0
    cfg_manual = mode == 2
    cfg_policy = 0
    dhcp_sets  = 0
}

/// Calls of SetData(policy) so far.
pub fn policy_sets() -> u32 {
    return dhcp_sets
}

/// Children the stack still has: made and not destroyed.
pub fn children_alive() -> u32 {
    var n: u32 = 0
    unsafe {
        for var i: usize = 0; i < 16; ++i {
            if tcps[i].state != FREE { ++n }
        }

        for var i: usize = 0; i < 8; ++i {
            if udps[i].used { ++n }
        }

        for var i: usize = 0; i < 4; ++i {
            if dnss[i].used { ++n }
        }
    }

    return n
}

/// Datagrams not given back to the driver when their instance was reset or destroyed.
pub fn lost_recycles() -> u32 {
    return lost_rec
}

/// Tokens still in flight when their instance was destroyed.
pub fn destroyed_pending() -> u32 {
    return died_pend
}

/// Contract breaks seen: a token submitted twice, one ended twice, a datagram buffer reused before it was given back.
pub fn violations() -> u32 {
    return viol
}

/// Tokens the stack holds now.
pub fn in_flight() -> u32 {
    var n: u32 = 0
    unsafe {
        for var i: usize = 0; i < 64; ++i {
            if flight[i] != &null { ++n }
        }
    }

    return n
}

/// A reset or a destroy ends what is in flight with `status` (EFI_ABORTED by default).
pub fn set_abort_status(status: efi_base::EFI_STATUS) {
    abort_status = status
}
