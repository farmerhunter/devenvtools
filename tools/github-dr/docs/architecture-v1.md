# GitHub DR v1 架构

状态：`proposed`，等待 Human review 的详细设计

架构 gate：[devenvtools #2](https://github.com/farmerhunter/devenvtools/issues/2)

Epic：[devenvtools #3](https://github.com/farmerhunter/devenvtools/issues/3)

本文档是一项设计交付物。它不表示 issue #2 已被接受，不释放任何实现 issue，也不授权 live GitHub 读取、backup、restore、external snapshot、deployment 或 remote write。

## 1. 目的与设计状态

GitHub DR 是一个个人灾难恢复工具，用于在 GitHub 之外保存所选 GitHub account 和 organization 内容。v1 的目标是建立可验证、platform-neutral 的 archive，同时保留未来 reader 和 restore/export adapter 所需的 lossless GitHub evidence。

当前仓库是由多个独立 utility 组成的 toolbox。GitHub DR 是该 toolbox 内一个拟议的独立 Python CLI。本文档使用以下分类：

| 分类 | 含义 |
| --- | --- |
| 当前 | 截至本文档编写时的仓库事实。 |
| v1 决策 | 提交给 Human、等待在 issue #2 中接受的 contract。 |
| 未来 | v1 之后预计提供、但受本设计约束的能力。 |
| 延后 | 明确不属于 v1，且本设计不暗示已经具备的能力。 |
| 未知 | 需要 API probe、Human 选择或实现证据才能确定。 |

### 1.1 当前事实

- 仓库根目录包含 standalone shell utilities 和 `codex-backup.py`。
- 仓库不存在 root-level Python package 或 root `pyproject.toml`。
- 现有 utilities 各自具有独立的执行方式和兼容性预期。
- GitHub issue #2 是开放的架构 gate。本文档不授权任何实现。

### 1.2 v1 目标

- Inventory 所选 GitHub owners、repositories 和 Projects v2 resources。
- 通过 read-only adapter 收集 Git、Wiki、LFS、GitHub metadata、assets 和 Projects v2 evidence。
- 同时保留 provider-neutral records 与 lossless provider-raw evidence。
- 组装一个新的 immutable local snapshot，并在发布前完成验证。
- 显式生成 completeness、unsupported capability 和 failure evidence。
- 将 completed、verified snapshot 交给 external backup system，但不将该系统嵌入 core。
- 定义未来 restore/export contract 与 recovery drill，但不实现 remote restore。

### 1.3 v1 非目标

- 不执行 restore、import、replay 或 migration 到 GitHub 或其他 forge。
- 不执行 `push --mirror` 或任何其他 remote mutation。
- 不执行 overwrite、repair、merge、prune、retention management 或 deletion。
- 不提供 scheduler、daemon、unattended runtime、deployment、release 或 automatic external snapshot。
- 不备份 secrets。Authentication material 永远不是 archive 内容。
- 不声称跨 API 的 GitHub 状态具有 transactional consistency。
- 不声称 provider-neutral records 能够重建 GitHub-only semantics。

## 2. 架构不变量

以下不变量比具体 library 或 CLI framework 更重要：

1. **读取权限与写入权限分离。** Collector 可以读取 provider，但不能发布 archive。Assembler 可以写入新的 local archive，但没有 provider credential 或 network access。Verifier 读取 archive，但不能 repair。
2. **Raw evidence 是 provider semantics 的权威证据。** Normalized records 用于 portable reading 和 indexing；它们永远不替代 GitHub raw responses、Git objects 或下载的原始 bytes。
3. **Snapshot 是否成功只能相对于明确的 capture plan 判断。** Required capabilities 必须 `complete`。Optional 或不可观测 capabilities 必须在 collection 前声明，并以 gap 形式报告。
4. **不修改任何已有 destination。** 所有成功 backup output 都必须从同一 filesystem 的 staging，通过 atomic rename 发布到原本不存在的 destination。
5. **Failure 是证据，而不是空结果。** Pagination error、permission gap、unavailable API、missing tool 和 partial download 都必须显式表达。
6. **不存在隐式 activation。** Real authentication、real account data、actual destination、external storage、scheduling、restore 和 remote write 分别保留为独立 Human gate。
7. **读取 archive 不依赖 GitHub DR runtime state。** JSON、JSON Lines、Git repositories、普通 files 和 SHA-256 indexes 是 durable substrate。

## 3. 用户 workflows

以下 commands 是拟议的 interaction contract，不是已实现 interface。具体 option 拼写可以在 review 中调整，但不得削弱 gate。

### 3.1 Inventory workflow

目的：在尝试 backup 前，确定请求 scope 包含哪些内容，以及哪些 capabilities 可以被观测。

```text
用户选择 fixture 或已批准的 owner scope
  -> CLI 加载 non-secret config
  -> auth boundary 解析已批准的 credential source
  -> inventory collectors 枚举 owners/repos/projects
  -> capability probe 记录 observable、unsupported、denied 和 unavailable
  -> CLI 写入或显示 InventoryPlan
  -> 不产生 final snapshot
```

拟议形式：

```sh
github-dr inventory --fixture tests/fixtures/account-small
github-dr inventory --config github-dr.toml --output-plan inventory-plan.json
```

Fixture 形式可在实现阶段使用。第二种形式会使用 real token/session 和 real account data，因此即使 output 仅输出到 stdout，也必须经过 Human gate。

Inventory output 必须包含：

- 所选 owner、repository 和 project scope；
- 请求的 capability profile，以及每项 capability 属于 required、conditional、optional 还是 deferred；
- 已观测 resource counts 和 pagination evidence；
- 所需 authentication permissions，但不暴露 credentials；
- 缺失的 local tools，例如 `git` 或 Git LFS；
- 用于绑定后续 checkpoints 的 capture-plan digest。

### 3.2 Fixture backup workflow

目的：在没有 credentials、network access 或 real user data 的条件下，运行完整 local pipeline。

```mermaid
flowchart LR
    F[Fixture provider] --> C[Collectors]
    C --> B[有界 collection bundle]
    B --> A[Archive assembler]
    A --> S[同级 staging directory]
    S --> V[Verifier]
    V -->|通过| P[Atomic publish 到新的 fixture destination]
    V -->|失败| H[保留或 quarantine staging；不产生 final snapshot]
```

拟议形式：

```sh
github-dr backup --fixture tests/fixtures/account-small --destination /tmp/github-dr-fixture-v1
```

Fixture data 必须是 synthetic data 或明确获准使用的 test data。Fixture mode 必须拒绝 real auth config，且不得调用 network。

### 3.3 Verify workflow

目的：不访问 provider、不修改 snapshot，独立检查一个已有 snapshot。

```sh
github-dr verify /path/to/snapshot
```

Verification 检查 archive structure、schema versions、path safety、file indexes、checksums、record identifiers、relation targets、raw-evidence pointers、blob references、capability outcomes、pagination evidence 和 final publication state。默认将 report 输出到 stdout。写入单独 report 时必须指定一个新的 output path；不得写入正在验证的 snapshot。

### 3.4 Live canary workflow

目的：在 account-wide backup 之前，证明 read-only collectors 能够在刻意缩小的 real scope 上工作。

默认设计交付物是 plan，而不是执行：

```sh
github-dr canary plan --config github-dr.toml --scope OWNER/TEST-REPO
```

Plan 必须显示：

- 精确的 owner/repository/project scope；
- credential source 和 required scopes，但不显示 token value；
- 请求的 endpoints/capabilities；
- 预计 request 数量和 pagination limits；
- 精确的新 local destination；
- 将被存储的 data classes；
- stop conditions 和 cleanup decision；
- 执行所需的明确 Human authorization phrase。

执行 canary 是单独的 Human gate。Canary 成功不授权更大 scope、scheduled run 或 production backup path。

### 3.5 External snapshot workflow

目的：将 completed local snapshot 移入另一个 failure domain。

```text
GitHub DR 发布 complete local snapshot
  -> Human review VerificationReport 和 destination
  -> external restic 或 Borg command 将 snapshot 作为普通 files 读取
  -> external tool 创建自己的 encrypted snapshot
  -> external tool 执行自己的 check/readback
```

GitHub DR v1 不调用 restic 或 Borg。它可以记录 command template，并输出稳定的 snapshot path 和 manifest digest。Repository initialization、credentials、remote endpoint、retention、prune/forget 和 remote write 均在 process 外，且分别受 Human gate 约束。

### 3.6 未来 restore/export workflow

Restore 明确分为两步：

```text
Verified archive
  -> offline reader 在新的 local drill directory 中重建 portable resources
  -> LossinessReport 比较 source semantics 与 target capabilities
  -> Human review target、mappings、conflicts 和 irreversible effects
  -> 未来的 target adapter 在新授权下执行 remote write
```

Offline 步骤不得要求 GitHub credentials。未来 remote adapter 不得从 backup 的存在推断写入权限。它必须要求 target-specific plan 和 Human approval。

## 4. Component 边界与数据流

```mermaid
flowchart TB
    U[用户] --> CLI[CLI / workflow orchestration]
    CLI --> CFG[Config loader 与 validator]
    CLI --> AUTH[Auth boundary]
    CFG --> PLAN[InventoryPlan / CapturePlan]
    AUTH --> COL[Provider collectors]
    PLAN --> COL
    GH[GitHub APIs 和 Git endpoints] --> COL
    COL --> BUNDLE[有界 Collection Bundle]
    BUNDLE --> ASM[Archive assembler]
    ASM --> STAGE[同一 filesystem 的 staging]
    STAGE --> VER[独立 verifier]
    VER -->|已验证且允许发布| FINAL[Complete local snapshot]
    VER -->|失败或不完整| HOLD[Held staging 与诊断 evidence]
    FINAL -. 显式 external command .-> SINK[restic 或 Borg]
```

### 4.1 CLI 与 orchestration

职责：

- 解析用户 intent，并且只选择一个 workflow；
- 在 network 或 filesystem mutation 前加载并验证 config；
- 显示 capture plan 和 gate requirements；
- 在 components 之间传递 immutable value objects；
- 将 domain outcomes 映射为稳定 exit codes 和人类可读 summaries；
- 不包含 GitHub endpoint logic、archive serialization logic 或 credential values。

拟议 command surface：

| Command | v1 状态 | Provider access | Final write |
| --- | --- | --- | --- |
| `inventory --fixture` | v1 | 无 | 无 |
| `inventory --config` | v1，受 Human gate 约束 | Read-only | 可选的新 plan file |
| `backup --fixture` | v1 | 无 | 新 fixture snapshot |
| `backup --config` | v1，受 Human gate 约束 | Read-only | 新 real snapshot |
| `verify` | v1 | 无 | 默认无 |
| `canary plan` | v1 | 不调用 provider | 可选的新 plan file |
| `canary run` | 未来 gated operation | Read-only | 新 canary snapshot |
| `restore` / `export` | 延后 | 取决于 target | v1 禁止 |

### 4.2 Configuration

Configuration 是 declarative 且 non-secret 的。它选择 scope、capability policy、limits 和 output behavior。概念性 configuration 如下：

```toml
schema_version = 1

[source]
provider = "github"
owners = ["fixture-owner"]
repositories = ["fixture-owner/example"]
include_projects_v2 = true

[capabilities]
profile = "v1-core"
projects_v2_views = "optional"
discussions = "deferred"
packages = "deferred"

[auth]
mode = "none"

[limits]
max_pages_per_resource = 1000
max_blob_bytes = 1073741824

[output]
destination = "/tmp/github-dr-fixture-v1"
```

规则：

- Token values、passwords、private keys、restic passwords 和 Borg passphrases 都是非法 config fields。
- Relative paths 基于 config file directory 解析，并以 canonical 形式记录在 plan 中。
- 会改变 collection scope 的 defaults 必须显示在 plan 中；不得静默扩大 scope。
- 不提供 general-purpose environment interpolation。Auth boundary 可在授权后读取一个明确命名的 environment variable，但其 value 不得复制到 config、logs、evidence 或 archive。
- Config validation 必须在 credential resolution 或 destination creation 之前完成。

### 4.3 Authentication boundary

Auth boundary 将已批准的 credential source 转换为 ephemeral request authorization。拟议 modes：

- `none`：仅用于 fixtures 和 offline verification；
- `env`：读取一个已配置的 environment-variable name，绝不读取 config 中的 literal value；
- `gh`：通过受控 subprocess 或 token handoff 使用已有 `gh auth` session；
- `github_app`：延后到 installation-token lifecycle 和 permissions 完成设计之后。

每个非 `none` mode 都必须经过 Human gate。该 boundary 必须：

- 报告 credential source 和推断出的 permissions，但不暴露 secret bytes；
- 从 diagnostics 中 redact `Authorization`、cookies、signed URLs、query secrets 和敏感 subprocess environment values；
- 仅在 request lifetime 内将 tokens 保留在 memory；
- 防止 collectors 序列化 request headers；
- 当 required permission 无法证明时，在 collection 前停止；
- 在 provider 能区分时，区分 `permission_denied` 与 `not_found`，否则记录 `unknown_visibility`。

Source content 本身可能包含 sensitive 或 private data。不得静默 redact，因为这会使 archive 变得 lossy。Transport credentials 和 diagnostic secrets 必须排除；被选择的 source data 必须完整保留，并按 backup data 保护。

### 4.4 Collectors

Collectors 是 provider-specific、read-only adapters。独立的 collector families 覆盖：

- account/repository/project inventory；
- Projects v2 GraphQL resources；
- Git repositories、refs、Wiki 和 LFS；
- repository metadata 和 binary assets。

Collector 接收 `CapturePlan`、auth capability，以及仅能写入其 assigned bundle 的空 bundle writer。它可以创建 bounded spool files，但不能选择或访问 final archive destination。

Collectors 必须保留：

- 已移除 secrets 的 request descriptors；
- client 可提供时，在 normalization 前取得的 raw response bytes；
- response timestamps、status、media type、API version 和选定的 non-secret headers；
- page sequence 和 terminal pagination evidence；
- normalized record envelopes 和 relations；
- blob bytes 或显式 failed/missing evidence；
- per-capability 和 per-resource outcomes。

Collectors 绝不能：

- 调用 write-capable provider methods；
- 执行 unbounded pagination 或 redirects；
- 修改 Git remotes；
- push refs 或 LFS objects；
- 将 missing permission 解释为空 collection；
- 发布或修改 final snapshot。

### 4.5 有界 Collection Bundle

Bundle 是 network-capable collectors 与 network-free assembler 之间的 handoff。它不是成功 backup，并且必须在视觉和结构上都与 final snapshot 区分。

Bundle 属性：

- 一个 run ID 和 capture-plan digest；
- 固定的 maximum page、record、blob-byte 和 elapsed-time budgets；
- append-only、collector-owned spool areas；
- raw evidence、normalized records、relations、blobs 和 outcome journals；
- 标识 completed pages/resources 及其 hashes 的 checkpoints；
- 不包含 `complete` marker，也不使用 final snapshot name；
- 可以 offline verify 和 inspect，但不得宣称为 backup。

### 4.6 Archive assembler

Assembler 不具备 auth 或 network capability。它验证 bundle structure，拒绝 cross-run 或 capture-plan mismatch，对 portable records 执行 canonicalization，按 content digest deduplicate blobs，建立 indexes，并在 sibling staging 下创建 candidate snapshot。

它不得 repair collector output。具有不同 source identity 的重复 stable ID、缺失 raw pointer、冲突 relation 或缺失 required blob，均属于 assembly failure。

### 4.7 Verifier

Verifier 是独立 offline reader。Runtime 不依赖 collector imports，并且必须能够验证在另一个 supported platform 上生成的 archive。

检查包括：

- 安全 relative paths、file types、permissions policy，以及不存在 symlink escape；
- schema 与 format compatibility；
- file-list completeness 和 SHA-256 digests；
- stable-ID uniqueness 和 relation integrity；
- raw-evidence 与 blob references；
- pagination terminal proof 和 count reconciliation；
- capability-policy satisfaction；
- Git object integrity evidence 和 LFS/Wiki outcomes；
- publication marker 和 manifest consistency。

Verifier failure 永远不改变 archive。Repair 不是 verifier mode。

### 4.8 External sink boundary

External sink 仅接收已 complete 的 local snapshot path 及其 manifest digest。它不接收 GitHub credentials。GitHub DR v1 不调用 sink，也不将 sink retention 解释为 archive completeness。

External sink success 需要来自所选 tool 的独立 evidence，例如 repository check、snapshot listing 和 restore readback。这些不属于 v1 core readiness。

## 5. Archive format v1

### 5.1 Directory layout

```text
github-dr-snapshot-v1/
  manifest/
    snapshot.json
    files.sha256
    schemas/
      inventory-v1.schema.json
      record-envelope-v1.schema.json
      relation-v1.schema.json
      pagination-v1.schema.json
      verification-report-v1.schema.json
  inventory/
    capture-plan.json
    inventory.json
    capabilities.json
  records/
    github/
      repository.jsonl
      issue.jsonl
      pull-request.jsonl
      project-v2.jsonl
      project-v2-item.jsonl
  relations/
    relations.jsonl
  evidence/
    github/
      rest/
        <request-id>/<page-number>.json
      graphql/
        <request-id>/<page-number>.json
      git/
        <repository-record-id>/refs.json
        <repository-record-id>/fsck.json
      lfs/
        <repository-record-id>/objects.jsonl
  repositories/
    <repository-record-id>/repo.git/
    <repository-record-id>/wiki.git/
  blobs/
    sha256/<first-two-hex>/<remaining-hex>
  reports/
    verification.json
    limitations.json
  COMPLETE
```

`records/github/*.jsonl` 的准确集合取决于 capability。缺失的 optional record kinds 必须在 `capabilities.json` 中表达；仅凭文件不存在不能作为 evidence。

`COMPLETE` 是一个小型 deterministic marker，包含 manifest digest 和 format version。它只能在 final verification 后写入 staging，并在 atomic publication 前纳入最后一次 verification pass。

### 5.2 Snapshot manifest

概念性示例：

```json
{
  "format": "github-dr-snapshot",
  "format_version": "1.0",
  "schema_set": "v1",
  "run_id": "018f-example-uuid",
  "created_at": "2030-01-01T00:00:00Z",
  "collection_window": {
    "started_at": "2030-01-01T00:00:00Z",
    "ended_at": "2030-01-01T00:10:00Z",
    "transactional": false
  },
  "capture_plan_sha256": "<hex>",
  "source": {"provider": "github", "owners": ["fixture-owner"]},
  "outcome": "complete",
  "required_capabilities_complete": true,
  "capability_summary": {
    "complete": 12,
    "unsupported": 1,
    "unavailable": 0,
    "partial": 0,
    "failed": 0
  },
  "counts": {"records": 123, "relations": 210, "blobs": 7},
  "files_index": {
    "path": "manifest/files.sha256",
    "sha256": "<hex>"
  },
  "verification_report": {
    "path": "reports/verification.json",
    "sha256": "<hex>"
  }
}
```

为避免 self-hash cycle，`files.sha256` 覆盖除 `snapshot.json`、`files.sha256` 和 `COMPLETE` 之外的所有 immutable archive content。`snapshot.json` 记录 index 和 verification-report digests。`COMPLETE` 记录最终 `snapshot.json` digest。Verifier 验证该 chain，然后验证每个 indexed file。

### 5.3 Portable record envelope

```json
{
  "schema": "github-dr/record-envelope/v1",
  "record_id": "gdr1:sha256:<hex>",
  "provider": "github",
  "kind": "issue",
  "source_identity": {
    "namespace": "github-node-id",
    "value": "I_example"
  },
  "locator": {
    "owner": "fixture-owner",
    "repository": "example",
    "number": 42
  },
  "captured_at": "2030-01-01T00:02:00Z",
  "portable": {
    "title": "Example issue",
    "state": "open",
    "created_at": "2029-12-01T00:00:00Z"
  },
  "raw_evidence": [
    {
      "path": "evidence/github/graphql/request-7/0001.json",
      "json_pointer": "/data/repository/issues/nodes/0",
      "sha256": "<hex>"
    }
  ],
  "blob_refs": [],
  "collection_outcome": "complete"
}
```

Portable object 应保持保守。Provider-only fields 必须保留在 raw evidence，直到其 cross-provider 含义获得证明。

### 5.4 Stable identifiers

`record_id` 按以下方式 deterministic 生成：

```text
gdr1:sha256:SHA256(provider NUL kind NUL source-identity-namespace NUL source-identity-value)
```

规则：

- 可用时优先使用 immutable GitHub GraphQL node IDs。
- 否则使用已记录的 native identity tuple，例如 owner ID + repository ID + issue number。
- URLs 和 mutable names 是 locators，不是 primary identity。
- Git refs 使用 repository record ID + full ref name。Git objects 使用 native object IDs，并命名 algorithm。
- Identity algorithm 变化时必须使用新的 ID namespace，不得 in-place reinterpretation。
- `source_identity` 保持可见，以便未来 reader 审计 derived hash。

### 5.5 Relations

Relations 是 first-class records，而不是只嵌套在其他 fields 中：

```json
{
  "schema": "github-dr/relation/v1",
  "type": "issue_has_comment",
  "from": "gdr1:sha256:<issue>",
  "to": "gdr1:sha256:<comment>",
  "raw_evidence": {
    "path": "evidence/github/rest/request-9/0002.json",
    "json_pointer": "/3"
  }
}
```

Relation types 在同一 major format version 内只能 append。Reader 必须保留未知 relation types。Missing target 属于 verification failure；仅当 capability policy 明确允许 external reference 时例外，此时 relation 使用 `external_locator` 并声明原因。

### 5.6 Provider-raw evidence

Raw evidence 在 normalization 前捕获；client 能提供 response bytes 时，必须 byte-for-byte 存储。每个 page 记录一个 companion request descriptor，包含：

- provider API family 和 version；
- HTTP method 或 GraphQL operation name；
- 已移除 secrets 和敏感 query values 的 endpoint template；
- request start/end timestamps；
- response status 和 media type；
- 选定的 non-secret rate-limit 和 pagination headers；
- response-body SHA-256；
- parser version 和从该 page 派生的 normalized record IDs。

Authorization headers、cookies、tokens、signed asset URLs 和 secret-bearing request bodies 禁止进入 evidence。如果 asset download 需要 signed URL，archive 存储 downloaded bytes 和 redacted origin descriptor，而不是 live signature。

### 5.7 Content-addressed blobs

Binary assets 和其他 opaque bytes 按 SHA-256 digest 存储。Blob metadata 记录：

- digest、byte size、media type 和作为 metadata 的 original filename；
- source record 和 raw download evidence；
- download status、已移除敏感 parameters 的 redirects，以及 timestamps；
- source 是否提供 independent digest；
- truncation 或 configured size-limit outcomes。

两个相同 byte sequences 共用一个 blob。Filename collision 不能 overwrite content。Required blob 超出 limit 时，该 capability 为 `partial` 并阻止 publication，除非 capture plan 在 collection 前已将该 blob class 声明为 optional。

### 5.8 Pagination evidence

每个 paginated operation 生成一个 `PaginationJournal`：

```json
{
  "schema": "github-dr/pagination/v1",
  "request_id": "request-7",
  "strategy": "graphql-cursor",
  "pages": [
    {"sequence": 1, "input_cursor_hash": null, "item_count": 100, "has_next": true},
    {"sequence": 2, "input_cursor_hash": "<hex>", "item_count": 23, "has_next": false}
  ],
  "terminal": true,
  "observed_total": 123,
  "reported_total": 123,
  "outcome": "complete"
}
```

Cursor values 可能泄露 provider state，因此必须 hash；只有 held checkpoint 必须使用准确 value 时例外。Resume cursors 只存在于 staging checkpoints 中，complete archive 不保留它们，除非它们被明确分类为 non-sensitive evidence。

Page budget、time budget、rate limit、API error、inconsistent cursor、repeated page 或 count reconciliation 任一失败，pagination 都是不完整的。没有 terminal proof 的空 output 不是 `complete`。

### 5.9 Format evolution

- Format version 使用 `major.minor`。
- Minor revision 可以增加 optional fields、record kinds、relation types 或 schemas。Reader 在复制时必须保留未知 fields，且不得拒绝未知 optional record kinds。
- 删除或重定义 required field、ID algorithm、checksum chain、path contract 或 state meaning 时，必须升级 major version。
- 每个 snapshot 内嵌验证其 records 所需的 schemas。
- Archives 是 immutable。Upgrade 必须创建新的 derived snapshot，并通过 provenance 指向 source snapshot；绝不重写旧 snapshot。
- Raw evidence 在 normalization upgrade 中保持 immutable。
- 未来 migration tool 必须生成 transformation report、old/new manifest digests、changed semantics 和 lossiness declarations。

## 6. State、failure、checkpoint 与 publication semantics

### 6.1 两个正交的 state 轴

Pipeline phase 与 capability outcome 相互独立。

Pipeline phases：

```text
planned -> collecting -> collected -> assembled -> verified -> published
                         \-> held
```

Capability outcomes：

| Outcome | 含义 | Required capability 是否允许发布？ |
| --- | --- | --- |
| `complete` | 已完成 terminal enumeration，并取得所有 required bytes/evidence。 | 是 |
| `partial` | 已取得部分数据，但 terminal completeness 未证明或 bytes 缺失。 | 否 |
| `unsupported` | Provider/tool 没有可观测、受支持的 interface。 | 仅当 collection 前已声明为 optional。 |
| `unavailable` | Capability 应当存在，但因 tool、network、rate-limit 或 transient provider state 当前无法访问。 | 否 |
| `permission_denied` | Credential 无法读取请求的 capability。 | 否 |
| `failed` | 确定性的 collection、assembly 或 verification error。 | 否 |
| `deferred` | 明确不在 capture profile 内，且从未尝试。 | 不评估 |

只有所有 required 和 conditionally required capabilities 均为 `complete`，published snapshot 的 manifest outcome 才能是 `complete`。Optional `unsupported` 或 `deferred` capabilities 必须保持显示在 `limitations.json` 中；不得静默转换为 `complete`。

### 6.2 Conditional requirements

有些 capabilities 仅在 inventory 发现其存在后成为 required：

- 所选 repository 存在可观测 Wiki 时，Wiki 为 required。
- 所选 Git refs 包含 LFS pointers，或 repository evidence 表明使用 LFS 时，LFS 为 required。
- 所选 releases 声明 assets 时，release assets 为 required。
- 所选 Project 包含 fields/items 时，Project item field values 为 required。

无法判断 condition 是否适用时，结果必须是 `partial` 或 `unavailable`，不能是 `not applicable`。

### 6.3 Checkpoints

Checkpoints 仅存在于 staging 中，用于 bounded diagnosis 或显式请求的 resume。每个 checkpoint 绑定：

- run ID；
- capture-plan digest；
- source scope digest；
- collector 和 schema versions；
- completed resource/page identifiers 与 evidence digests；
- non-secret rate-limit state；
- 必要时使用的 held cursor material；
- next safe action。

规则：

- Process restart 后不 automatic resume。
- Resume 要求 explicit command、plan/source/version 完全匹配、final destination 不存在，并重新验证所有 completed checkpoint artifacts。
- Scope、permissions、collector version 或 schema 发生变化时必须开始新 run。
- Checkpoint 不得复制进 final archive 作为 completion proof。
- Stale staging 必须保留或 quarantine 供 Human 检查。删除它属于单独的 destructive action。

### 6.4 Atomic publication sequence

1. 在解析 credentials 或创建 output 前，验证 config、scope、limits、destination、free space 和 Human gate。
2. 拒绝 `/`、user home directory、source/destination overlap、symlinked parent escape，以及任何已存在的 final destination。
3. 在 destination filesystem 上创建 mode `0700` 的 sibling staging directory。
4. 收集到 bounded bundle subdirectories，并持续写入 append-only checkpoints。
5. 关闭 collector writers，并 reconcile required capability outcomes。
6. 组装 canonical records、relations、blobs、schemas、reports 和 file index。
7. 对 staging 运行完整 offline verification。
8. 写入 final `snapshot.json` 和 `COMPLETE`，然后运行最终 checksum/manifest verification pass。
9. 在 platform 支持时 flush files 和相关 directories。
10. 将 staging atomic rename 到此前不存在的 destination。
11. 以 read-only 方式重新打开 published destination，并确认 `COMPLETE` 和 manifest digest。

Rename 前任一步骤失败，都不得出现 final destination。如果 post-rename readback 失败，报告 `publication_uncertain` 并停止；不得 delete、overwrite、rename back 或 automatic retry。

### 6.5 精确的 fail-closed 行为

- Authentication 存在歧义：collection 前停止。
- Requested scope 超过 approved plan：collection 前停止。
- Destination 已存在或不安全：创建 staging 前停止。
- Network/API/pagination/resource error：标记准确 capability/resource，hold staging，不 publication。
- Optional capability 缺失：仅当 collection 前已声明 optional 且 limitations 显式记录时才允许 publication。
- Required raw evidence 或 blob 缺失：assembly failure。
- Duplicate identity 对应冲突内容：assembly failure。
- Schema、checksum、path、relation 或 Git integrity 失败：verification failure。
- Rate-limit exhaustion：checkpoint 并 hold；不得静默 truncate。
- Crash：保留 non-authoritative staging；不得将 directory existence 视为 success。
- External sink 失败：local snapshot 保持不变；core 不 retry 或 cleanup。

## 7. v1 source scope 与 capability matrix

Capture profile 决定哪些 selected owners、repositories 和 Projects 属于 scope。`v1-core` 拟采用以下 capability policy：

| Capability | Source | v1 policy | Evidence/output | 已知限制 |
| --- | --- | --- | --- | --- |
| Owner/repository inventory | REST/GraphQL | Required | Raw pages、repository records、pagination journal | Visibility 取决于 credential。 |
| Repository Git refs/objects | Git smart protocol | 每个 selected repo 均 Required | Bare mirror、refs、object integrity report | 不包含 metadata；禁止 push。 |
| Wiki Git repository | Git | Conditional required | Bare Wiki repository 或 explicit absence evidence | Wiki availability 可能不同于 repo setting。 |
| Git LFS objects | Git LFS | Conditional required | Object inventory、content-addressed bytes 或 verified LFS store、fetch report | 需要 local LFS support 和 authorization。 |
| Issues and comments | REST/GraphQL | Required | Raw pages、portable records、relations | Timeline event coverage 因 API 而异。 |
| Pull requests | REST/GraphQL | Required | PRs、reviews、review comments、relations | Merge refs 和 deleted heads 需要显式 evidence。 |
| Labels and milestones | REST | Required | Records 和 issue relations | Colors/descriptions 保留在 raw evidence。 |
| Releases and assets | REST + asset download | Conditional required | Release records、asset blobs | Signed URLs 必须 redact。 |
| Repository settings | REST/GraphQL | 可观测时 Required | Raw settings、normalized subset | 某些 admin fields 需要更广 permissions。 |
| Branch protection/rulesets | REST/GraphQL | Initial canary 中 Optional；v1 readiness 前目标为 Required | Raw rules 和 capability outcome | API 与 permission coverage 不稳定。 |
| Projects v2 project metadata | GraphQL | 对 selected owners Required | Project records 和 raw pages | Owner type 和 access 不同。 |
| Projects v2 fields/options/iterations | GraphQL | Required | Field records、options、iterations、relations | 未知 field types 保留 raw。 |
| Projects v2 items/drafts/field values | GraphQL | Required | Item records、bindings、field values、pagination | 已删除 linked content 可能不完整。 |
| Projects v2 views/workflows | GraphQL 或其他 observable API | Optional，除非证明存在 official readable API | Raw evidence 或显式 `unsupported` | 不得从 fields/items 模拟。 |
| Release assets 之外的 repository binary attachments | Provider URLs/API | 未知，需要 evidence pass | Blob 或显式 unavailable status | URL discovery 和 auth 可能不稳定。 |
| Discussions | GraphQL | Deferred | v1-core 不收集 | 通过新的 capability contract 增加。 |
| Packages/container images | Package-specific APIs | Deferred | v1-core 不收集 | Auth、size 和 restore semantics 不同。 |
| Actions artifacts/logs/caches | Actions APIs | Deferred | v1-core 不收集 | Retention 和 ephemeral behavior 不同。 |
| Gists、stars、notifications、codespaces | Multiple APIs | Deferred | v1-core 不收集 | 不属于 selected repo/project objective。 |
| Secrets/private keys/token values | 不可安全 export | Forbidden | 仅记录 explicit exclusion | 必须留在 secrets manager。 |
| GitHub migration/account export archive | Asynchronous provider export | Deferred secondary evidence | 未来 opaque artifact | 不是 portable restore contract。 |

在 Human 接受哪些 optional capabilities 必须成为该 scope 的 required capability 前，account-wide backup 不能达到 v1-ready。Initial implementation 仍只能使用 fixtures，live canary 仍需单独 gate。

## 8. Security 与 privacy model

### 8.1 Threat model

本设计处理：

- GitHub account suspension、deletion、provider outage 或 accidental source deletion；
- truncated 或 silently partial API exports；
- archive tampering、corruption、path traversal 和 filename collision；
- token 通过 config、logs、process arguments、evidence 或 signed URLs 泄露；
- accidental overwrite 或 incomplete snapshot publication；
- 对单一 external backup product 的耦合；
- 未来 restore 在没有披露的情况下丢失 provider-specific semantics。

本设计本身不处理 running host compromise、unlocked backup 被盗、malicious authenticated source data 或 external encryption keys 丢失。External storage encryption 和 host hardening 仍属于 operational controls。

### 8.2 Token 与 process safety

- CLI arguments、config files、archive paths、logs 或 evidence 中不得出现 token literal。
- 除非 approved adapter 要求一个明确 allowlisted environment variable，否则不得将 token 继承给 Git/restic/Borg subprocesses。
- Collectors 只使用 read-only methods，并通过 centralized request policy 拒绝 non-read HTTP methods。
- Redirects 必须 bounded，且 target hosts 必须在 provider 和 asset endpoint allowlist 中。
- Diagnostic serialization 必须操作 redacted structured values，不得操作 raw request objects。
- Real runs 必须关闭 core dumps、debug traces 和 verbose HTTP wire logging。

### 8.3 Backup-data privacy

- Staging 和 snapshot directories 默认为 mode `0700`；普通 metadata/evidence files 默认为 `0600`。
- Archive filenames 从 safe IDs 生成，不使用 untrusted titles 或 usernames。
- Assembled archive content 必须拒绝 symlinks、devices、FIFOs、sockets、absolute paths、`..`、Unicode/path normalization collisions 和 case-folding collisions。
- Archive 会有意记录 Human 所选的 private source data。Logs 和 terminal summaries 尽量只使用 counts/IDs，避免输出正文或 filenames。
- Local archive format 不声称提供 encryption at rest。真实 private data 必须使用 filesystem encryption 或 external encrypted sink。

### 8.4 Human gates

执行以下每一种实质不同的 action 前，都必须获得明确 Human authorization：

1. 使用任何 real token、`gh auth` session、Git credential、SSH key 或 GitHub App installation token。
2. 创建、rotate 或 broaden PAT/GitHub App scopes、repository/organization access、network permissions 或 secret-handling policy。
3. 通过本工具读取任何真实 public 或 private account/organization/repository/Project data。
4. 运行 live canary，包括其精确 source scope、credential source、capability plan、request budget 和新 destination。
5. 运行 actual backup，或选择/变更 real local/NAS/production destination。
6. 包含新的 sensitive data class，或放宽 redaction、permissions、path、size 或 completeness policy。
7. 配置 restic/Borg credentials、初始化 repository、选择 remote endpoint、执行 remote write，或变更 retention/prune/forget policy。
8. 执行 `push --mirror` 或任何 remote forge mutation。
9. Overwrite、delete、repair、move、prune 或 replace 现有 backup data 或 staging evidence。
10. 执行 restore、import、replay、migration 或 remote recovery drill。
11. 启用 schedules、unattended runtime、deployment、production paths、release/tag 或 runtime activation。
12. 执行 high-risk `main` merge 或 privacy/security-boundary change。

对一个 scope 或 destination 的 approval 不授权另一个 scope 或 destination。只要 issue contract 明确排除 real credentials、network calls 和 real data，fixture-only documents、schemas、tests 和 local synthetic snapshots 就不需要以上 Human gates。

## 9. Testing 与 recovery-drill strategy

### 9.1 Fixture families

Fixtures 是 versioned provider simulations，包含 raw pages 和 expected portable outputs：

- `account-empty`：terminal empty pagination，不含 repos/projects；
- `account-small`：一个 repo、issue、PR、release 和 Project v2；
- `pagination-multi-page`：REST link 和 GraphQL cursor boundaries；
- `project-field-types`：text、number、date、iteration、single-select、draft item、linked issue/PR；
- `git-history`：branches、tags、annotated tags、deleted head evidence、submodule metadata；
- `git-lfs-wiki`：Wiki、LFS pointers 和 binary objects；
- `permission-gap`：一个 endpoint denied，其他 endpoints 可读；
- `provider-drift`：未知 fields 和未知 Project field type；
- `asset-redirect`：有界 signed-URL redirect，并证明完成 redaction。

Fixture manifests 必须说明 provenance，并确认不存在 real personal data 或 credential。

### 9.2 Test layers

| Layer | 目的 | Remote access |
| --- | --- | --- |
| Schema/golden tests | Stable contracts、canonical serialization、evolution compatibility | Forbidden |
| Collector contract tests | Pagination、capabilities、raw evidence、redaction、budgets | Forbidden；使用 fake transports |
| Git/LFS/Wiki subprocess tests | Argument allowlists、environment isolation、failure capture | 仅 local fixture repos |
| Assembler tests | Determinism、deduplication、IDs、relations、path safety | Forbidden |
| Verifier tests | Integrity 和 completeness failures | Forbidden |
| Fixture E2E | 完整 synthetic snapshot 和独立 verification | Forbidden |
| Live canary | 最小 provider proof | Human-gated |
| External sink drill | 独立 encrypted snapshot 和 restore | Human-gated |
| Remote restore drill | Target mapping 和 mutation | Deferred 且 Human-gated |

### 9.3 Negative probes

Tests 至少必须拒绝：

- archive traversal、absolute paths、symlink escape、devices/FIFOs、case-folding 和 normalization collisions；
- existing destination、source/destination overlap、cross-filesystem atomic-publish assumptions 和 insufficient space；
- truncated JSON/JSONL、malformed schemas、未知 required major version 和 noncanonical IDs；
- 具有 divergent raw evidence 的 duplicate IDs，以及 duplicate relation keys；
- missing/extra/unindexed files、modified blobs、forged checksum indexes 和错误 `COMPLETE` digest；
- missing raw pages、invalid JSON pointers、broken relations 和 unreferenced required blobs；
- repeated cursors/pages、missing terminal page、reported/observed count mismatch、rate-limit exhaustion 和 page-budget truncation；
- 将由 unknown visibility 导致的 `404` 解释为空数据；
- signed URL、token、cookie、authorization header 或 secret environment value 出现在 evidence/log output；
- collector 尝试使用 write HTTP methods 或 Git push；
- optional capability 在没有新 plan 的情况下于 run 中变为 required；
- required capability 的 `partial`、`unavailable`、`permission_denied` 或 `failed` 被提升为 `complete`；
- verifier 或 dry-run 修改 input snapshot。

### 9.4 Restore drills 与 lossiness

v1 通过以下 fixture drill，在不执行 remote mutation 的条件下证明 recoverability：

1. 将一个 completed fixture snapshot 复制到空的 temporary recovery directory。
2. 使用独立调用的 verifier 验证它。
3. Offline 重建 portable JSON indexes 和人类可读 inventory。
4. Clone 或 inspect archived bare Git/Wiki repositories，并运行 local object checks。
5. 从 portable records 解析每个 blob 和 relation。
6. 为 hypothetical target adapter 生成 `LossinessReport`。

`LossinessReport` 必须将每项 source feature 分类为 exact、transformed、omitted、unsupported、conflicting 或 requires Human mapping。它必须明确 actor identity、timestamps、issue/PR numbers、internal links、review states、permissions、rulesets、Project views/workflows 和 provider-generated events。

针对 disposable forge 的 remote drill 属于 future work，并且必须为 target credentials、target namespace、mutation set、cleanup 和 acceptance 获得明确授权。任何 v1 fixture test 都不得 push。

## 10. Repository 与 packaging 设计

### 10.1 拟议 tree

Issue #2 的结果只有本文档实际存在。Tree 中其他内容均是后续 issues 的拟议结构：

```text
devenvtools/
  README.md
  github-dr                         # 未来的 logic-free compatibility launcher
  codex-backup.py                   # 保持不变的现有工具
  setup-zsh-proxy-github-modular.zsh
  setup-ls-style-modular.zsh
  chatgpt-theme.sh
  docs/
    proxy-github-setup.md
  tests/
    test_codex_backup.py
  tools/
    github-dr/
      pyproject.toml
      README.md
      src/
        github_dr/
          __init__.py
          cli.py
          config.py
          auth.py
          domain/
            inventory.py
            records.py
            relations.py
            outcomes.py
          collectors/
            base.py
            github_inventory.py
            github_projects_v2.py
            github_repository.py
            git_data.py
          bundle/
            writer.py
            checkpoint.py
          archive/
            assembler.py
            layout.py
            schemas.py
          verify/
            verifier.py
            report.py
      tests/
        fixtures/
        unit/
        contract/
        e2e/
      docs/
        architecture-v1.md          # 本文档
        archive-format-v1.md        # 未来提取出的规范性 format
        operations.md
        threat-model.md
```

所选路径将 tool-specific architecture 放在未来 package 及其 tests 附近。Root `docs/` 继续存放 cross-tool policy 或现有 utility documentation。创建 root `pyproject.toml` 会错误地将整个 shell-tool repository 表达为一个 Python distribution，因此明确拒绝。

### 10.2 Root launcher contract

未来 root `github-dr` 仅用于 toolbox discoverability 和 compatibility。它可以定位已安装的 console entry point，或通过一个明确选择的 runner 调用 project。它必须：

- 不包含 GitHub、config、archive、path-safety 或 credential logic；
- 避免 `sys.path` mutation 和 implicit dependency installation；
- 保留 argv 和 exit status；
- Package runtime 缺失时，只输出一条清晰的 installation/run instruction 并失败；
- 可从 repository 外部运行，或者明确说明必须先安装 package；
- 通过 contract tests 证明它只做 delegation，且没有 unsafe fallback behavior。

具体 runner（`uv run`、installed console script 或其他 repository-supported mechanism）是 #4 的开放实现决策，因为当前 repository 没有 Python environment contract。

### 10.3 Existing-tool compatibility

- `codex-backup.py` 和 `tests/test_codex_backup.py` 保持不变且可独立运行。
- 现有 shell utilities 保持当前 paths。
- `docs/proxy-github-setup.md` 继续作为 proxy tool documentation。
- Root `README.md` 未来最多增加 GitHub DR catalogue entry 和 quick-start link。
- 不因为两个 tools 都执行 backup 就引入 shared `utils` 或 common Python library。
- 现有 tools 仅在另一个独立 scope 的 change 触碰它们时才移动，且任何移动都在旧 path 保留 compatibility launcher。
- GitHub DR 可以复用已证明的 safety ideas，但不 import `codex-backup.py`，也不耦合 archive formats。

### 10.4 最终拆分 repository 的标准

当以下条件中至少两个成立时，GitHub DR 应拆分为独立 repository；如果独立 security boundary 要求拆分，则立即拆分：

- 独立 release/version cadence 或 public distribution；
- 多个与 toolbox 无关的 contributors 或 consumers；
- deployment 到多个 hosts、NAS 或 managed runners；
- 稳定的 plugin/provider ecosystem；
- 独立 secrets、security review 或 supply-chain policy；
- 独立 issue tracker、roadmap 或 support lifecycle；
- package 发布到 PyPI 或其他 registry；
- repository size 或 fixtures 对无关 tools 造成实质负担。

Split 应在可行时保留 history，在一个 bounded period 内留下 root compatibility notice/launcher，并记录 configuration/archive compatibility。Split 属于 migration，因此必须经过 Human gate。

## 11. Delivery dependency graph

详细设计保留现有 issue-first M0-M3 graph。Issue #2 在 Human acceptance 前保持 open。

```mermaid
flowchart TD
    I2["#2 M0-1 详细架构 gate"] --> I4["#4 M0-2 package scaffold"]
    I4 --> I5["#5 M0-3 config/auth/write safety"]
    I5 --> I6["#6 M1-1 assembler + manifest"]
    I6 --> I7["#7 M1-2 独立 verify"]
    I5 --> I8["#8 M1-3 collector protocol + inventory"]
    I8 --> I9["#9 M2-1 Projects v2 collector"]
    I8 --> I10["#10 M2-2 Git/Wiki/LFS collector"]
    I8 --> I11["#11 M2-3 metadata/blob collector"]
    I6 --> I12["#12 M3-1 backup orchestration"]
    I7 --> I12
    I9 --> I12
    I10 --> I12
    I11 --> I12
    I12 --> I13["#13 M3-2 fixture E2E + canary plan"]
    I13 --> I14["#14 M3-3 operations + readiness"]
```

| Issue | Owner role | Risk | 设计 acceptance 重点 | 明确排除 |
| --- | --- | --- | --- | --- |
| #2 M0-1 | Architect | High | 本详细设计与 Human acceptance | 所有实现 |
| #4 M0-2 | Implementer | Low | 独立 package/docs/tests skeleton 和 thin launcher | Domain behavior、network、real writes |
| #5 M0-3 | Implementer | High | Config schema、auth interface、redaction、path/staging guards | Real credentials/data |
| #6 M1-1 | Implementer | High | Fixture bundle 到 deterministic archive/manifest | Network 和 provider logic |
| #7 M1-2 | Implementer | High | Offline zero-write verifier 和 negative probes | Repair |
| #8 M1-3 | Implementer | Medium | Collector protocol、inventory、pagination/capability evidence | 默认不使用 live data |
| #9 M2-1 | Implementer | Medium | Projects v2 read-only fixture collector | Project mutation |
| #10 M2-2 | Implementer | High | Git/Wiki/LFS read-only fixture collector | Push 或 remote mutation |
| #11 M2-3 | Implementer | Medium | Metadata/assets read-only fixture collector | Deferred data classes |
| #12 M3-1 | Implementer | High | 完整 new-snapshot orchestration | External sink、overwrite、restore |
| #13 M3-2 | Tester | High | Fixture E2E、corruption matrix，仅制定 canary plan | Canary execution |
| #14 M3-3 | Reviewer | Medium | Operations、limitations、readiness 和 next gates | Release、deployment、activation |

只有在 Human 接受 #2 且 Coordinator 完成 durable readback 后，#4 才是第一个 candidate implementation issue。本文档存在本身不会使任何 issue 成为 ready。

## 12. Alternatives 与 tradeoffs

### 12.1 自有 collectors 与 `python-github-backup`

| 选项 | 优点 | 成本/风险 |
| --- | --- | --- |
| 自有 collectors | 精确 capability matrix、Projects v2-first design、raw-page evidence、stable envelopes、显式 pagination/failure semantics、fixture control | 需要维护更多 API、authentication/rate-limit logic 和 tests |
| 以 `python-github-backup` 为 core | 可更快获得常见 GitHub resources 的 metadata coverage，并利用其成熟行为 | 其 archive/schema 与 Projects v2 coverage 不定义本设计 contract；tool output 和 failure semantics 可能 drift；难以强制 raw evidence 和 bounded bundles |
| Hybrid/secondary evidence | 自有 core contracts，加 optional independent export 进行比较 | API 与 storage 成本重复；reconciliation 更复杂；仍需确定 authority rule |

决策：使用自有 collectors 实现 v1 contracts。`python-github-backup` 未来可作为 optional secondary evidence source 或 comparison oracle，但绝不作为 canonical archive；在未映射其 completeness 和 raw-output semantics 前不得使用。这一选择保留 Projects v2 和 fail-closed requirements。

当 evidence issue 证明 external tool 能够无歧义地满足 collector protocol、raw evidence、pagination journal、capability outcomes、version pinning 和 fixtures 时，再重新评估。

### 12.2 restic 与 Borg

| 维度 | restic | Borg |
| --- | --- | --- |
| 典型 remote 形态 | 广泛支持 object/cloud/backends | 强于 local/SSH repository model |
| Encryption/deduplication | 内建 | 内建 |
| Operational fit | 适合 object storage 和 heterogeneous destinations | 适合受控 servers/NAS 和 append-only SSH setups |
| Credentials | Repository password 加 backend credentials | Repository key/passphrase 加 SSH/storage access |
| Retention/prune | External operational policy | External operational policy |
| GitHub DR 所需耦合 | 无 | 无 |

决策：v1 两者都不选择。Stable boundary 是 completed local snapshot path 加 manifest digest。最终选择取决于 Human 的 second failure domain、storage provider、key custody、immutable retention 和 restore drill。即使任一 external tool 变化，GitHub DR 仍必须可用。

### 12.3 Issue-first scheduler 与 Project V2

| 选项 | 优点 | 成本/风险 |
| --- | --- | --- |
| Issue-first | Durable Work roots、dependencies、acceptance、gates、comments 和 PR links 集中在一个 portable surface | Visual queue aggregation 较弱 |
| Project V2 作为 authority | 提供丰富 views 和 fields | 复制 issue/label state、增加 API dependency、容易出现矛盾 status，并让 DR planning 依赖被备份的产品本身 |
| Project V2 作为 optional dashboard | 在不替换 issues 的前提下提供 visual aggregation | 需要严格的 one-way projection 和 readback |

决策：issues、PRs、labels 和 comments 是 scheduler authority。Issue open/closed 表示 lifecycle；只能有一个 `needs:*` label 表示 next-owner request；`type:*`、`area:*` 和 `risk:*` 只用于 classification。Project V2 是 optional，可以投影 issue state 用于 visualization，但不得引入第二套 Roadmap/status authority，也不得在缺失时阻塞 work。

## 13. 需要后续 evidence 或 Human 选择的开放决策

这些事项不阻止架构 review，但会阻止相应 runtime path 的 activation：

1. 哪个 real owner/repositories/Projects 构成 first canary scope。
2. First real backup 要求哪个 capability profile，尤其是 rulesets、non-release attachments 和 Projects v2 views/workflows。
3. Real auth 使用 fine-grained PAT、已有 `gh auth` session，还是未来 GitHub App；exact scopes 尚未批准。
4. 哪个 local encrypted filesystem 或 destination root 存储 real private snapshots。
5. 选择 restic 还是 Borg，以及哪个 independent failure domain、key custody、immutable retention 和 restore-check policy。
6. #4 下 root launcher 的 environment runner 和 installation contract。
7. Real runs 的 maximum page、blob、snapshot-size 和 elapsed-time budgets。
8. Provider APIs 是否能以足够 fidelity 暴露 Projects v2 views/workflows 和 repository attachments；这需要单独批准的 evidence pass。
9. First restore target 和可接受 lossiness；restore 仍为 deferred。
10. Scheduling、retention、deployment、release 和最终 repository split 时机。

## 14. Review checklist 与决策边界

- [x] 用户 workflows 覆盖 inventory、fixture backup、verify、live canary planning、external snapshot boundary 和未来 restore/export。
- [x] Data flow 分离 CLI、config、auth、collectors、bounded bundle、assembler、verifier 和 external sink。
- [x] Archive layout 定义 manifest、envelopes、raw evidence、blobs、IDs、relations、pagination 和 evolution。
- [x] State model 定义 phase、capability outcomes、checkpoints、atomic publication 和 fail-closed behavior。
- [x] Capability matrix 覆盖 Projects v2、Git、Wiki、LFS、metadata、assets、unavailable interfaces 和 deferred classes。
- [x] Security/privacy 覆盖 tokens、redaction、permissions、paths、storage、external sink 和 Human gates。
- [x] Testing 覆盖 fixtures、negative probes、no-remote-write rules、offline recovery 和未来 restore lossiness。
- [x] Repository design 覆盖 `tools/github-dr/` tree、thin launcher、old-tool compatibility 和 split criteria。
- [x] Tradeoffs 覆盖 owned collectors、`python-github-backup`、restic、Borg、issue-first 和 Project V2。
- [x] 现有 M0-M3 issues #2-#14 已映射到本设计，并继续受 dependency gate 约束。
- [ ] Human 已 review 并明确接受本设计。
- [ ] Coordinator 已记录 acceptance 并重新读取 durable scheduler state。
- [ ] 已释放任何 implementation issue。在以上两个 gates 通过前，本项必须保持未选中。

文档完成仅表示已存在可供 review 的设计。它不证明 implementation、backup readiness、restore readiness、external durability、deployment 或 acceptance。
