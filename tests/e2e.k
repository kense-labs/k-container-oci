import std;
import container_oci from "..";
import os;
fn main() {
    let text = """
    {"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json",
    "config":{"mediaType":"application/vnd.oci.image.config.v1+json","size":2,"digest":"sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a"},
    "layers":[
    {"mediaType":"application/vnd.oci.image.layer.v1.tar","size":3,"digest":"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"},
    {"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","size":5,"digest":"sha256:2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"}]}
    """;
    var image = container_oci::Manifest { .. };
    assert(container_oci::read_manifest(text, image) == 0 && image.count == 2);
    assert(container_oci::verify_blob(image.config, "{}"));
    assert(container_oci::verify_blob(image.layers[0], "abc") && container_oci::verify_blob(image.layers[1], "hello"));
    assert(!container_oci::verify_blob(image.layers[0], "hello") && !container_oci::verify_blob(image.layers[1], "HELLO"));
    let rc = container_oci::read_manifest("{\"schemaVersion\":1}", image);
    assert(container_oci::oci_diagnostic(rc) == "invalid manifest" && image.count == 2);
    var other = container_oci::Manifest { .. }; assert(container_oci::read_manifest(text, other) == 0);
    let folder = str("blobs-", random_seed()); assert(make_dir(folder)); defer delete_dir(folder);
    for i in 3 {
        let desc = if i == 0 { image.config } else { image.layers[i - 1] };
        let file = str(folder, "/", desc.digest[7..]); assert(write_file(file, if i == 0 { "{}" } else if i == 1 { "abc" } else { "hello" }));
    }
    assert(container_oci::check_store(other, folder) == 0);
    let file = str(folder, "/", other.layers[0].digest[7..]); assert(write_file(file, "bad"));
    assert(container_oci::check_store(other, folder) == 2);
    for i in 3 { let desc = if i == 0 { image.config } else { image.layers[i - 1] }; let path = str(folder, "/", desc.digest[7..]); assert(delete_file(path)); }
    assert(container_oci::check_store(image, folder) == 1);
    let target = container_oci::describe("application/vnd.oci.image.manifest.v1+json", text);
    var refs: container_oci::Descriptor[>..] = [];
    assert(container_oci::children(target, text, refs) == 0 && refs.len == 3);
    assert(refs[0].digest[..] == image.config.digest[..] && refs[2].digest[..] == image.layers[1].digest[..]);
    assert(container_oci::children(target, "wrong", refs) == 5 && refs.len == 3);
    assert(container_oci::get_digests("", target, refs) == 8 && refs.len == 3);
    var req = str("");
    assert(container_oci::source_request(target.digest, "localhost/test/image:t", ["example.org:5000"], req));
    assert(container_oci::has_source(req, target.digest, "localhost", "test/image"));
    assert(!container_oci::has_source(req, target.digest, "localhost", "wrong"));
    assert(!container_oci::source_request(target.digest, "localhost/test/image", ["example.org"], req));
    assert(container_oci::has_source(req, target.digest, "example.org:5000", "test/image"));
    var aliases: container_oci::ImageName[>..] = [];
    assert(container_oci::image_tag_names("nginx:1.29.4", target.digest, ["registry.example.com/", "registry.example.com"], aliases));
    assert(aliases.len == 3 && aliases[1].value[..] == "registry.example.com/library/nginx:1.29.4");
    assert(!container_oci::image_tag_names(str("nginx@", target.digest[..]), target.digest, ["registry.example.com"], aliases) && aliases.len == 3);
    assert(container_oci::image_tag_names("registry.example.com/mirror/library/nginx:1", target.digest, ["registry.example.com/mirror"], aliases) && aliases.len == 1);
    var raw = str("old");
    assert(container_oci::get_image("", "localhost/image:1", raw) == 8 && raw == "old");
    assert(container_oci::alias_decision(1, 10) == 11);
    var page = str("");
    var descriptor = str(""); container_oci::bytes_field(descriptor, 10, target.media); container_oci::bytes_field(descriptor, 18, target.digest);
    descriptor.append("\x18\x08");
    var pin = str(""); container_oci::bytes_field(pin, 10, "io.cattle.k3s.pinned"); container_oci::bytes_field(pin, 18, "pinned");
    for i in 512 {
        var record = str(""); container_oci::bytes_field(record, 10, str("localhost/fixture:", i));
        container_oci::bytes_field(record, 18, pin); container_oci::bytes_field(record, 26, descriptor);
        container_oci::bytes_field(page, 10, record);
    }
    var batch: container_oci::ImageName[>..] = [];
    assert(page.len > 65530 && container_oci::pinned_names(page, batch) == 0 && batch.len == 512);
    assert(container_oci::pinned_names(page[..page.len - 1], batch) == 8 && batch.len == 512);
    assert(container_oci::pinned_names("", batch) == 0 && batch.len == 0);
    print("E2E OK");
}
