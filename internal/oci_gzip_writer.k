namespace oci_gzip_writer;
import std;
struct Writer { bits: i64 = 0, n: i64 = 0 }
fn emit(dst: u8[>..]&, w: Writer&, value: i64, width: i64) {
    w.bits |= value << w.n; w.n += width;
    while w.n >= 8 { dst.push(w.bits as! u8); w.bits >>= 8; w.n -= 8; }
}
fn reverse(code: i64, width: i64) -> i64 {
    var r = 0; for i in width { r = (r << 1) | ((code >> i) & 1); } return r;
}
fn symbol(dst: u8[>..]&, w: Writer&, v: i64) {
    if v < 144 { emit(dst, w, reverse(v + 48, 8), 8); }
    else if v < 256 { emit(dst, w, reverse(v + 256, 9), 9); }
    else if v < 280 { emit(dst, w, reverse(v - 256, 7), 7); }
    else { emit(dst, w, reverse(v - 88, 8), 8); }
}
fn backref(dst: u8[>..]&, w: Writer&, length: i64, distance: i64) {
    let base = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
    var i = 0; while i < 28 && base[i + 1] <= length { i += 1; }
    symbol(dst, w, 257 + i);
    if i >= 8 && i < 28 { emit(dst, w, length - base[i], i / 4 - 1); }
    var d = distance - 1; var extra = 0;
    while d >= 4 { d >>= 1; extra += 1; }
    emit(dst, w, reverse(d + extra * 2, 5), 5);
    emit(dst, w, (distance - 1) & ((1 << extra) - 1), extra);
}
// One fixed-Huffman block, greedy 32 KiB LZ77 window, one candidate per hash.
fn compress(data: const u8[:], dst: u8[>..]&, limit: i64) -> bool {
    var w = Writer { .. }; emit(dst, w, 3, 3);
    var seen: u32[32768] = [0; 32768]; var p = 0;
    while p < data.len {
        if dst.len > limit { return false; }
        var length = 0; var distance = 0;
        if p + 2 < data.len {
            let slot = (((data[p] as i64) * 251 + data[p + 1]) * 251 + data[p + 2]) & 32767;
            let old = (seen[slot] as i64) - 1;
            seen[slot] = (p + 1) as u32;
            if old >= 0 && p - old <= 32768 {
                distance = p - old;
                let stop = min(258, data.len - p);
                while length < stop && data[old + length] == data[p + length] { length += 1; }
            }
        }
        if length >= 3 { backref(dst, w, length, distance); p += length; }
        else { symbol(dst, w, data[p]); p += 1; }
    }
    symbol(dst, w, 256); if w.n > 0 { emit(dst, w, 0, 8 - w.n); } return dst.len <= limit;
}
fn le(dst: u8[>..]&, value: i64, n: i64) { for i in n { dst.push((value >> (8 * i)) as! u8); } }

// CRC-32/ISO-HDLC. Construct the table once per member, outside the byte loop.
fn crc(data: const u8[:]) -> u32 {
    var table: u32[256] = [0; 256];
    for i in 256 {
        var v = i as u32;
        for bit in 8 {
            if (v & 1) == 0 { v >>= 1; } else { v = (v >> 1) ^ 0xedb88320; }
        }
        table[i] = v;
    }
    var state: u32 = 0xffffffff;
    for b in data { state = (state >> 8) ^ table[((state ^ b) & 255) as i64]; }
    return state ^ 0xffffffff;
}
fn member(data: const u8[:], mtime: i64, limit: i64, out: u8[>..]&) -> bool {
    if data.len > 67108864 || mtime < 0 || mtime > 4294967295 || limit < 20 { return false; }
    var frame = str("\x1f\x8b\x08\0");
    le(frame, mtime, 4); frame.append("\0\xff");
    if !compress(data, frame, limit - 8) { return false; }
    le(frame, crc(data), 4); le(frame, data.len, 4);
    out.clear(); out.append(frame); return true;
}
