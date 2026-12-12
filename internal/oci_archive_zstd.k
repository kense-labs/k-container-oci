namespace oci_archive_zstd;
import std;
import .oci_entropy;
import .oci_checksum;
struct Context { ll: oci_entropy::Table, ml: oci_entropy::Table, of: oci_entropy::Table, h: oci_entropy::Huff, rep: i64[3] = [1, 4, 8] }
struct Frame { start: i64, stop: i64, first: i64, after: i64, window: i64, checked: bool }
fn zstd_diagnostic(rc: i64) -> const u8[:] { if rc == 0 { return "ok"; } if rc == 1 { return "invalid header"; } if rc == 2 { return "output limit"; } if rc == 3 { return "corrupt block"; } if rc == 4 { return "invalid entropy stream"; } if rc == 5 { return "invalid distance"; } if rc == 6 { return "checksum mismatch"; } if rc == 7 { return "content size mismatch"; } if rc == 8 { return "dictionary required"; } if rc == 9 { return "unsafe path"; } return "frame limit"; }
fn literal_len(s: const u8[:], pos: i64&, code: i64) -> i64 {
    if code < 16 { return code; }
    let base = [16, 18, 20, 22, 24, 28, 32, 40, 48, 64, 128, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768, 65536];
    let bits = [1, 1, 1, 1, 2, 2, 3, 3, 4, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    return base[code - 16] + oci_entropy::pull(s, pos, bits[code - 16]);
}
fn match_len(s: const u8[:], pos: i64&, code: i64) -> i64 {
    if code < 32 { return code + 3; }
    let base = [35, 37, 39, 41, 43, 47, 51, 59, 67, 83, 99, 131, 259, 515, 1027, 2051, 4099, 8195, 16387, 32771, 65539];
    let bits = [1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    return base[code - 32] + oci_entropy::pull(s, pos, bits[code - 32]);
}
fn distance(c: Context&, value: i64, ll: i64) -> i64 {
    var d = value - 3;
    if value <= 3 {
        let repeat = value + (if ll == 0 { 1 } else { 0 });
        if repeat == 1 { return c.rep[0]; }
        if repeat == 2 { d = c.rep[1]; c.rep[1] = c.rep[0]; c.rep[0] = d; return d; }
        d = if repeat == 3 { c.rep[2] } else { c.rep[0] - 1 };
    }
    c.rep[2] = c.rep[1]; c.rep[1] = c.rep[0]; c.rep[0] = d; return d;
}
fn compressed(s: const u8[:], c: Context&, window: i64, limit: i64, buf: u8[>..]&) -> i64 {
    var p = 0; var lit = str(""); let start = buf.len;
    if !oci_entropy::literals(s, p, c.h, lit) || p >= s.len { return 4; }
    if lit.len > limit - start { return 2; }
    var count = s[p] as i64; p += 1;
    if count == 0 { if p != s.len { return 3; } buf.append(lit); return 0; }
    if count == 255 { if s.len - p < 2 { return 3; } count = 32512 + oci_entropy::little(s, p, 2); p += 2; }
    else if count >= 128 { if p == s.len { return 3; } count = (count - 128) * 256 + s[p]; p += 1; }
    if p == s.len || count < 1 || count * 3 + lit.len > 131072 { return 3; }
    let flags = s[p] as i64; p += 1; if (flags & 3) != 0 { return 3; }
    if !oci_entropy::setup(s, p, flags >> 6, 0, c.ll) || !oci_entropy::setup(s, p, (flags >> 4) & 3, 1, c.of) || !oci_entropy::setup(s, p, (flags >> 2) & 3, 2, c.ml) { return 4; }
    let stream = s[p..]; var pos = oci_entropy::reverse(stream); var l = oci_entropy::pull(stream, pos, c.ll.log); var o = oci_entropy::pull(stream, pos, c.of.log); var m = oci_entropy::pull(stream, pos, c.ml.log);
    var used = 0;
    for i in count {
        if pos < 0 { return 4; }
        let le = c.ll.cells[l]; let oe = c.of.cells[o]; let me = c.ml.cells[m];
        let value = (1 << oe.symbol) + oci_entropy::pull(stream, pos, oe.symbol);
        let ml = match_len(stream, pos, me.symbol); let ll = literal_len(stream, pos, le.symbol);
        if i + 1 < count {
            l = le.base + oci_entropy::pull(stream, pos, le.width);
            m = me.base + oci_entropy::pull(stream, pos, me.width);
            o = oe.base + oci_entropy::pull(stream, pos, oe.width);
        }
        if pos < 0 || ll > lit.len - used { return 4; } let dist = distance(c, value, ll);
        if buf.len - start + ll + ml > 131072 { return 3; } if ll + ml > limit - buf.len { return 2; }
        buf.append(lit[used..used + ll]); used += ll;
        if dist < 1 || dist > window || dist > buf.len { return 5; }
        for j in ml { let byte = buf[buf.len - dist]; buf.push(byte); }
    }
    if pos != 0 || buf.len - start + lit.len - used > 131072 { return 4; }
    if lit.len - used > limit - buf.len { return 2; } buf.append(lit[used..]); return 0;
}
fn frame(s: const u8[:], p: i64&, limit: i64, buf: u8[>..]&, window: i64&, checked: bool&) -> i64 {
    if p >= s.len { return 1; } let flags = s[p] as i64; p += 1; if (flags & 8) != 0 { return 1; }
    let single = (flags & 32) != 0; checked = (flags & 4) != 0;
    if !single {
        if p == s.len { return 1; } let wd = s[p] as i64; p += 1;
        let base = 1 << (10 + (wd >> 3)); window = base + (base >> 3) * (wd & 7);
    }
    let ids = [0, 1, 2, 4]; let id = ids[flags & 3]; let sizes = [if single { 1 } else { 0 }, 2, 4, 8]; let n = sizes[flags >> 6];
    if s.len - p < id + n { return 1; } if oci_entropy::little(s, p, id) != 0 { return 8; } p += id;
    var expected = -1;
    if n > 0 {
        if n == 8 && s[p + 7] >= 128 { return 2; } expected = oci_entropy::little(s, p, n); p += n; if n == 2 { expected += 256; }
        if expected > limit { return 2; } if single { window = expected; }
    }
    var cap = 131072; if window < cap { cap = window; };
    var c = Context { ll: oci_entropy::Table { .. }, ml: oci_entropy::Table { .. }, of: oci_entropy::Table { .. }, h: oci_entropy::Huff { .. }, .. };
    loop {
        if s.len - p < 3 { return 3; } let header = oci_entropy::little(s, p, 3); p += 3; let kind = (header >> 1) & 3; let size = header >> 3;
        if kind == 3 || size > cap { return 3; } let bytes = if kind == 1 { 1 } else { size };
        if bytes > s.len - p { return 3; }
        if kind == 2 {
            let start = buf.len; let rc = compressed(s[p..p + bytes], c, window, limit, buf); if rc != 0 { return rc; } if buf.len - start > cap { return 3; }
        } else {
            if size > limit - buf.len { return 2; }
            if kind == 0 { buf.append(s[p..p + size]); } else { for i in size { buf.push(s[p]); } }
        }
        p += bytes; if (header & 1) != 0 { break; }
    }
    if expected >= 0 && buf.len != expected { return 7; }
    if checked { if s.len - p < 4 || oci_entropy::little(s, p, 4) != oci_checksum::low32(buf) { return 6; } p += 4; }
    return 0;
}
fn decompress_block(s: const u8[:], limit: i64, max_frames: i64, out: u8[>..]&, frames: Frame[>..]&, p: i64&) -> i64 {
    p = 0; if s.len == 0 { return 1; } if limit < 0 { return 2; }
    var pending: Frame[>..] = []; var all = str(""); var buf = str(""); var count = 0;
    while p < s.len {
        if count >= max_frames { return 10; } count += 1; let start = p; if s.len - p < 4 { return 1; }
        let magic = oci_entropy::little(s, p, 4); p += 4;
        if magic >= 0x184d2a50 && magic <= 0x184d2a5f {
            if s.len - p < 4 { return 1; } let n = oci_entropy::little(s, p, 4); p += 4; if n > s.len - p { return 1; } p += n; continue;
        }
        if magic != 0xfd2fb528 { return 1; }
        buf.clear(); var window = 0; var checked = false; let rc = frame(s, p, limit - all.len, buf, window, checked); if rc != 0 { return rc; }
        let first = out.len + all.len; all.append(buf); pending.push(Frame { start: start, stop: p, first: first, after: first + buf.len, window: window, checked: checked });
    }
    out.append(all); frames.append(pending); return 0;
}
fn decompress_named(name: const u8[:], s: const u8[:], limit: i64, max_frames: i64, out: u8[>..]&, frames: Frame[>..]&, p: i64&) -> i64 {
    p = 0; if name.len == 0 || contains(name, 0) || contains(name, 92) || contains(name, 58) { return 9; }
    for part in split(name, 47) { if part.len == 0 || part == "." || part == ".." { return 9; } }
    return decompress_block(s, limit, max_frames, out, frames, p);
}
