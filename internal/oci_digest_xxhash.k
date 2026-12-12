namespace oci_digest_xxhash;

import std;

let P1: u32 = 0x9e3779b1;
let P2: u32 = 0x85ebca77;
let P3: u32 = 0xc2b2ae3d;
let P4: u32 = 0x27d4eb2f;
let P5: u32 = 0x165667b1;
struct State { lanes: u32[4] = [0x24234428, 0x85ebca77, 0, 0x61c8864f], buf: u8[16] = [0; 16], total: i64 = 0 }
fn word(s: const u8[:], i: i64) -> u32 {
    var x: u32 = 0; for j in 4 { x |= (s[i + j] as u32) << (8 * j); } return x;
}
fn update_hash(h: State&, s: const u8[:]) {
    for c in s { h.buf[h.total % 16] = c; h.total += 1;
        if h.total % 16 == 0 { for j in 4 { let v = h.lanes[j] + word(h.buf, 4 * j) * P2;
            h.lanes[j] = rotl(v, 13) * P1; } } }
}
fn finish(h: State&) -> u8[4] {
    var x = P5; if h.total >= 16 { x = rotl(h.lanes[0], 1) + rotl(h.lanes[1], 7) + rotl(h.lanes[2], 12) + rotl(h.lanes[3], 18); }
    x += h.total as! u32; let n = h.total % 16; var i = 0;
    while i + 4 <= n { x = rotl(x + word(h.buf, i) * P3, 17) * P4; i += 4; }
    while i < n { x = rotl(x + h.buf[i] * P5, 11) * P1; i += 1; }
    x ^= x >> 15; x *= P2; x ^= x >> 13; x *= P3; x ^= x >> 16;
    var out: u8[4] = [0; 4]; for j in 4 { out[j] = (x >> (24 - 8 * j)) as! u8; } return out;
}
fn xxh32(s: const u8[:]) -> u8[4] { var h = State { .. }; update_hash(h, s); return finish(h); }
