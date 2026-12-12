namespace oci_checksum;
import std;
let P1: u64 = 0x9e3779b185ebca87;
let P2: u64 = 0xc2b2ae3d27d4eb4f;
let P3: u64 = 0x165667b19e3779f9;
let P4: u64 = 0x85ebca77c2b2ae63;
let P5: u64 = 0x27d4eb2f165667c5;
fn load(s: const u8[:], p: i64, n: i64) -> u64 { var x: u64 = 0; for j in n { x |= (s[p + j] as u64) << (8 * j); } return x; }
fn mix(v: u64, x: u64) -> u64 { return rotl(v + x * P2, 31) * P1; }
fn low32(s: const u8[:]) -> i64 {
    var h = P5; var p = 0;
    if s.len >= 32 {
        var lanes: u64[4] = [0x60ea27eeadc0b5d6, P2, 0, 0x61c8864e7a143579];
        while p <= s.len - 32 { for j in 4 { lanes[j] = mix(lanes[j], load(s, p, 8)); p += 8; } }
        h = rotl(lanes[0], 1) + rotl(lanes[1], 7) + rotl(lanes[2], 12) + rotl(lanes[3], 18);
        for v in lanes { h = (h ^ mix(0, v)) * P1 + P4; }
    }
    h += s.len as u64;
    while p <= s.len - 8 { h = rotl(h ^ mix(0, load(s, p, 8)), 27) * P1 + P4; p += 8; }
    if p <= s.len - 4 { h = rotl(h ^ (load(s, p, 4) * P1), 23) * P2 + P3; p += 4; }
    while p < s.len { h = rotl(h ^ (s[p] * P5), 11) * P1; p += 1; }
    h ^= h >> 33; h *= P2; h ^= h >> 29; h *= P3; h ^= h >> 32; return (h & 4294967295) as i64;
}
