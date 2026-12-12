# 有限域契约验证

- 实现提交 `568eca8d5823e14b9165bb6dfce7b7a5aa68325d`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为解析 OCI v2 镜像清单、配置和最多 64 个有序层，校验 tar、gzip 或 zstd 层描述符、SHA-256 及大小。check_store 按顺序读取本地内容寻址目录，报告首个不匹配的对象。单对象读取上限 64 MiB，不解压或启动实例。端到端使用合成载荷核对字节与顺序，不验证 tar 格式。 以纯 K gRPC 读取 containerd 索引与清单，遍历 SHA-256 描述符并按字段掩码更新来源标签。 通过 Images 服务更新固定标签、重打标签并限制替换次数。
- [独立判据及枚举](model.k) 生成 1330 个观察值，期望为真的有 109 个，为假的有 1221 个。
- 输入边界为破坏 SHA-256 规范文本的 71 个字节位置及不破坏对照，大小从 -1 到 4，共 432 例。验证配置拒绝后不覆盖旧清单，合法摘要仅在长度与内容均匹配时通过。 新增 4 类媒体 × 4 种文档 × 5 种读取事件 × 3 档深度 × 3 档计数，以及 5 个镜像名 × 4 种镜像源。两组边界 1171、1172。未证明任意网络调度、所有嵌套深度或并发更新。 保留 1172 项，新增 24 项别名、32 项固定状态与 102 项 gRPC 结果分类。边界 1329、1330。未证明并发线性一致性。
- 契约文件 SHA-256 为 `077702e7c55615fb9bcb47487f8a149f15707e2e03096e65a5022e5db407dc63`。

## 结果

```text
states: 2659 generated, 1330 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1329 Evaluate=1329
VERDICT: PASS
states: 2661 generated, 1331 distinct, 0 left on queue, depth 2
actions (times enabled): Done=1330 Evaluate=1330
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `if attempt == 0 { 10 } else { 11 }` 改为 `if attempt <= 1 { 10 } else { 11 }` 后，第 1275 号观察值出现反例。预期 0，实际 1，后置条件 0。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
