import std;
import container_oci from "..";
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() {
    let valid = "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    var k = 0;
    for i in 72 {
        var hash = str(valid); if i < 71 { hash[i] = 'z'; }
        for n in -1..5 {
            let doc = str("{\"schemaVersion\":2,\"config\":{\"mediaType\":\"application/vnd.oci.image.config.v1+json\",\"size\":", n, ",\"digest\":\"", hash, "\"},\"layers\":[]}");
            var out = container_oci::Manifest { count: 7, .. };
            let ok = container_oci::read_manifest(doc, out) == 0;
            let post = if ok { out.count == 0 && container_oci::verify_blob(out.config, "abc") == (n == 3) } else { out.count == 7 };
            law(k, i == 71 && n >= 0, ok, post); k += 1;
        }
    }
}
