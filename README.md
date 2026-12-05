# MoonVTU

MoonVTU 是一个 MoonBit 非结构网格读写库，附带处理 `.vtu` 仿真结果的命令行工具。可以从求解器输出中取出一种材料，把对应单元、顶点、温度、位移和应力一起写成新的 VTU，交给 ParaView 或后处理程序。读写和筛选均在 MoonBit 中完成。

## 从样本开始

已安装 Node.js 24 时，下载命令行文件后即可运行 `node moonvtu.cjs --help`。文件内含 MoonVTU 的 MIT 许可证、MoonBit 标准库的完整 Apache-2.0 许可证、上游 NOTICE 和作者署名，运行 `node moonvtu.cjs --licenses` 可离线查阅。[下载 moonvtu.cjs](https://github.com/xmyd0915/moonvtu/releases/download/v0.2.1/moonvtu.cjs) · [单独下载许可文本](https://github.com/xmyd0915/moonvtu/releases/download/v0.2.1/LICENSES.txt)

在仓库根目录运行。以下命令使用 MoonBit 1.0.0-rc1、Node.js 24 和 Python 3。打包脚本生成一个可独立运行的文件 `dist/moonvtu.cjs`，运行它只需要 Node.js。

```sh
python tools/build_cli.py
node dist/moonvtu.cjs inspect tests/data/ogs-layered.vtu
node dist/moonvtu.cjs extract tests/data/ogs-layered.vtu layer-4.vtu --material 4
node dist/moonvtu.cjs inspect layer-4.vtu
node dist/moonvtu.cjs field layer-4.vtu point temperature > temperature.csv
```

这个 OpenGeoSys 算例含 3,780 个点、3,652 个四边形和 14 种材料。材料编号 4 对应 **168 个点和 83 个单元**。CSV 给出各点的坐标和温度。两个四分量积分点场也随网格裁剪，每个场在新文件中有 332 个积分点。原始样本可直接离线使用。[样本来源与校验值](tests/data/README.md)

## 命令行

| 命令 | 用途 |
| --- | --- |
| `inspect INPUT` | 输出 JSON，列出点数、单元数、点字段、单元字段及全局字段的名称、数值类型和分量数。 |
| `field INPUT point\|cell\|integration NAME` | 将指定字段写成 CSV。点字段附带三维坐标，单元字段附带单元号，OpenGeoSys 积分点字段附带单元号和单元内积分点号。 |
| `extract INPUT OUTPUT --material ID` | 选择材料并紧凑重编号，保持单元内原有的顶点顺序。默认依次查找 `material`、`attribute`、`MaterialIDs`，可用 `--field NAME` 指定其他标量字段。 |
| `convert INPUT OUTPUT` | 重写整个网格。与 `extract` 一样，默认输出 zlib 压缩文件，`--ascii` 输出可读的有限数值文本，`--force` 替换已有目标。 |

例如，下面把三维圆柱的位移写成 CSV，再将其中一种材料导出为压缩网格。十进制材料 ID 按整数精确匹配，包括超过 JavaScript 安全整数范围的 64 位编号。

```sh
node dist/moonvtu.cjs field tests/data/ogs-cylinder.vtu point displacement > displacement.csv
node dist/moonvtu.cjs extract tests/data/ogs-cylinder.vtu cylinder-0.vtu --material 0
```

### 导出某种材料的积分点应力

```sh
node dist/moonvtu.cjs extract tests/data/ogs-mechanics-2d.vtu material-0.vtu --material 0
node dist/moonvtu.cjs field material-0.vtu integration sigma_ip > stress.csv
```

这个算例的材料 0 包含 148 个三角形，每个单元有 3 个积分点。`stress.csv` 的 444 行数据各有 4 个应力分量。`cell_id` 是当前输入文件中的单元号，`ip_id` 在每个单元内从 0 开始计数。要分析应变，可将字段名换成 `epsilon_ip` 或 `epsilon_m_ip`。

## 在 MoonBit 中使用

在自己的 MoonBit 项目目录中安装 0.2.1。包的公开类型和函数可在 MoonCakes 查阅。[MoonCakes API 文档](https://mooncakes.io/docs/xmyd0915/moonvtu@0.2.1)

```sh
moon add xmyd0915/moonvtu@0.2.1
```

在调用包的 `moon.pkg` 中导入 `"xmyd0915/moonvtu" @vtu`。读写接口接收和返回 `Bytes`，文件、内存或网络输入均可复用同一套代码。

```moonbit
fn region(input : Bytes) -> Bytes raise {
  let grid = @vtu.decode(input)
  let selected = grid.extract_material("4", field="MaterialIDs")
  @vtu.encode(selected)
}
```

也可以直接用 `Grid` 和 `DataArray` 构造求解结果，用 `extract_cells([2, 0])` 指定输出单元顺序。下面的示例从一个混合网格中取出材料 7，重新读回四个顶点的温度 `22 23 24 25`。[完整库示例](examples/library/main.mbt)

```sh
moon run examples/library --target wasm-gc
```

`grid.integration_point_field("sigma_ip")` 返回字段数组和各单元的结束位置。位置按积分点行计数。例如结束位置为 `[3, 7]` 时，首个单元的行号为 0–2，第二个单元的行号为 3–6。

## 格式范围

- 支持单文件、单个 `Piece` 的 `UnstructuredGrid`，以及 VTK 编号 0–16 的线性单元。支持 ASCII、内联二进制、raw/base64 追加数据、zlib 和无压缩块、两种字节序与 UInt32/UInt64 块头。
- 点和单元字段保留数值类型、元组、分量名称与活动字段角色。普通全局数值字段原样携带。几何连接和偏移写为 Int32，单元类型写为 UInt8。二进制输入按内存处理，单个数组解码上限为 256 MiB。
- 对声明了 `IntegrationPointMetaData` 的 OpenGeoSys 结果，按源单元重排相应积分点块。支持线段、三角形、四边形及六面体的一至四阶积分规则，可在一个网格中混用这些单元。
- 压缩输出可保留 NaN、无穷和有符号零的原始浮点表示。需要在第三方工具之间交换这些值时，使用默认压缩输出。

## 运行验证

```sh
moon test --target js
moon test --target wasm-gc
python tools/build_cli.py
python tests/distribution.py
python tests/cli_smoke.py
python -m pip install -r tests/requirements.txt
python tests/interop.py --report _build/interop.json
python tests/package_consumer.py
```

VTK 和 meshio 作为独立读者，核对各单元的有序顶点、材料及字段值。[互操作记录](docs/interop.md) · [VTK XML 格式](https://docs.vtk.org/en/latest/vtk_file_formats/vtkxml_file_format.html) · [源码与独立 CLI 的分发许可](docs/distribution.md)
