namespace container_oci;
import .internal.oci_bzip;
import .internal.oci_watch;
import .internal.oci_civil;
import .internal.oci_stamp;
import json;
import .internal.oci_pb;
import .internal.oci_rpc;
import .internal.oci_ref;
import net;
import .internal.oci_h2;
import .internal.oci_archive_tar;
import .internal.oci_archive_gzip;
import .internal.oci_archive_zstd;
import .internal.oci_archive_lz4;
import std;
import os;
import .internal.val;
import .internal.crypto;
struct Descriptor { media: u8[..128] = "", digest: u8[..71] = "", size: i64 = 0 }
struct Manifest { config: Descriptor = Descriptor { .. }, layers: Descriptor[64] = [Descriptor { .. }; 64], count: i64 = 0 }
fn oci_diagnostic(rc: i64) -> const u8[:] {
    if rc == 10 { return "image already exists"; } if rc == 11 { return "no update required or competing writer won"; }
    if rc == 5 { return "invalid descriptor length or digest"; }
    if rc == 6 { return "descriptor graph exceeds budget"; }
    if rc == 7 { return "content not found"; }
    if rc == 8 { return "content RPC or label confirmation failed"; }
    if rc == 9 { return "invalid image source or label request"; }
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

fn describe(media: const u8[:], data: const u8[:]) -> Descriptor {
    if media.len == 0 || media.len > 128 { return Descriptor { .. }; }
    let hash = str("sha256:", crypto::sha256_hex(data));
    return Descriptor { media, hash, data.len };
}
fn kind_of(mt: const u8[:]) -> i64 {
    if mt == "application/vnd.oci.image.index.v1+json" || mt == "application/vnd.docker.distribution.manifest.list.v2+json" { return 1; }
    if mt == "application/vnd.oci.image.manifest.v1+json" || mt == "application/vnd.docker.distribution.manifest.v2+json" { return 2; }
    return 0;
}
fn unique_object(obj: json::Node?) -> bool {
    guard obj else { return false; }
    match obj.val { Obj => {}, _ => { return false; }, }
    var a = obj.first; var count = 0;
    while a {
        count += 1; if count > 128 { return false; }
        var b = a.next; while b { if a.key == b.key { return false; } b .= b.next; }
        a .= a.next;
    }
    return true;
}
fn decode_target(obj: json::Node?, out: Descriptor&) -> bool {
    if !unique_object(obj) { return false; }
    let digest, a = json::as_string(json::member(obj, "digest"));
    let media, b = json::as_string(json::member(obj, "mediaType"));
    let size, c = json::as_i64(json::member(obj, "size"));
    if !a || !b || !c || size < 0 || !canonical(digest) || media.len == 0 || media.len > 128 { return false; }
    out = Descriptor { media, digest, size }; return true;
}
fn children(target: const Descriptor&, blob: const u8[:], out: Descriptor[>..]&) -> i64 {
    if blob.len > 1048576 || !verify_blob(target, blob) { return 5; }
    let kind = kind_of(target.media);
    if kind == 0 { out.clear(); return 0; }
    var nodes: json::Node[>..] = []; var decoded = str("");
    let root, err = json::parse(blob, nodes, decoded);
    if err.len > 0 || !unique_object(root) { return 1; }
    let version, ok = json::as_i64(json::member(root, "schemaVersion"));
    if !ok || version != 2 { return 1; }
    if json::member(root, "mediaType") {
        let media, valid = json::as_string(json::member(root, "mediaType"));
        if !valid || media != target.media[..] { return 1; }
    }
    var staged: Descriptor[>..] = [];
    var d = Descriptor { .. };
    if kind == 2 {
        if !decode_target(json::member(root, "config"), d) { return 2; }
        staged.push(d);
    }
    let list = json::member(root, if kind == 1 { "manifests" } else { "layers" }); guard list else { return 3; }
    match list.val { Arr => {}, _ => { return 3; }, }
    var item = list.first;
    while item {
        if staged.len >= 4096 { return 6; }
        if !decode_target(item, d) { return 4; }
        staged.push(d); item .= item.next;
    }
    out.clear(); out.append(staged); return 0;
}
fn bytes_field(out: u8[>..]&, tag: u8, bytes: const u8[:]) {
    out.push(tag); oci_pb::put(out, bytes.len as u64); out.append(bytes);
}
fn field(data: const u8[:], number: i64) -> const u8[:] {
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(data, 0, fields, pos) != 0 { return ""; }
    var start = -1; var end = -1;
    for f in fields {
        if f.number == number {
            if start >= 0 || f.wire != 2 { return ""; }
            start = f.payload; end = f.stop;
        }
    }
    if start < 0 { return ""; }
    return data[start..end];
}
fn content_rpc(socket: const u8[:], method: const u8[:], body: const u8[:], reply: u8[>..]&) -> i64 {
    var status: i64 = -1;
    let path = str("/containerd.services.content.v1.Content/", method);
    let rc = oci_rpc::unix_unary(socket, path, body, 65530, 5000, reply, status);
    if rc == 6 && status == 5 { return 7; }
    return if rc == 0 { 0 } else { 8 };
}
fn read_target(socket: const u8[:], target: const Descriptor&, out: u8[>..]&) -> i64 {
    if !canonical(target.digest) || target.size < 1 || target.size > 1048576 { return 5; }
    var buf = str("");
    while buf.len < target.size {
        let count = min(16384, target.size - buf.len);
        var request = str(""); bytes_field(request, 10, target.digest);
        request.push(16); oci_pb::put(request, buf.len as u64);
        request.push(24); oci_pb::put(request, count as u64);
        var reply = str("");
        let rc = content_rpc(socket, "Read", request, reply);
        if rc == 7 && buf.len > 0 { return 8; }
        if rc != 0 { return rc; }
        let data = field(reply, 2);
        if data.len != count { return 5; }
        buf.append(data);
    }
    if !verify_blob(target, buf) { return 5; }
    out.clear(); out.append(buf); return 0;
}
struct Pending { desc: Descriptor, depth: i64 }
// Pop only after verification. A rejected transition cannot leak a partial traversal.
fn advance(pending: Pending[>..]&, staged: Descriptor[>..]&, visits: i64&, status: i64, data: const u8[:]) -> i64 {
    if pending.len == 0 || visits < 0 || visits >= 4096 || staged.len >= 4096 { return 6; }
    let next = pending[pending.len - 1];
    if next.depth < 0 || next.depth > 16 { return 6; }
    if status == 7 { pending.pop(); visits += 1; return 0; }
    if status != 0 { return status; }
    var refs: Descriptor[>..] = [];
    let parsed = children(next.desc, data, refs);
    if parsed != 0 { return parsed; }
    let index = kind_of(next.desc.media) == 1;
    if index {
        if pending.len + refs.len + visits > 4096 || (next.depth == 16 && refs.len > 0) { return 6; }
    } else if staged.len + 1 + refs.len > 4096 { return 6; }
    pending.pop(); visits += 1;
    staged.push(next.desc);
    if index {
        for i in refs.len { pending.push(Pending { refs[refs.len - 1 - i], next.depth + 1 }); }
    } else { staged.append(refs); }
    return 0;
}
fn get_digests(socket: const u8[:], target: const Descriptor&, out: Descriptor[>..]&) -> i64 {
    var staged:  Descriptor[>..] = [];
    var pending: Pending[>..]    = [];
    pending.push(Pending { target, 0 });
    var visits = 0;
    while pending.len > 0 {
        let next = pending[pending.len - 1];
        var data = str("");
        let rc = read_target(socket, next.desc, data);
        let result = advance(pending, staged, visits, rc, data);
        if result != 0 { return result; }
    }
    out.clear(); out.append(staged); return 0;
}
fn has_source(reply: const u8[:], digest: const u8[:], registry: const u8[:], repo: const u8[:]) -> bool {
    let info = field(reply, 1);
    if !canonical(digest) || field(info, 1) != digest || repo.len == 0 { return false; }
    let key = str("containerd.io/distribution.source.", registry);
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(info, 0, fields, pos) != 0 { return false; }
    var found = false;
    for f in fields {
        if f.number != 5 { continue; }
        if f.wire != 2 { return false; }
        let pair = info[f.payload..f.stop];
        if field(pair, 1) == key {
            if found || field(pair, 2) != repo { return false; }
            found = true;
        }
    }
    return found;
}
fn source_request(digest: const u8[:], name: const u8[:], mirrors: const u8[:][:], out: u8[>..]&) -> bool {
    for m in mirrors { if !oci_ref::registry(m) { return false; } }
    return prefix_request(digest, name, mirrors, out);
}
fn prefix_request(digest: const u8[:], name: const u8[:], mirrors: const u8[:][:], out: u8[>..]&) -> bool {
    if !canonical(digest) || mirrors.len > 32 { return false; }
    var normalized = str(""); var parts = oci_ref::Parts { .. };
    if oci_ref::parse_reference(name, true, normalized, parts) != 0 { return false; }
    let repo = normalized[parts.registry_end + 1..parts.repository_end];
    let origin = normalized[..parts.registry_end];
    var info = str(""); var mask = str(""); bytes_field(info, 10, digest);
    for i in mirrors.len + 1 {
        let registry = if i == 0 { origin } else { registry_prefix(mirrors[i - 1]) };
        if registry.len == 0 || registry.len > 255 { return false; }
        var duplicate = i > 0 && registry == origin;
        if i > 1 { for j in i - 1 { if registry == registry_prefix(mirrors[j]) { duplicate = true; } } }
        if duplicate { continue; }
        let key = str("containerd.io/distribution.source.", registry);
        var pair = str(""); bytes_field(pair, 10, key); bytes_field(pair, 18, repo);
        bytes_field(info, 42, pair); bytes_field(mask, 10, str("labels.", key));
    }
    var request = str(""); bytes_field(request, 10, info); bytes_field(request, 18, mask);
    if request.len > 16379 { return false; }
    out.clear(); out.append(request); return true;
}
struct Applied { updated: i64 = 0, missing: i64 = 0, failed: i64 = 0 }
fn label_sources(socket: const u8[:], target: const Descriptor&, name: const u8[:], mirrors: const u8[:][:], report: Applied&) -> i64 {
    var normalized = str(""); var parts = oci_ref::Parts { .. };
    var request = str("");
    if !prefix_request(target.digest, name, mirrors, request) || oci_ref::parse_reference(name, true, normalized, parts) != 0 { return 9; }
    let repo = normalized[parts.registry_end + 1..parts.repository_end];
    var targets: Descriptor[>..] = [];
    let rc = get_digests(socket, target, targets);
    if rc != 0 { return rc; }
    var result = Applied { .. };
    for i in targets.len {
        let digest = targets[i].digest;
        if !prefix_request(digest, name, mirrors, request) { return 9; }
        var reply = str("");
        let status = content_rpc(socket, "Update", request, reply);
        if status == 7 { result.missing += 1; continue; }
        var ok = status == 0 && has_source(reply, digest, normalized[..parts.registry_end], repo);
        for m in mirrors { if !has_source(reply, digest, registry_prefix(m), repo) { ok = false; } }
        if ok { result.updated += 1; } else { result.failed += 1; }
    }
    report = result;
    return if result.failed == 0 { 0 } else { 8 };
}

struct ImageName { value: u8[..512] }
fn registry_prefix(raw: const u8[:]) -> const u8[:] {
    let s = if ends_with(raw, "/") { raw[..raw.len - 1] } else { raw };
    if s.len == 0 || s.len > 255 || ends_with(s, "/") { return ""; }
    let host, path, more = split_once(s, '/');
    if !oci_ref::registry(host) { return ""; }
    if more { for part in split(path, '/') { if !oci_ref::component(part) { return ""; } } }
    return s;
}
fn image_tag_names(name: const u8[:], digest: const u8[:], registries: const u8[:][:], out: ImageName[>..]&) -> bool {
    if !canonical(digest) || registries.len > 32 { return false; }
    var normalized = str(""); var parts = oci_ref::Parts { .. };
    if oci_ref::parse_reference(name, true, normalized, parts) != 0 { return false; }
    let full = normalized[..parts.repository_end];
    let path = normalized[parts.registry_end + 1..parts.repository_end];
    let tag = normalized[parts.tag_start..parts.tag_end];
    var staged: ImageName[>..] = [];
    staged.push(ImageName { str(full, "@", digest) });
    for i in registries.len {
        let prefix = registry_prefix(registries[i]);
        if prefix.len == 0 { return false; }
        if starts_with(full, str(prefix, "/")) { continue; }
        var duplicate = false;
        for j in i { if prefix == registry_prefix(registries[j]) { duplicate = true; break; } }
        if duplicate { continue; }
        let repo = str(prefix, "/", path);
        if repo.len > 255 { return false; }
        staged.push(ImageName { str(repo, ":", tag) });
        staged.push(ImageName { str(repo, "@", digest) });
    }
    out.clear(); out.append(staged); return true;
}
fn image_status(rc: i64, status: i64) -> i64 {
    if rc == 0 && status == 0 { return 0; }
    if rc == 6 && status == 5 { return 7; }
    if rc == 6 && status == 6 { return 10; }
    return 8;
}
fn image_rpc(socket: const u8[:], method: const u8[:], request: const u8[:], reply: u8[>..]&) -> i64 {
    var status: i64 = -1;
    let path = str("/containerd.services.images.v1.Images/", method);
    let rc = oci_rpc::unix_unary(socket, path, request, 16777216, 15000, reply, status);
    return image_status(rc, status);
}
fn image_target(image: const u8[:], out: Descriptor&) -> bool {
    let raw = field(image, 3);
    let media = field(raw, 1); let digest = field(raw, 2);
    if media.len == 0 || media.len > 128 || !canonical(digest) { return false; }
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(raw, 0, fields, pos) != 0 { return false; }
    var size = -1;
    for f in fields { if f.number == 3 {
        if f.wire != 0 || size >= 0 || f.bits > 9223372036854775807 { return false; }
        size = f.bits as i64;
    } }
    if size < 1 { return false; }
    out = Descriptor { media, digest, size }; return true;
}
fn get_image(socket: const u8[:], name: const u8[:], out: u8[>..]&) -> i64 {
    if name.len == 0 || name.len > 512 || contains(name, 0) { return 9; }
    var request = str(""); bytes_field(request, 10, name);
    var reply = str(""); let rc = image_rpc(socket, "Get", request, reply);
    if rc != 0 { return rc; }
    let image = field(reply, 1);
    var target = Descriptor { .. };
    if field(image, 1) != name || !image_target(image, target) { return 8; }
    out.clear(); out.append(image); return 0;
}
// Low bits indicate the two exact pin values. High bits indicate key presence.
fn pin_state(image: const u8[:]) -> i64 {
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(image, 0, fields, pos) != 0 { return -1; }
    var mask = 0;
    for f in fields {
        if f.number != 2 { continue; }
        if f.wire != 2 { return -1; }
        let entry = image[f.payload..f.stop];
        let key = field(entry, 1);
        if key.len == 0 { return -1; }
        let bit = if key == "io.cattle.k3s.pinned" { 1 } else if key == "io.cri-containerd.pinned" { 2 } else { 0 };
        if (mask & (4 * bit)) != 0 { return -1; }
        mask |= 4 * bit;
        if field(entry, 2) == "pinned" { mask |= bit; }
    }
    return mask;
}
fn pin_request(image: const u8[:], enable: bool, out: u8[>..]&) -> i64 {
    let name = field(image, 1);
    let state = pin_state(image);
    var target = Descriptor { .. }; if name.len == 0 || state < 0 || !image_target(image, target) { return 8; }
    if (enable && state == 15) || (!enable && (state & 1) == 0) { return 11; }
    var changed = str(""); bytes_field(changed, 10, name); bytes_field(changed, 26, field(image, 3));
    var mask = str("");
    for key in ["io.cattle.k3s.pinned", "io.cri-containerd.pinned"] {
        bytes_field(mask, 10, str("labels.", key));
        if enable {
            var entry = str(""); bytes_field(entry, 10, key); bytes_field(entry, 18, "pinned");
            bytes_field(changed, 18, entry);
        }
    }
    var request = str(""); bytes_field(request, 10, changed); bytes_field(request, 18, mask);
    out.clear(); out.append(request); return 0;
}
fn set_pin(socket: const u8[:], name: const u8[:], enable: bool) -> i64 {
    var image = str("");
    let rc = get_image(socket, name, image); if rc != 0 { return rc; }
    var request = str("");
    let plan = pin_request(image, enable, request); if plan != 0 { return plan; }
    var reply = str("");
    let result = image_rpc(socket, "Update", request, reply); if result != 0 { return result; }
    let saved = field(reply, 1);
    if field(saved, 1) != name || pin_state(saved) != (if enable { 15 } else { 0 }) || field(field(saved, 3), 2) != field(field(image, 3), 2) { return 8; }
    return 0;
}

struct ImportReport { updated: i64 = 0, skipped: i64 = 0, failed: i64 = 0 }
// Validate the entire filtered response before changing any remote record.
fn pinned_names(reply: const u8[:], out: ImageName[>..]&) -> i64 {
    if reply.len > 16777216 { return 6; }
    var names: ImageName[>..] = [];
    var pos = 0;
    while pos < reply.len {
        if names.len >= 32768 { return 6; }
        var tag: u64 = 0; var size: u64 = 0;
        if oci_pb::read_uint(reply, pos, tag) != 0 || tag != 10 || oci_pb::read_uint(reply, pos, size) != 0 || size > ((reply.len - pos) as u64) { return 8; }
        if size > 1048576 { return 6; }
        let stop = pos + (size as i64);
        let image = reply[pos..stop];
        let name = field(image, 1);
        let state = pin_state(image);
        var target = Descriptor { .. };
        if name.len == 0 || name.len > 512 || contains(name, 0) || state < 0 || (state & 1) == 0 || !image_target(image, target) { return 8; }
        names.push(ImageName { name });
        pos = stop;
    }
    sort(names) { a, b => compare(a.value, b.value) < 0 }
    for i in names.len { if i > 0 && names[i].value[..] == names[i - 1].value[..] { return 8; } }
    out.clear(); out.append(names); return 0;
}
fn release_pins(socket: const u8[:], report: ImportReport&) -> i64 {
    var request = str(""); bytes_field(request, 10, "labels.\"io.cattle.k3s.pinned\"==pinned");
    var reply = str(""); let rc = image_rpc(socket, "List", request, reply);
    if rc != 0 { return rc; }
    var names: ImageName[>..] = [];
    let parsed = pinned_names(reply, names);
    if parsed != 0 { return parsed; }
    var result = ImportReport { .. };
    for n in names {
        let status = set_pin(socket, n.value, false);
        if status == 0 { result.updated += 1; }
        else if status == 11 { result.skipped += 1; }
        else { result.failed += 1; }
    }
    report = result; return if result.failed == 0 { 0 } else { 8 };
}
fn alias_request(image: const u8[:], name: const u8[:], out: u8[>..]&) -> bool {
    var target = Descriptor { .. };
    if name.len == 0 || name.len > 512 || name == field(image, 1) || !image_target(image, target) || pin_state(image) < 0 { return false; }
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(image, 0, fields, pos) != 0 { return false; }
    var alias = str(""); bytes_field(alias, 10, name);
    for f in fields { if f.number == 2 || f.number == 3 { alias.append(image[f.start..f.stop]); } }
    var request = str(""); bytes_field(request, 10, alias);
    if request.len > 16379 { return false; }
    out.clear(); out.append(request); return true;
}
// Only the initial conflict may lead to a guarded replacement.
fn alias_decision(attempt: i64, rc: i64) -> i64 {
    if attempt < 0 || attempt > 1 { return 8; }
    if rc == 10 { return if attempt == 0 { 10 } else { 11 }; }
    return rc;
}
fn bind_alias(socket: const u8[:], image: const u8[:], name: const u8[:]) -> i64 {
    var request = str(""); if !alias_request(image, name, request) { return 9; }
    for attempt in 2 {
        var reply = str("");
        let status = image_rpc(socket, "Create", request, reply);
        let decision = alias_decision(attempt, status);
        if decision == 0 {
            let saved = field(reply, 1);
            if field(saved, 1) != name || field(field(saved, 3), 2) != field(field(image, 3), 2) || pin_state(saved) != pin_state(image) { return 8; }
            return 0;
        }
        if decision != 10 { return decision; }
        var previous = str("");
        let rc = get_image(socket, name, previous); if rc != 0 { return rc; }
        var remove = str(""); bytes_field(remove, 10, name); bytes_field(remove, 26, field(previous, 3));
        var empty = str("");
        let deleted = image_rpc(socket, "Delete", remove, empty);
        if deleted != 0 { return deleted; }
    }
    return 8;
}
fn retag(socket: const u8[:], name: const u8[:], registries: const u8[:][:], report: ImportReport&) -> i64 {
    var image = str("");
    let rc = get_image(socket, name, image); if rc != 0 { return rc; }
    var names: ImageName[>..] = [];
    if !image_tag_names(name, field(field(image, 3), 2), registries, names) { return 9; }
    var result = ImportReport { .. };
    for alias in names {
        let status = bind_alias(socket, image, alias.value);
        if status == 0 { result.updated += 1; }
        else if status == 11 { result.skipped += 1; }
        else { result.failed += 1; }
    }
    report = result; return if result.failed == 0 { 0 } else { 8 };
}
fn space_width(s: const u8[:]) -> i64 {
    if s.len == 0 { return 0; }
    if s[0] == 32 || (s[0] >= 9 && s[0] <= 13) { return 1; }
    if s.len < 2 { return 0; }
    if s[0] == 194 && (s[1] == 133 || s[1] == 160) { return 2; }
    if s.len < 3 { return 0; }
    if s[0] == 225 && s[1] == 154 && s[2] == 128 { return 3; }
    if s[0] == 227 && s[1] == 128 && s[2] == 128 { return 3; }
    if s[0] == 226 {
        if s[1] == 129 && s[2] == 159 { return 3; }
        if s[1] == 128 && ((s[2] >= 128 && s[2] <= 138) || s[2] == 168 || s[2] == 169 || s[2] == 175) { return 3; }
    }
    return 0;
}
fn trim_name(s: const u8[:]) -> const u8[:] {
    var start = 0; var end = 0; var i = 0;
    while i < s.len {
        let width = space_width(s[i..]);
        if width == 0 { i += 1; end = i; }
        else { i += width; if end == 0 { start = i; } }
    }
    if start >= end { return ""; }
    return s[start..end];
}
struct PreloadReport {
    ignored: i64 = 0, hits: i64 = 0, pulled: i64 = 0, resolved: i64 = 0,
    failed:  i64 = 0, first_line: i64 = 0, stage: i64 = 0,
}
struct Resolved { name: u8[..512], target: Descriptor, line: i64 }
fn fail_line(line: i64, result: PreloadReport&) {
    if result.failed == 0 { result.first_line = line; }
    result.failed += 1;
}
fn cri_request(name: const u8[:], out: u8[>..]&) -> bool {
    var normalized = str(""); var parts = oci_ref::Parts { .. };
    if oci_ref::parse_reference(name, false, normalized, parts) != 0 { return false; }
    var spec = str(""); bytes_field(spec, 10, name);
    out.clear(); bytes_field(out, 10, spec); return true;
}
fn cri_call(socket: const u8[:], method: const u8[:], request: const u8[:], out: u8[>..]&) -> i64 {
    let path = str("/runtime.v1.ImageService/", method);
    var status = -1;
    let rc = oci_rpc::unix_unary(socket, path, request, 16777216, 60000, out, status);
    return image_status(rc, status);
}
// Only a successful ImageStatus containing repo tags is a cache hit.
fn cache_tags(status: i64, reply: const u8[:], out: ImageName[>..]&) -> bool {
    if status != 0 || reply.len > 1048576 { return false; }
    let image = field(reply, 1);
    var fields: oci_pb::Field[>..] = []; var pos = 0;
    if oci_pb::parse_message(image, 0, fields, pos) != 0 { return false; }
    var tags: ImageName[>..] = [];
    for f in fields {
        if f.number != 2 { continue; }
        let value = image[f.payload..f.stop];
        if f.wire != 2 || value.len == 0 || value.len > 512 || contains(value, 0) || tags.len >= 4096 { return false; }
        tags.push(ImageName { value });
    }
    if tags.len == 0 { return false; }
    out.clear(); out.append(tags); return true;
}
fn resolve_line(socket: const u8[:], text: const u8[:], line: i64, images: Resolved[>..]&, result: PreloadReport&) {
    let name = trim_name(text);
    if name.len == 0 { return; }
    var request = str("");
    if !cri_request(name, request) { result.ignored += 1; return; }
    var tags: ImageName[>..] = [];
    var reply = str("");
    let status = cri_call(socket, "ImageStatus", request, reply);
    if cache_tags(status, reply, tags) { result.hits += 1; }
    else {
        var pulled = str("");
        if cri_call(socket, "PullImage", request, pulled) != 0 || field(pulled, 1).len == 0 { fail_line(line, result); return; }
        result.pulled += 1;
        tags.push(ImageName { name });
    }
    for tag in tags {
        if images.len >= 32768 { fail_line(line, result); return; }
        var image = str(""); var target = Descriptor { .. };
        if get_image(socket, tag.value, image) != 0 || !image_target(image, target) { fail_line(line, result); continue; }
        images.push(Resolved { tag.value, target, line });
        result.resolved += 1;
    }
}
fn pre_pull(socket: const u8[:], text: const u8[:], out: Resolved[>..]&, report: PreloadReport&) -> i64 {
    if text.len > 16777216 { return 6; }
    var result = PreloadReport { stage: 1, .. };
    var images: Resolved[>..] = [];
    var line = 1; var start = 0; var limit = false;
    for i in text.len + 1 {
        if i - start >= 65536 || line > 32768 {
            if start < text.len { limit = true; fail_line(line, result); }
            break;
        }
        if i != text.len && text[i] != 10 { continue; }
        resolve_line(socket, text[start..i], line, images, result);
        start = i + 1; line += 1;
    }
    report = result; out.clear(); out.append(images);
    if limit { return 6; }
    return if result.failed == 0 { 0 } else { 8 };
}
fn next_stage(stage: i64, errors: i64) -> i64 {
    if stage < 1 || stage > 4 || errors != 0 { return 0; }
    return stage + 1;
}
fn preload_text(socket: const u8[:], text: const u8[:], mirrors: const u8[:][:], out: Resolved[>..]&, report: PreloadReport&) -> i64 {
    if mirrors.len > 32 { return 9; }
    for m in mirrors { if registry_prefix(m).len == 0 { return 9; } }
    var result = PreloadReport { .. }; var images: Resolved[>..] = [];
    let rc = pre_pull(socket, text, images, result);
    if rc != 0 { report = result; return rc; }
    return publish_preload(socket, mirrors, images, result, out, report);
}
fn publish_preload(socket: const u8[:], mirrors: const u8[:][:], images: const Resolved[:], result: PreloadReport&, out: Resolved[>..]&, report: PreloadReport&) -> i64 {
    loop {
        let stage = next_stage(result.stage, result.failed);
        if stage == 0 { report = result; return 8; }
        result.stage = stage;
        if stage == 5 { break; }
        for item in images {
            if stage == 2 {
                let code = set_pin(socket, item.name, true);
                if code != 0 && code != 11 { fail_line(item.line, result); }
            } else if stage == 3 {
                var tags = ImportReport { .. };
                if retag(socket, item.name, mirrors, tags) != 0 { fail_line(item.line, result); }
            } else {
                var sources = Applied { .. };
                if label_sources(socket, item.target, item.name, mirrors, sources) != 0 { fail_line(item.line, result); }
            }
        }
    }
    out.clear(); out.append(images); report = result; return 0;
}
fn preload_list(socket: const u8[:], path: const u8[:], mirrors: const u8[:][:], out: Resolved[>..]&, report: PreloadReport&) -> i64 {
    if path.len < 4 || contains(path, 0) { return 9; }
    var suffix = str(path[path.len - 4..]); to_lower(suffix);
    if suffix != ".txt" || stat_kind(path, false) != 1 { return 9; }
    let size = stat_size(path, false);
    if size < 0 || size > 16777216 { return 6; }
    let fd = os_reader::open(path); if fd == 0 { return 8; } defer os_reader::close(fd);
    var text = str("");
    loop {
        let count = os_reader::read(fd, text, min(65536, size + 1 - text.len));
        if count < 0 || text.len > size { return 8; }
        if count == 0 { break; }
    }
    if text.len != size { return 8; }
    return preload_text(socket, text, mirrors, out, report);
}
fn lease_call(socket: const u8[:], method: const u8[:], request: const u8[:], reply: u8[>..]&) -> i64 {
    let path = str("/containerd.services.leases.v1.Leases/", method);
    var status = -1;
    let rc = oci_rpc::unix_unary(socket, path, request, 16777216, 15000, reply, status);
    return image_status(rc, status);
}
fn legacy_lease(reply: const u8[:]) -> i64 {
    if reply.len > 1048576 { return -1; }
    var pos = 0; var fields: oci_pb::Field[>..] = [];
    if oci_pb::parse_message(reply, 0, fields, pos) != 0 { return -1; }
    var found = 0;
    for f in fields {
        if f.number != 1 || f.wire != 2 { return -1; }
        let id = field(reply[f.payload..f.stop], 1);
        if id.len == 0 { return -1; }
        if id == "k3s" { if found == 1 { return -1; } found = 1; }
    }
    return found;
}
fn clear_legacy_lease(socket: const u8[:]) -> i64 {
    var reply = str(""); let rc = lease_call(socket, "List", "", reply);
    if rc != 0 { return rc; }
    let decision = legacy_lease(reply);
    if decision < 0 { return 8; }
    if decision == 0 { return 0; }
    var request = str(""); bytes_field(request, 10, "k3s");
    var empty = str(""); let status = lease_call(socket, "Delete", request, empty);
    return if status == 7 { 0 } else { status };
}

struct CachedList {
    path:  u8[..1024], size: i64, modified: i64, digest: u8[..64] = "",
    start: i64                                                    = 0, count: i64 = 0, keep: bool = true,
}
struct ScanReport {
    loaded:  i64 = 0, restored: i64 = 0, failed: i64 = 0, removed: i64 = 0,
    waiting: i64 = 0, persisted: bool = false,
}
fn two_digits(dst: u8[>..]&, n: i64) {
    if n < 10 { dst.push('0'); }
    dst.append(str(n));
}
fn cache_time(t: i64) -> u8[>..] {
    var d = oci_civil::Date { .. };
    if t < 0 || oci_civil::from_unix(t, d) != 0 { return str(""); }
    var dst = str(d.year, "-"); two_digits(dst, d.month); dst.push('-'); two_digits(dst, d.day);
    dst.push('T'); two_digits(dst, t / 3600 % 24); dst.push(':'); two_digits(dst, t / 60 % 60);
    dst.push(':'); two_digits(dst, t % 60); dst.push('Z'); return dst;
}
fn decode_cache(data: const u8[:], rows: CachedList[>..]&, tags: ImageName[>..]&) -> bool {
    if data.len > 16777216 { return false; }
    if data.len == 0 { rows.clear(); tags.clear(); return true; }
    var nodes: json::Node[>..] = []; var decoded = str("");
    let root, err = json::parse(data, nodes, decoded);
    guard root else { return false; }
    if err.len > 0 { return false; }
    match root.val { Obj => {}, _ => { return false; }, }
    var entries: CachedList[>..] = []; var names: ImageName[>..] = [];
    var item = root.first;
    while item {
        if entries.len >= 4096 || !unique_object(item) || item.key.len == 0 || item.key.len > 1024 || contains(item.key, 0) { return false; }
        let size, ok = json::as_i64(json::member(item, "size"));
        let date, valid = json::as_string(json::member(item, "modTime"));
        let stamp, ns, parsed = oci_stamp::parse_timestamp(date);
        if !ok || size < 0 || !valid || !parsed || stamp < 0 || ns != 0 { return false; }
        var row = CachedList { path: item.key, size: size, modified: stamp, start: names.len, .. };
        if json::member(item, "sha256") {
            let hash, found = json::as_string(json::member(item, "sha256"));
            if !found || hash.len != 64 || !oci_ref::lower_hex(hash) { return false; }
            row.digest = hash;
        }
        let images = json::member(item, "images");
        if images {
            match images.val {
                Arr => {
                    var n = images.first;
                    while n {
                        let value, good = json::as_string(n);
                        if !good || value.len == 0 || value.len > 512 || contains(value, 0) || names.len >= 32768 { return false; }
                        names.push(ImageName { value }); row.count += 1; n .= n.next;
                    }
                },
                Null => { row.count = -1; },
                _ => { return false; },
            }
        } else { row.count = -1; }
        entries.push(row); item .= item.next;
    }
    sort(entries) { a, b => compare(a.path, b.path) < 0 }
    for i in entries.len { if i > 0 && entries[i - 1].path[..] == entries[i].path[..] { return false; } }
    rows.clear(); rows.append(entries); tags.clear(); tags.append(names); return true;
}
fn encode_cache(rows: const CachedList[:], tags: const ImageName[:], out: u8[>..]&) -> bool {
    var data = str("{"); var count = 0; var images = 0;
    for row in rows {
        if !row.keep { continue; }
        count += 1; images += max(0, row.count);
        if count > 4096 || images > 32768 || row.start < 0 || row.start > tags.len || row.count < -1 || row.count > tags.len - row.start { return false; }
        let date = cache_time(row.modified); if date.len == 0 { return false; }
        if count > 1 { data.push(','); }
        json::format_string(data, row.path);
        data.append(str(":{\"size\":", row.size, ",\"modTime\":\"", date, "\""));
        if row.digest.len > 0 { data.append(str(",\"sha256\":\"", row.digest[..], "\"")); }
        if row.count < 0 { data.append(",\"images\":null}"); continue; }
        data.append(",\"images\":[");
        for i in row.count {
            if i > 0 { data.push(','); }
            json::format_string(data, tags[row.start + i].value);
        }
        data.append("]}");
    }
    data.push('}'); if data.len > 16777216 { return false; }
    out.clear(); out.append(data); return true;
}
fn cache_matches(row: const CachedList&, e: const oci_watch::Entry&) -> bool {
    return row.count >= 0 && row.path[..] == e.path[..] && row.size == e.size && row.modified == e.modified && (row.digest.len == 0 || row.digest[..] == e.digest[..]);
}

fn restore_pins(socket: const u8[:], row: const CachedList&, names: const ImageName[:]) -> bool {
    if row.count < 0 || row.start < 0 || row.start > names.len || row.count > names.len - row.start { return false; }
    for i in row.count {
        let rc = set_pin(socket, names[row.start + i].value, true);
        if rc != 0 && rc != 11 { return false; }
    }
    return true;
}
fn cache_slot(rows: const CachedList[:], count: i64, path: const u8[:]) -> i64 {
    var lo = 0; var hi = count;
    while lo < hi {
        let mid = (lo + hi) / 2;
        let cmp = compare(rows[mid].path, path);
        if cmp == 0 { return mid; }
        if cmp < 0 { lo = mid + 1; } else { hi = mid; }
    }
    return -1;
}
// Older cache entries without a hash cannot establish archive identity.
fn can_restore(row: const CachedList&, item: const oci_watch::Entry&) -> bool {
    if !cache_matches(row, item) { return false; }
    if oci_watch::image_format(item.path) == 0 { return ends_with(item.path, ".txt"); }
    return row.count > 0 && row.digest.len == 64;
}
// Call repeatedly with monotonic milliseconds. One owner per root.
fn poll_lists(socket: const u8[:], root: const u8[:], mirrors: const u8[:][:], now: i64, initial: bool, state: oci_watch::Entry[>..]&, report: ScanReport&) -> i64 {
    if root.len > 1012 || mirrors.len > 32 { return 9; }
    for m in mirrors { if registry_prefix(m).len == 0 { return 9; } }
    var pending: oci_watch::Entry[>..] = [];
    if !initial { pending.append(state); }
    var removed: oci_watch::Entry[>..] = [];
    let ready = oci_watch::scan_tree(root, ".txt", now, 2000, initial, pending, removed, true);
    if ready < 0 { return if ready == -3 { 6 } else { 8 }; }
    var result = ScanReport { removed: removed.len, .. };
    for item in pending { if item.event != 0 && !oci_watch::ready(item) { result.waiting += 1; } }
    if ready == 0 && !initial && removed.len == 0 {
        state.clear(); state.append(pending); report = result; return 0;
    }
    let path = str(root, "/.cache.json");
    let kind = stat_kind(path, false);
    if kind > 1 { return 8; }
    var rows: CachedList[>..] = []; var names: ImageName[>..] = [];
    var original = str(""); var file = oci_watch::Entry { .. };
    if kind == 1 {
        if !oci_watch::fingerprint(path, original, file) || !decode_cache(original, rows, names) { return 8; }
    }
    let count = rows.len;
    let prefix = str(root, "/");
    for i in count {
        if starts_with(rows[i].path, prefix) && oci_watch::supported(rows[i].path) { rows[i].keep = false; }
    }
    for i in pending.len {
        let item = pending[i];
        let slot = cache_slot(rows, count, item.path);
        if slot >= 0 { rows[slot].keep = true; }
        if !oci_watch::ready(item) { continue; }
        var content = str(""); var before = oci_watch::Entry { .. };
        let archive = oci_watch::image_format(item.path) > 0;
        let bound = if archive { 134217728 } else { 16777216 };
        if !oci_watch::fingerprint(item.path, content, before, bound) || !oci_watch::same(before, item) { result.failed += 1; continue; }
        let restored = initial && slot >= 0 && can_restore(rows[slot], item) && restore_pins(socket, rows[slot], names);
        var images: Resolved[>..] = []; var details = PreloadReport { .. };
        if !restored {
            let code = if archive { preload_archive(socket, item.path, content, bound, mirrors, images, details) } else { preload_text(socket, content, mirrors, images, details) };
            if code != 0 { result.failed += 1; continue; }
        }
        var after = oci_watch::Entry { .. };
        if !oci_watch::fingerprint(item.path, content, after, bound) || !oci_watch::same(after, item) { result.failed += 1; continue; }
        if !oci_watch::acknowledge(pending[i], item) { return 8; }
        if restored {
            rows[slot].digest = item.digest[..];
            result.restored += 1;
        } else {
            result.loaded += 1;
            if kind == 1 {
                if images.len + names.len > 65536 { return 6; }
                let row = CachedList { path: item.path[..], size: item.size, modified: item.modified, digest: item.digest[..], start: names.len, count: images.len, .. };
                for image in images { names.push(ImageName { image.name[..] }); }
                if slot >= 0 { rows[slot] = row; } else { rows.push(row); }
            }
        }
    }
    if kind == 1 {
        var data = str("");
        if !encode_cache(rows, names, data) { return 6; }
        if data != original {
            var latest = str(""); var checked = oci_watch::Entry { .. };
            if !oci_watch::fingerprint(path, latest, checked) || !oci_watch::same(file, checked) || !write_file_atomic(path, data) { return 8; }
        }
        result.persisted = true;
    }
    state.clear(); state.append(pending); report = result;
    return if result.failed == 0 { 0 } else { 8 };
}

fn archive_format(name: const u8[:]) -> i64 {
    var path = str(name); to_lower(path);
    return oci_watch::image_format(path);
}
fn unpack_tar(name: const u8[:], raw: const u8[:], limit: i64, data: u8[>..]&) -> bool {
    if limit < 1024 || limit > 134217728 || raw.len > 134217728 { return false; }
    let format = archive_format(name);
    var buf = str(""); var pos = 0;
    if format == 1 {
        if raw.len > limit { return false; }
        buf.append(raw);
    } else if format == 2 {
        var entries: oci_archive_gzip::Member[>..] = [];
        if oci_archive_gzip::inflate_bytes(raw, limit, 256, buf, entries, pos) != 0 { return false; }
    } else if format == 3 {
        var entries: oci_archive_zstd::Frame[>..] = [];
        if oci_archive_zstd::decompress_block(raw, limit, 256, buf, entries, pos) != 0 { return false; }
    } else if format == 4 {
        var entries: oci_archive_lz4::Frame[>..] = [];
        if oci_archive_lz4::expand_frame(raw, limit, 256, buf, entries, pos) != 0 { return false; }
    } else if format == 5 {
        if !oci_bzip::decode(raw, limit, buf) { return false; }
    } else { return false; }
    if buf.len < 1024 || buf.len % 512 != 0 { return false; }
    data.clear(); data.append(buf); return true;
}
fn number_field(data: const u8[:], key: i64) -> i64 {
    var pos = 0; var fields: oci_pb::Field[>..] = [];
    if oci_pb::parse_message(data, 0, fields, pos) != 0 { return -1; }
    var value = -1;
    for f in fields { if f.number == key {
        if value != -1 || f.wire != 0 || f.bits > 9223372036854775807 { return -1; }
        value = f.bits as i64;
    } }
    return value;
}
// The pinned server sends a final status message repeating the last write reply.
fn write_ack(packet: const u8[:], stop: i64, total: i64, digest: const u8[:]) -> bool {
    if packet.len < 5 || stop <= 0 || stop > total || !canonical(digest) { return false; }
    var n = 0; for i in 4 { n = n * 256 + packet[i + 1]; }
    let width = 5 + n;
    if packet.len != width && (packet.len != 2 * width || packet[..width] != packet[width..]) { return false; }
    var reply = str("");
    if oci_rpc::decode(packet[..width], 4096, reply) != 0 { return false; }
    let final = stop == total;
    let hash = field(reply, 6);
    return number_field(reply, 1) == (if final { 2 } else { 1 }) && number_field(reply, 4) == stop && canonical(hash) && (!final || hash == digest);
}
fn send_chunk(socket: const u8[:], lease: const u8[:], request: const u8[:], reply: u8[>..]&) -> i64 {
    let fd = net::connect_unix(socket); if fd <= 0 { return 8; } defer net::close(fd);
    let until = oci_h2::deadline(15000);
    var packet = str(""); var wire = str("");
    if oci_rpc::encode(request, 16379, packet) != 0 || !oci_h2::request_bytes("/containerd.services.content.v1.Content/Write", packet, wire, lease) { return 6; }
    if !oci_h2::send(fd, until, wire) { return 8; }
    var code = -1;
    if oci_h2::receive(fd, until, false, "", 8192, reply, code, true) != 0 { return 8; }
    return if code == 0 { 0 } else if code == 6 { 10 } else { 8 };
}
fn ingest_blob(socket: const u8[:], lease: const u8[:], desc: const Descriptor&, data: const u8[:]) -> i64 {
    if desc.size <= 0 || !verify_blob(desc, data) { return 5; }
    let ref = str(lease, "-", desc.digest[7..]);
    var start = 0;
    while start < data.len {
        let stop = min(start + 15360, data.len);
        var request = str(""); request.push(8); request.push(if stop == data.len { 2 as u8 } else { 1 as u8 });
        bytes_field(request, 18, ref);
        request.push(24); oci_pb::put(request, data.len as u64);
        bytes_field(request, 34, desc.digest);
        request.push(40); oci_pb::put(request, start as u64);
        bytes_field(request, 50, data[start..stop]);
        var packet = str("");
        let rc = send_chunk(socket, lease, request, packet);
        if rc == 10 {
            var query = str(""); bytes_field(query, 10, desc.digest);
            var found = str("");
            if content_rpc(socket, "Info", query, found) != 0 { return 8; }
            let info = field(found, 1);
            return if field(info, 1) == desc.digest[..] && number_field(info, 2) == desc.size { 0 } else { 8 };
        }
        if rc != 0 || !write_ack(packet, stop, data.len, desc.digest) {
            var abort = str(""); bytes_field(abort, 10, ref); var empty = str("");
            let ignored = content_rpc(socket, "Abort", abort, empty);
            return 8;
        }
        start = stop;
    }
    return 0;
}
struct Stored { desc: Descriptor, start: i64 }
fn archive_roots(layout: const u8[:], index: const u8[:], images: Resolved[>..]&) -> bool {
    if layout.len > 4096 || index.len > 1048576 { return false; }
    var nodes: json::Node[>..] = []; var buf = str("");
    let doc, err = json::parse(layout, nodes, buf);
    if err.len != 0 || !unique_object(doc) { return false; }
    let version, valid = json::as_string(json::member(doc, "imageLayoutVersion"));
    if !valid || version != "1.0.0" { return false; }
    var refs: Descriptor[>..] = [];
    let root = describe("application/vnd.oci.image.index.v1+json", index);
    if children(root, index, refs) != 0 || refs.len == 0 { return false; }
    var tree: json::Node[>..] = []; var text = str("");
    let obj, error = json::parse(index, tree, text);
    if error.len > 0 { return false; }
    let list = json::member(obj, "manifests"); guard list else { return false; }
    var item = list.first; var tagged: Resolved[>..] = [];
    while item {
        let ann = json::member(item, "annotations");
        if !unique_object(ann) { return false; }
        let key = if json::member(ann, "io.containerd.image.name") { "io.containerd.image.name" } else { "org.opencontainers.image.ref.name" };
        let name, ok = json::as_string(json::member(ann, key));
        var normalized = str(""); var parts = oci_ref::Parts { .. };
        if !ok || name.len > 512 || oci_ref::parse_reference(name, true, normalized, parts) != 0 || normalized != name || parts.tag_start == 0 || parts.digest_start != 0 { return false; }
        for prior in tagged { if prior.name[..] == name { return false; } }
        let target = refs[tagged.len];
        if kind_of(target.media) == 0 { return false; }
        tagged.push(Resolved { name, target, tagged.len + 1 }); item .= item.next;
    }
    images.clear(); images.append(tagged); return true;
}
fn docker_tag(name: const u8[:], target: const Descriptor&, line: i64, images: Resolved[>..]&) -> bool {
    var normalized = str(""); var parts = oci_ref::Parts { .. };
    if name.len > 512 || oci_ref::parse_reference(name, false, normalized, parts) != 0 || normalized.len > 512 || parts.digest_start != 0 || images.len >= 4096 { return false; }
    for existing in images {
        if existing.name[..] == normalized { return existing.target.digest[..] == target.digest[..]; }
    }
    images.push(Resolved { normalized, target, line }); return true;
}
fn docker_json(d: const Descriptor&) -> u8[>..] {
    return str("{\"mediaType\":\"", d.media[..], "\",\"digest\":\"", d.digest[..], "\",\"size\":", d.size, "}");
}
fn docker_file(entries: const oci_archive_tar::Member[:], path: json::Node?) -> i64 {
    let file, valid = json::as_string(path);
    if !valid || file.len == 0 || file.len > 256 { return -1; }
    return oci_archive_tar::lookup(entries, file);
}
// A Docker archive binds layer files to the uncompressed digests in config.rootfs.
fn docker_layer(raw: const u8[:], diff: const u8[:], budget: i64&, out: Descriptor&) -> bool {
    if !canonical(diff) || raw.len == 0 || budget < 0 { return false; }
    var plain = str(""); var mt = str("application/vnd.docker.image.rootfs.diff.tar");
    if raw.len >= 2 && raw[0] == 31 && raw[1] == 139 {
        var pos = 0; var members: oci_archive_gzip::Member[>..] = [];
        if oci_archive_gzip::inflate_bytes(raw, budget, 256, plain, members, pos) != 0 { return false; }
        mt.append(".gzip");
    } else if raw.len >= 4 && raw[0] == 40 && raw[1] == 181 && raw[2] == 47 && raw[3] == 253 {
        var pos = 0; var frames: oci_archive_zstd::Frame[>..] = [];
        if oci_archive_zstd::decompress_block(raw, budget, 256, plain, frames, pos) != 0 { return false; }
        mt.append(".zstd");
    } else {
        if raw.len > budget { return false; }
        plain.append(raw);
    }
    if plain.len < 1024 || plain.len % 512 != 0 || plain.len > budget || crypto::sha256_hex(plain) != diff[7..] { return false; }
    budget -= plain.len; out = describe(mt, raw); return true;
}
fn docker_record(item: json::Node?, line: i64, data: const u8[:], entries: const oci_archive_tar::Member[:], images: Resolved[>..]&, plan: Stored[>..]&, generated: u8[>..]&, budget: i64&) -> bool {
    if !unique_object(item) || plan.len > 4094 { return false; }
    let ci = docker_file(entries, json::member(item, "Config")); if ci < 0 { return false; }
    let entry = entries[ci];
    if entry.size < 1 || entry.size > 1048576 || entry.size > budget { return false; }
    budget -= entry.size;
    let config = data[entry.start..entry.start + entry.size];
    var nodes: json::Node[>..] = []; var buf = str("");
    let doc, err = json::parse(config, nodes, buf);
    if err.len > 0 || !unique_object(doc) { return false; }
    let fs = json::member(doc, "rootfs"); if !unique_object(fs) { return false; }
    let kind, ok = json::as_string(json::member(fs, "type"));
    if !ok || kind != "layers" { return false; }
    let ids = json::member(fs, "diff_ids"); guard ids else { return false; }
    let layers = json::member(item, "Layers"); guard layers else { return false; }
    let tags = json::member(item, "RepoTags"); guard tags else { return false; }
    match ids.val { Arr => {}, _ => { return false; }, }
    match layers.val { Arr => {}, _ => { return false; }, }
    match tags.val { Arr => {}, _ => { return false; }, }
    let mt = "application/vnd.docker.distribution.manifest.v2+json";
    let cfg = describe("application/vnd.docker.container.image.v1+json", config);
    var manifest = str("{\"schemaVersion\":2,\"mediaType\":\"", mt, "\",\"config\":", docker_json(cfg), ",\"layers\":[");
    let slot = plan.len; plan.push(Stored { Descriptor { .. }, data.len + generated.len });
    plan.push(Stored { cfg, entry.start });
    var layer = layers.first; var id = ids.first;
    while layer {
        guard id else { return false; }
        let diff, valid = json::as_string(id);
        let idx = docker_file(entries, layer);
        if !valid || idx < 0 || plan.len >= 4096 { return false; }
        let file = entries[idx]; var desc = Descriptor { .. };
        if !docker_layer(data[file.start..file.start + file.size], diff, budget, desc) { return false; }
        if plan.len > slot + 2 { manifest.push(44); }
        manifest.append(docker_json(desc)); plan.push(Stored { desc, file.start });
        layer .= layer.next; id .= id.next;
    }
    if id { return false; }
    manifest.append("]}");
    if manifest.len > 1048576 || generated.len + manifest.len > 4194304 { return false; }
    let target = describe(mt, manifest); plan[slot].desc = target; generated.append(manifest);
    var tag = tags.first; var count = 0;
    while tag {
        let name, valid = json::as_string(tag);
        if !valid || !docker_tag(name, target, line, images) { return false; }
        count += 1; tag .= tag.next;
    }
    return count > 0;
}
fn docker_plan(data: const u8[:], entries: const oci_archive_tar::Member[:], images: Resolved[>..]&, blobs: Stored[>..]&, extra: u8[>..]&) -> bool {
    let slot = oci_archive_tar::lookup(entries, "manifest.json"); if slot < 0 { return false; }
    let e = entries[slot]; if e.size > 1048576 { return false; }
    var nodes: json::Node[>..] = []; var text = str("");
    let doc, err = json::parse(data[e.start..e.start + e.size], nodes, text);
    guard doc else { return false; }
    if err.len > 0 { return false; }
    match doc.val { Arr => {}, _ => { return false; }, }
    var item = doc.first; var line = 0; var budget = 134217728;
    var roots: Resolved[>..] = []; var plan: Stored[>..] = []; var generated = str("");
    while item {
        line += 1;
        if !docker_record(item, line, data, entries, roots, plan, generated, budget) { return false; }
        item .= item.next;
    }
    if roots.len == 0 { return false; }
    images.clear(); images.append(roots); blobs.clear(); blobs.append(plan); extra.clear(); extra.append(generated); return true;
}
// Only absent siblings of a present platform can be omitted. Existing bytes
// always go through the normal descriptor validation before the first RPC.
fn platform_children(entries: const oci_archive_tar::Member[:], refs: const Descriptor[:], depth: i64, pending: Pending[>..]&) -> bool {
    var selected: Pending[>..] = [];
    for child in refs {
        if kind_of(child.media) == 0 || !canonical(child.digest) || child.size < 1 { return false; }
        if oci_archive_tar::lookup(entries, str("blobs/sha256/", child.digest[7..])) >= 0 {
            selected.push(Pending { child, depth + 1 });
        }
    }
    if selected.len == 0 { return false; }
    pending.append(selected); return true;
}
fn prepare_import(data: u8[>..]&, images: Resolved[>..]&, blobs: Stored[>..]&) -> bool {
    var entries: oci_archive_tar::Member[>..] = [];
    if data.len > 134217728 || !oci_archive_tar::catalog(data, data.len, 8192, entries) { return false; }
    let a = oci_archive_tar::lookup(entries, "oci-layout");
    let b = oci_archive_tar::lookup(entries, "index.json");
    if a < 0 && b < 0 {
        for e in entries { if e.name[..] == "oci-layout" || e.name[..] == "index.json" { return false; } }
        var extra = str("");
        if !docker_plan(data, entries, images, blobs, extra) { return false; }
        data.append(extra); return true;
    }
    return oci_plan(data, entries, images, blobs);
}
fn archive_plan(data: const u8[:], images: Resolved[>..]&, blobs: Stored[>..]&) -> bool {
    var entries: oci_archive_tar::Member[>..] = [];
    if data.len > 134217728 || !oci_archive_tar::catalog(data, data.len, 8192, entries) { return false; }
    return oci_plan(data, entries, images, blobs);
}
fn oci_plan(data: const u8[:], entries: const oci_archive_tar::Member[:], images: Resolved[>..]&, blobs: Stored[>..]&) -> bool {
    let a = oci_archive_tar::lookup(entries, "oci-layout");
    let b = oci_archive_tar::lookup(entries, "index.json");
    if a < 0 || b < 0 { return false; }
    let layout = entries[a]; let index = entries[b];
    var roots: Resolved[>..] = [];
    if !archive_roots(data[layout.start..layout.start + layout.size], data[index.start..index.start + index.size], roots) { return false; }
    var plan: Stored[>..] = []; var pending: Pending[>..] = [];
    for root in roots { pending.push(Pending { root.target, 0 }); }
    var visits = 0;
    while pending.len > 0 {
        let next = pending[pending.len - 1]; pending.pop(); visits += 1;
        let desc = next.desc;
        if next.depth > 16 || desc.size <= 0 { return false; }
        var seen = false;
        for prev in plan { if prev.desc.digest[..] == desc.digest[..] {
            if prev.desc.media[..] != desc.media[..] || prev.desc.size != desc.size { return false; }
            seen = true; break;
        } }
        if seen { continue; }
        let slot = oci_archive_tar::lookup(entries, str("blobs/sha256/", desc.digest[7..]));
        if slot < 0 { return false; }
        let e = entries[slot]; let bytes = data[e.start..e.start + e.size];
        if e.directory || !verify_blob(desc, bytes) { return false; }
        plan.push(Stored { desc, e.start });
        if kind_of(desc.media) != 0 {
            var refs: Descriptor[>..] = [];
            if children(desc, bytes, refs) != 0 || refs.len == 0 || visits + pending.len + refs.len > 4096 { return false; }
            if kind_of(desc.media) == 1 {
                if !platform_children(entries, refs, next.depth, pending) { return false; }
            } else {
                for child in refs { pending.push(Pending { child, next.depth + 1 }); }
            }
        }
    }
    images.clear(); images.append(roots); blobs.clear(); blobs.append(plan); return true;
}
fn link_children(socket: const u8[:], desc: const Descriptor&, bytes: const u8[:]) -> bool {
    let kind = kind_of(desc.media);
    if kind == 0 { return true; }
    var refs: Descriptor[>..] = [];
    if children(desc, bytes, refs) != 0 { return false; }
    for i in refs.len {
        let suffix = if kind == 1 { str("m.", i) } else if i == 0 { str("config") } else { str("l.", i - 1) };
        let key = str("containerd.io/gc.ref.content.", suffix);
        var info = str(""); bytes_field(info, 10, desc.digest);
        var pair = str(""); bytes_field(pair, 10, key); bytes_field(pair, 18, refs[i].digest);
        bytes_field(info, 42, pair);
        var mask = str(""); bytes_field(mask, 10, str("labels.", key));
        var req = str(""); bytes_field(req, 10, info); bytes_field(req, 18, mask);
        var reply = str("");
        if content_rpc(socket, "Update", req, reply) != 0 || field(field(reply, 1), 1) != desc.digest[..] { return false; }
    }
    return true;
}
fn put_image(socket: const u8[:], item: const Resolved&) -> bool {
    var image = str(""); bytes_field(image, 10, item.name);
    var d = str(""); bytes_field(d, 10, item.target.media); bytes_field(d, 18, item.target.digest);
    d.push(24); oci_pb::put(d, item.target.size as u64); bytes_field(image, 26, d);
    var req = str(""); bytes_field(req, 10, image); var reply = str("");
    var rc = image_rpc(socket, "Create", req, reply);
    if rc == 10 {
        var mask = str(""); bytes_field(mask, 10, "target"); bytes_field(req, 18, mask);
        reply.clear(); rc = image_rpc(socket, "Update", req, reply);
    }
    var saved = Descriptor { .. }; let raw = field(reply, 1);
    return rc == 0 && field(raw, 1) == item.name[..] && image_target(raw, saved) && saved.digest[..] == item.target.digest[..] && saved.size == item.target.size && saved.media[..] == item.target.media[..];
}
fn preload_archive(socket: const u8[:], name: const u8[:], raw: const u8[:], limit: i64, mirrors: const u8[:][:], out: Resolved[>..]&, report: PreloadReport&) -> i64 {
    var data = str(""); var images: Resolved[>..] = []; var plan: Stored[>..] = [];
    if mirrors.len > 32 || !unpack_tar(name, raw, limit, data) || !prepare_import(data, images, plan) { return 5; }
    var created = str("");
    if lease_call(socket, "Create", "", created) != 0 { return 8; }
    let lease = field(field(created, 1), 1);
    if lease.len == 0 { return 8; }
    var result = PreloadReport { stage: 1, .. };
    for i in plan.len {
        let blob = plan[plan.len - 1 - i]; let bytes = data[blob.start..blob.start + blob.desc.size];
        if ingest_blob(socket, lease, blob.desc, bytes) != 0 || !link_children(socket, blob.desc, bytes) { result.failed = 1; break; }
    }
    if result.failed == 0 {
        for item in images {
            if !put_image(socket, item) { fail_line(item.line, result); break; }
            result.resolved += 1;
        }
    }
    var release = str(""); bytes_field(release, 10, lease); var empty = str("");
    if lease_call(socket, "Delete", release, empty) != 0 { result.failed += 1; }
    if result.failed > 0 { report = result; return 8; }
    return publish_preload(socket, mirrors, images, result, out, report);
}
