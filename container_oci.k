namespace container_oci;
import std;
import os;
import .internal.val;
import .internal.crypto;
struct Descriptor { media: u8[..128] = "", digest: u8[..71] = "", size: i64 = 0 }
struct Manifest { config: Descriptor = Descriptor { .. }, layers: Descriptor[64] = [Descriptor { .. }; 64], count: i64 = 0 }
fn oci_diagnostic(rc: i64) -> const u8[:] {
    if rc == 0 { return "ok"; } if rc == 1 { return "invalid manifest"; } if rc == 2 { return "invalid config"; } if rc == 3 { return "invalid layers"; } return "invalid layer descriptor";
}
fn canonical(d: const u8[:]) -> bool {
    if d.len != 71 || !starts_with(d, "sha256:") { return false; }
    for c in d[7..] { if !ascii::is_digit(c) && (c < 'a' || c > 'f') { return false; } }
    return true;
}
fn parse_descriptor(p: const val::Pool&, id: i64, config: bool, out: Descriptor&) -> bool {
    if id < 0 || p.vals[id].kind != val::KIND_OBJ { return false; }
    let digest = val::obj_get_str(p, id, "digest"); let mt = val::obj_get_str(p, id, "mediaType");
    let size = val::obj_get(p, id, "size");
    if size < 0 || p.vals[size].kind != val::KIND_INT || p.vals[size].ival < 0 || !canonical(digest) { return false; }
    if config { if mt != "application/vnd.oci.image.config.v1+json" { return false; } }
    else if mt != "application/vnd.oci.image.layer.v1.tar" && mt != "application/vnd.oci.image.layer.v1.tar+gzip" && mt != "application/vnd.oci.image.layer.v1.tar+zstd" { return false; }
    out = Descriptor { mt, digest, p.vals[size].ival }; return true;
}
fn read_manifest(data: const u8[:], out: Manifest&) -> i64 {
    if data.len > 1048576 { return 1; }
    var p = val::Pool { .. }; let root, err = val::parse_json(p, data);
    if err.len > 0 || root < 0 || p.vals[root].kind != val::KIND_OBJ { return 1; }
    let schema = val::obj_get(p, root, "schemaVersion"); let media = val::obj_get(p, root, "mediaType");
    if schema < 0 || p.vals[schema].kind != val::KIND_INT || p.vals[schema].ival != 2 { return 1; }
    if media >= 0 && val::as_str(p, media) != "application/vnd.oci.image.manifest.v1+json" { return 1; }
    var next = Manifest { .. };
    if !parse_descriptor(p, val::obj_get(p, root, "config"), true, next.config) { return 2; }
    let layers = val::obj_get(p, root, "layers");
    if layers < 0 || p.vals[layers].kind != val::KIND_ARR || val::arr_len(p, layers) > 64 { return 3; }
    next.count = val::arr_len(p, layers);
    for i in next.count {
        if !parse_descriptor(p, val::arr_get(p, layers, i), false, next.layers[i]) { return 4; }
    }
    out = next; return 0;
}
fn verify_blob(d: const Descriptor&, bytes: const u8[:]) -> bool {
    if !canonical(d.digest) || d.size != bytes.len { return false; }
    let sum = crypto::sha256_hex(bytes); return sum[..] == d.digest[7..];
}
// Return 1 for the configuration, 2+i for the first failing layer.
fn check_store(image: const Manifest&, dir: const u8[:]) -> i64 {
    if image.count < 0 || image.count > 64 || dir.len == 0 || contains(dir, 0) { return -1; }
    for i in image.count + 1 {
        let d = if i == 0 { image.config } else { image.layers[i - 1] };
        if !canonical(d.digest) || d.size < 0 || d.size > 67108864 { return i + 1; }
        let path = str(dir, "/", d.digest[7..]); var data = str("");
        if stat_kind(path, false) != 1 || stat_size(path, false) != d.size || !read_file(path, data) || !verify_blob(d, data) { return i + 1; }
    }
    return 0;
}
