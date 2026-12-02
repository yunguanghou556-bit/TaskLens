# SQLite Amalgamation 来源与校验记录

- **上游版本**：SQLite 3.54.1
- **官方下载包**：`https://www.sqlite.org/2026/sqlite-amalgamation-3540100.zip`
- **压缩包大小**：`2990966` bytes
- **官方 SHA3-256**：`92281c86e2957f9b9305890f9ac04204caa7b677cc868dc326d942689df28e30`
- **许可协议**：Public Domain（SQLite 官方公有领域源码）

## 提取文件 SHA-256 校验值

- `sqlite3.c`: `0c657666d819f261cc4007526ad57e1669de9949df7a8ea847aa284a2bf0ee52`
- `sqlite3.h`: `d6c84557261893439b341d2e6c35187ae3ea24fbfd843ad94616f72d89242b8c`
- `sqlite3ext.h`: `48963abfefb41ac329ef9d706acb5eadba952a99a748285c9ded6b5e0942721b`

## 使用说明
通过 `pubspec.yaml` 中 `hooks.user_defines.sqlite3` 的 `source: source` 配置，由 `sqlite3 3.9.2` 官方 Build Hook 在构建期使用本目录固定源码与 Flutter/Android NDK 编译原生动态库，避免构建时下载 GitHub Release 预编译资产发生 `618 jwt:expired` 链路故障。
