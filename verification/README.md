# 有限域契约验证

- 实现提交 `8643413c1c4d3eaa2e3915f8f779c704eec20410`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为解析 OCI v2 镜像清单、配置和最多 64 个有序层，校验 tar、gzip 或 zstd 层描述符、SHA-256 及大小。check_store 按顺序读取本地内容寻址目录，报告首个不匹配的对象。单对象读取上限 64 MiB，不解压或启动实例。端到端使用合成载荷核对字节与顺序，不验证 tar 格式。 以纯 K gRPC 读取 containerd 索引与清单，遍历 SHA-256 描述符并按字段掩码更新来源标签。 通过 Images 服务更新固定标签、重打标签并限制替换次数。 Images 回复最大 16 MiB。逐条预检后清理固定记录，列表最多 32768 项，单项最大 1 MiB。 通过 CRI 预拉取文本清单，命中时读取全部标签，按阶段固定、生成别名并设置来源。支持旧版 K3s 租约清理。 递归轮询 .txt，按稳定时间触发，支持可选 .cache.json、重启重新固定与删除清理。 支持完整 OCI layout 的 tar、gzip、Zstandard 和 LZ4 归档预检、带租约的分块写入与镜像发布。
- [独立判据及枚举](model.k) 生成 2066 个观察值，期望为真的有 151 个，为假的有 1915 个。
- 输入边界为破坏 SHA-256 规范文本的 71 个字节位置及不破坏对照，大小从 -1 到 4，共 432 例。验证配置拒绝后不覆盖旧清单，合法摘要仅在长度与内容均匹配时通过。 新增 4 类媒体 × 4 种文档 × 5 种读取事件 × 3 档深度 × 3 档计数，以及 5 个镜像名 × 4 种镜像源。两组边界 1171、1172。未证明任意网络调度、所有嵌套深度或并发更新。 保留 1172 项，新增 24 项别名、32 项固定状态与 102 项 gRPC 结果分类。边界 1329、1330。未证明并发线性一致性。 新增 180 项完整与损坏的双记录列表预检，边界 1509、1510。 新增 190 项租约、缓存、阶段和引用判据，边界 1699、1700。 新增 192 项缓存组合，边界 1891、1892。未覆盖任意文件交错。 保留 1892 项，新增末块标志×3 种动作×3 种偏移×2 种摘要×4 种帧组合，以及 2 种布局版本×3 种数量×5 种名称。边界 2065、2066。未穷举压缩流、远端中断或 GC 交错。
- 契约文件 SHA-256 为 `9536908c6f427b842ec83138c7f4cfcbea1722aafb43b0bb41616c99c16298b5`。

## 结果

```text
states: 4131 generated, 2066 distinct, 0 left on queue, depth 2
actions (times enabled): Done=2065 Evaluate=2065
VERDICT: PASS
states: 4133 generated, 2067 distinct, 0 left on queue, depth 2
actions (times enabled): Done=2066 Evaluate=2066
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `(!final || hash == digest)` 改为 `(!final || canonical(hash))` 后，第 2024 号观察值出现反例。预期 0，实际 1，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
