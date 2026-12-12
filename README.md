# k-container-oci

K0962 · 镜像清单 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

解析 OCI v2 镜像清单、配置和最多 64 个有序层，校验 tar、gzip 或 zstd 层描述符、SHA-256 及大小。check_store 按顺序读取本地内容寻址目录，报告首个不匹配的对象。单对象读取上限 64 MiB，不解压或启动实例。端到端使用合成载荷核对字节与顺序，不验证 tar 格式。 以纯 K gRPC 读取 containerd 索引与清单，遍历 SHA-256 描述符并按字段掩码更新来源标签。 通过 Images 服务更新固定标签、重打标签并限制替换次数。 Images 回复最大 16 MiB。逐条预检后清理固定记录，列表最多 32768 项，单项最大 1 MiB。 通过 CRI 预拉取文本清单，命中时读取全部标签，按阶段固定、生成别名并设置来源。支持旧版 K3s 租约清理。 递归轮询 .txt，按稳定时间触发，支持可选 .cache.json、重启重新固定与删除清理。

## 使用与验证

在消费项目运行 `k add kense-labs/k-container-oci` 和 `k lock`，然后在源码中使用 `import container_oci;`。

[实现](container_oci.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

破坏 SHA-256 规范文本的 71 个字节位置及不破坏对照，大小从 -1 到 4，共 432 例。验证配置拒绝后不覆盖旧清单，合法摘要仅在长度与内容均匹配时通过。 新增 4 类媒体 × 4 种文档 × 5 种读取事件 × 3 档深度 × 3 档计数，以及 5 个镜像名 × 4 种镜像源。两组边界 1171、1172。未证明任意网络调度、所有嵌套深度或并发更新。 保留 1172 项，新增 24 项别名、32 项固定状态与 102 项 gRPC 结果分类。边界 1329、1330。未证明并发线性一致性。 新增 180 项完整与损坏的双记录列表预检，边界 1509、1510。 新增 190 项租约、缓存、阶段和引用判据，边界 1699、1700。 新增 192 项缓存组合，边界 1891、1892。未覆盖任意文件交错。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
