// sys::net's address text: IPv4, IPv6 and socket addresses parsed and
// printed back (RFC 5952 for IPv6: lowercase, the longest run of zero groups
// as `::`, the first of equal runs, an IPv4-mapped address in dotted form),
// the inputs each parser refuses, and each address through its OS form and
// back.

import sys::handle
import sys::net
import sys::net::Ipv4
import sys::net::Ipv6
import sys::net::OsAddr
import sys::net::SocketAddr

fn say(text: string) {
    try { handle::write(handle::stdout(), text.bytes()) } catch { }
}

fn v4(const text: string) {
    const ip? = Ipv4::parse(text)
    if ip == null {
        say(f"v4 '{text}' null\n")
    } else {
        say(f"v4 '{text}' {ip.to_string()}\n")
    }
}

fn v6(const text: string) {
    const ip? = Ipv6::parse(text)
    if ip == null {
        say(f"v6 '{text}' null\n")
    } else {
        say(f"v6 '{text}' {ip.to_string()}\n")
    }
}

// a socket address, and the same through the OS's form
fn sa(const text: string) {
    const a? = SocketAddr::parse(text)
    if a == null {
        say(f"sa '{text}' null\n")
        return
    }

    const os = OsAddr::of(a)
    const back? = net::ip(os)
    var same = "lost"
    if back != null && back.to_string() == a.to_string() && os.to_string() == a.to_string() {
        same = "same"
    }

    say(f"sa '{text}' {a.to_string()} {os.bytes().size()} {same}\n")
}

fn main() -> i32 {
    v4("127.0.0.1")
    v4("0.0.0.0")
    v4("255.255.255.255")
    v4("256.0.0.1")
    v4("1.2.3")
    v4("1.2.3.4.5")
    v4("01.2.3.4")
    v4("1.2.3.4 ")
    v4("")
    v4("1..2.3")
    v6("::")
    v6("::1")
    v6("2001:0db8:0000:0000:0000:0000:0000:0001")
    v6("1:0:0:1:0:0:0:1")
    v6("1:0:0:2:0:0:3:4")
    v6("1:2:3:4:5:6:7:0")
    v6("::ffff:192.0.2.1")
    v6("64:ff9b::192.0.2.33")
    v6("ABCD::EF")
    v6("1::")
    v6(":::")
    v6("1::2::3")
    v6("12345::")
    v6("1:2:3:4:5:6:7:8:9")
    v6("1:2:3:4:5:6:7")
    v6("1.2.3.4::")
    v6("g::1")
    sa("1.2.3.4:80")
    sa("[::1]:443")
    sa("[fe80::1%3]:8080")
    sa("[::1]:65535")
    sa("1.2.3.4")
    sa("1.2.3.4:65536")
    sa("[::1]")
    sa("::1:80")
    sa("[::1]:")
    sa("[::1%]:80")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.exe
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: v4 '127.0.0.1' 127.0.0.1
// CHECK-NEXT: v4 '0.0.0.0' 0.0.0.0
// CHECK-NEXT: v4 '255.255.255.255' 255.255.255.255
// CHECK-NEXT: v4 '256.0.0.1' null
// CHECK-NEXT: v4 '1.2.3' null
// CHECK-NEXT: v4 '1.2.3.4.5' null
// CHECK-NEXT: v4 '01.2.3.4' null
// CHECK-NEXT: v4 '1.2.3.4 ' null
// CHECK-NEXT: v4 '' null
// CHECK-NEXT: v4 '1..2.3' null
// CHECK-NEXT: v6 '::' ::
// CHECK-NEXT: v6 '::1' ::1
// CHECK-NEXT: v6 '2001:0db8:0000:0000:0000:0000:0000:0001' 2001:db8::1
// CHECK-NEXT: v6 '1:0:0:1:0:0:0:1' 1:0:0:1::1
// CHECK-NEXT: v6 '1:0:0:2:0:0:3:4' 1::2:0:0:3:4
// CHECK-NEXT: v6 '1:2:3:4:5:6:7:0' 1:2:3:4:5:6:7:0
// CHECK-NEXT: v6 '::ffff:192.0.2.1' ::ffff:192.0.2.1
// CHECK-NEXT: v6 '64:ff9b::192.0.2.33' 64:ff9b::c000:221
// CHECK-NEXT: v6 'ABCD::EF' abcd::ef
// CHECK-NEXT: v6 '1::' 1::
// CHECK-NEXT: v6 ':::' null
// CHECK-NEXT: v6 '1::2::3' null
// CHECK-NEXT: v6 '12345::' null
// CHECK-NEXT: v6 '1:2:3:4:5:6:7:8:9' null
// CHECK-NEXT: v6 '1:2:3:4:5:6:7' null
// CHECK-NEXT: v6 '1.2.3.4::' null
// CHECK-NEXT: v6 'g::1' null
// CHECK-NEXT: sa '1.2.3.4:80' 1.2.3.4:80 16 same
// CHECK-NEXT: sa '[::1]:443' [::1]:443 28 same
// CHECK-NEXT: sa '[fe80::1%3]:8080' [fe80::1%3]:8080 28 same
// CHECK-NEXT: sa '[::1]:65535' [::1]:65535 28 same
// CHECK-NEXT: sa '1.2.3.4' null
// CHECK-NEXT: sa '1.2.3.4:65536' null
// CHECK-NEXT: sa '[::1]' null
// CHECK-NEXT: sa '::1:80' null
// CHECK-NEXT: sa '[::1]:' null
// CHECK-NEXT: sa '[::1%]:80' null
