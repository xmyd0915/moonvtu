# MoonVTU 的分发许可

MoonVTU 的网格读写、材料提取和结果字段接口采用 MIT 许可证。独立 Node.js 命令行还包含编译进文件的 MoonBit 标准库代码。每份 `moonvtu.cjs` 的开头都保存了可直接阅读的完整许可和声明。单独复制这个文件后，也可以离线导出同一份文本。

```sh
node moonvtu.cjs --licenses
```

| 内容 | 随附材料 |
| --- | --- |
| MoonVTU 原创程序 | [MIT 全文](../LICENSE)，版权人 xmyd0915 |
| MoonBit 标准库 `1.0.0-rc1+3c0520448` | [Apache-2.0 全文](../licenses/moonbit-core/LICENSE)、[完整上游 NOTICE](../licenses/moonbit-core/NOTICE)、[源码署名](../licenses/moonbit-core/ATTRIBUTION.txt)，包括浮点转换实现中 Ulf Adams 的署名 |
| 仓库和 MoonCakes 源码包中的示例网格 | [逐个样本的来源、许可证和 SHA-256](../tests/data/README.md) |

标准库文本取自构建时使用的官方源码包。该 ZIP 的 SHA-256 为 `77e1b9c73a9aba7bfa7a5c06687ba7ab2335305c8328e168bdc25d9f6237a08c`。其中 `core/LICENSE` 的 SHA-256 为 `86460c45017ffacb9aa9e18850fa9fdb036339dc8851125465f4a3f3442fc894`，`core/NOTICE` 为 `a20a618afc132a32e340f567fc2fb4296cfbefda7284422b6085afcd394e478d`。额外的浮点转换署名见包内 `core/float/ryu.mbt`。[MoonBit 官方标准库下载](https://cli.moonbitlang.com/cores/core-1.0.0-rc1%2B3c0520448.zip)

## 核对下载件

GitHub Release 提供独立 CLI 和同内容的 `LICENSES.txt`。Windows、Linux、macOS 的 CI 压缩包同时提供这两个文件和 VTK、meshio 的运行报告。在本仓库中可用下列命令核对自己下载的两个文件。检查程序会将 CLI 单独复制到空目录，运行离线命令，逐字节核对随附文本和两份完整上游文件。

```sh
python tests/distribution.py --cli /path/to/moonvtu.cjs --notices /path/to/LICENSES.txt
```

## 已下载 v0.2.0 的用户

v0.2.0 最初发布的独立文件遗漏了标准库的许可与声明。原下载地址现在提供补齐文本的 v0.2.0。之前保存过文件的用户可从同一版本取得适用的完整文本。修订文件仍报告 0.2.0，原有的 1,106,455 字节编译程序保持一致。[v0.2.0 命令行](https://github.com/xmyd0915/moonvtu/releases/download/v0.2.0/moonvtu.cjs) · [适用于原下载的完整文本](https://github.com/xmyd0915/moonvtu/releases/download/v0.2.0/LICENSES.txt)

若保留了最初的文件，可以离线重建修订件。脚本首先核对原文件 SHA-256，再将许可和查询命令加在编译程序之前。

```sh
python tools/build_cli.py --repackage-v020 original-moonvtu.cjs --output-dir restored
python tests/distribution.py --cli restored/moonvtu.cjs --notices restored/LICENSES.txt
```
