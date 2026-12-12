namespace oci_archive_gzip;
import std;
import .oci_gzip_writer;
import .oci_archive_deflate;
import .oci_digest_crc;
struct Member { start: i64, stop: i64, name: i64, end_name: i64, mtime: i64, first: i64, after: i64 }
fn gzip_diagnostic(rc: i64) -> const u8[:] { if rc == 0 { return "ok"; } if rc == 1 { return "invalid deflate"; } if rc == 2 { return "output limit"; } if rc == 3 { return "bad header"; } if rc == 4 { return "unsafe name"; } if rc == 5 { return "checksum mismatch"; } if rc == 6 { return "size mismatch"; } return "member limit"; }
fn little(s: const u8[:], p: i64, width: i64) -> i64 { var v = 0; for i in width { v |= (s[p + i] as i64) << (8 * i); } return v; }
fn safe(name: const u8[:]) -> bool {
    if name.len == 0 || contains(name, 92) || contains(name, 58) { return false; }
    for part in split(name, 47) { if part.len == 0 || part == "." || part == ".." { return false; } } return true;
}
fn inflate_bytes(s: const u8[:], limit: i64, max_members: i64, out: u8[>..]&, members: Member[>..]&, p: i64&) -> i64 {
    p = 0; if s.len == 0 { return 3; } if limit < 0 { return 2; }
    var pending: Member[>..] = []; var buf = str(""); var part = str("");
    while p < s.len {
        if pending.len >= max_members { return 7; }
        let start = p;
        if s.len - p < 10 || s[p] != 31 || s[p + 1] != 139 || s[p + 2] != 8 || s[p + 3] >= 32 { return 3; }
        let flags = s[p + 3]; let mtime = little(s, p + 4, 4); p += 10;
        if (flags & 4) != 0 { if s.len - p < 2 { return 3; } let length = little(s, p, 2); p += 2; if length > s.len - p { return 3; } p += length; }
        let name = p; var end = p;
        if (flags & 8) != 0 {
            while p < s.len && s[p] != 0 { p += 1; } if p == s.len { return 3; } end = p; if !safe(s[name..end]) { return 4; } p += 1;
        }
        if (flags & 16) != 0 { while p < s.len && s[p] != 0 { p += 1; } if p == s.len { return 3; } p += 1; }
        if (flags & 2) != 0 {
            if s.len - p < 2 || little(s, p, 2) != ((oci_digest_crc::checksum(s[start..p]) as i64) & 65535) { return 5; } p += 2;
        }
        let compressed = p; var r = oci_archive_deflate::Bits { .. }; part.clear();
        loop {
            let last = oci_archive_deflate::bits(s[compressed..], r, 1); let kind = oci_archive_deflate::bits(s[compressed..], r, 2); if r.error { return 1; }
            let rc = oci_archive_deflate::expand(s[compressed..], r, kind, 32768, limit - buf.len, part);
            p = compressed + (r.pos + 7) / 8; if rc != 0 { return rc; } if last == 1 { break; }
        }
        if s.len - p < 8 || little(s, p, 4) != oci_digest_crc::checksum(part) { return 5; } p += 4;
        if little(s, p, 4) != (part.len & 4294967295) { return 6; } p += 4;
        let first = out.len + buf.len; buf.append(part);
        pending.push(Member { start: start, stop: p, name: name, end_name: end, mtime: mtime, first: first, after: first + part.len });
    }
    out.append(buf); members.append(pending); return 0;
}

fn encode_member(data: const u8[:], mtime: i64, limit: i64, out: u8[>..]&) -> i64 {
    if mtime < 0 || mtime > 4294967295 { return 3; }
    if !oci_gzip_writer::member(data, mtime, limit, out) { return 2; }
    return 0;
}
