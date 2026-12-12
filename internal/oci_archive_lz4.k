namespace oci_archive_lz4;
import std;
import .oci_digest_xxhash;
struct Frame { start: i64, stop: i64, first: i64, after: i64, independent: bool, blocks: i64 }
fn lz4_diagnostic(rc: i64) -> const u8[:] { if rc == 0 { return "ok"; } if rc == 1 { return "invalid header"; } if rc == 2 { return "output limit"; } if rc == 3 { return "corrupt block"; } if rc == 4 { return "checksum mismatch"; } if rc == 5 { return "invalid offset"; } if rc == 6 { return "content size mismatch"; } if rc == 7 { return "frame limit"; } if rc == 8 { return "dictionary required"; } return "unsafe path"; }
fn little(s: const u8[:], p: i64, n: i64) -> i64 { var v = 0; for i in n { v |= (s[p + i] as i64) << (8 * i); } return v; }
fn check(s: const u8[:], expected: const u8[:]) -> bool {
    let h = oci_digest_xxhash::xxh32(s); for i in 4 { if h[3 - i] != expected[i] { return false; } } return true;
}
fn length(s: const u8[:], p: i64&, base: i64) -> i64 {
    if base < 15 { return base; } var v = base;
    while p < s.len { let x = s[p]; p += 1; v += x; if x < 255 { return v; } } return -1;
}
fn unpack(s: const u8[:], independent: bool, max_size: i64, limit: i64, out: u8[>..]&) -> i64 {
    let first = out.len; let base = if independent { first } else { 0 }; var p = 0; var match_start = -1;
    while p < s.len {
        let tag = s[p] as i64; p += 1; let n = length(s, p, tag >> 4);
        if n < 0 || n > s.len - p || n > max_size - (out.len - first) { return 3; } if n > limit - out.len { return 2; }
        out.append(s[p..p + n]); p += n;
        if p == s.len {
            if match_start >= 0 && (n < 5 || out.len - match_start < 12) { return 3; } return 0;
        }
        if s.len - p < 2 { return 3; } let distance = little(s, p, 2); p += 2;
        if distance == 0 || distance > out.len - base { return 5; }
        let extra = length(s, p, tag & 15); if extra < 0 { return 3; } let count = extra + 4;
        if count > max_size - (out.len - first) { return 3; } if count > limit - out.len { return 2; }
        match_start = out.len; for i in count { let b = out[out.len - distance]; out.push(b); }
    }
    return 3;
}
fn expand_frame(s: const u8[:], limit: i64, max_frames: i64, out: u8[>..]&, frames: Frame[>..]&, p: i64&) -> i64 {
    p = 0; if s.len == 0 { return 1; } if limit < 0 { return 2; }
    var pending: Frame[>..] = []; var buf = str(""); var count = 0;
    while p < s.len {
        if count >= max_frames { return 7; } count += 1; let start = p; let first = buf.len;
        if s.len - p < 4 { return 1; } let magic = little(s, p, 4); p += 4;
        if magic >= 0x184d2a50 && magic <= 0x184d2a5f {
            if s.len - p < 4 { return 1; } let n = little(s, p, 4); p += 4; if n > s.len - p { return 1; } p += n; continue;
        }
        if magic != 0x184d2204 || s.len - p < 3 { return 1; }
        let flags = s[p]; let bd = s[p + 1] as i64; p += 2;
        if (flags & 194) != 64 || (bd & 143) != 0 || bd < 64 { return 1; }
        let max_size = 1 << (16 + 2 * ((bd >> 4) - 4)); let independent = (flags & 32) != 0; var expected = -1;
        if (flags & 8) != 0 {
            if s.len - p < 9 { return 1; } if s[p + 7] >= 128 { return 2; }
            expected = little(s, p, 8); p += 8; if expected > limit - first { return 2; }
        }
        if (flags & 1) != 0 { return 8; }
        let h = oci_digest_xxhash::xxh32(s[start + 4..p]); if s[p] != h[2] { return 4; } p += 1;
        var blocks = 0; var data = str("");
        loop {
            if s.len - p < 4 { return 3; } let field = little(s, p, 4); p += 4; if field == 0 { break; }
            let n = field & 2147483647; if n > max_size || n > s.len - p { return 3; }
            let bytes = s[p..p + n]; p += n;
            if (flags & 16) != 0 { if s.len - p < 4 || !check(bytes, s[p..p + 4]) { return 4; } p += 4; }
            if field >= 2147483648 { if n > limit - first - data.len { return 2; } data.append(bytes); }
            else { let rc = unpack(bytes, independent, max_size, limit - first, data); if rc != 0 { return rc; } }
            blocks += 1;
        }
        if expected >= 0 && expected != data.len { return 6; }
        if (flags & 4) != 0 { if s.len - p < 4 || !check(data, s[p..p + 4]) { return 4; } p += 4; }
        buf.append(data); pending.push(Frame { start: start, stop: p, first: out.len + first, after: out.len + buf.len, independent: independent, blocks: blocks });
    }
    out.append(buf); frames.append(pending); return 0;
}
fn expand_named(name: const u8[:], s: const u8[:], limit: i64, max_frames: i64, out: u8[>..]&, frames: Frame[>..]&, p: i64&) -> i64 {
    p = 0; if name.len == 0 || contains(name, 0) || contains(name, 92) || contains(name, 58) { return 9; }
    for part in split(name, 47) { if part.len == 0 || part == "." || part == ".." { return 9; } }
    return expand_frame(s, limit, max_frames, out, frames, p);
}
