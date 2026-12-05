# Reference meshes

These files retain their upstream bytes. The command-line examples and interoperability tests run offline. The source projects supply their own license notices in this directory.

| Local file | Upstream file | Purpose |
| --- | --- | --- |
| `ogs-cylinder.vtu` | OGSTools `ogstools/examples/meshseries/mechanics_3D_cylinder.vtu` | Compressed mechanical result with hexahedra, wedges, two material IDs, displacement and stress |
| `ogs-layered.vtu` | OGSTools `ogstools/examples/meshseries/2D_ts_10_t_1e+09.vtu` | Compressed 14-material simulation with point, cell and integration-point values |
| `ogs-mechanics-2d.vtu` | OGSTools `ogstools/examples/meshseries/mechanics_2D.vtu` | Two-material triangular mesh with stress, total strain and mechanical strain at integration points |
| `meshio-raw-zlib.vtu` | meshio `tests/meshes/vtu/02_raw_compressed.vtu` | Raw appended zlib frame, 64-bit header and indices, three-component point vector |
| `quad_material_attribute.vtu` | MFEM file of the same name | Two candidate material arrays with intentionally different numbers |
| `quad_attribute.vtu` | MFEM file of the same name | Material labels under the fallback name `attribute` |
| `quad_append_b64_compress.vtu`, `quad_append_raw_compress.vtu`, `quad_binary_compress.vtu` | MFEM files of the same names | The same grid represented with three zlib storage layouts |

The OGSTools files come from the [0.8.2 release on PyPI](https://pypi.org/project/ogstools/0.8.2/#files). The SHA-256 of `ogstools-0.8.2-py3-none-any.whl` is `56d3aee35aebee9e5c604bcc925f1173f4e34734f16482fb5fbbb6c5474fd6ee`. Its license is in [OGSTOOLS-LICENSE](OGSTOOLS-LICENSE).

The meshio fixture comes from [meshio 5.3.5](https://github.com/nschloe/meshio/blob/v5.3.5/tests/meshes/vtu/02_raw_compressed.vtu). The original data are in Git LFS. Its license is in [MESHIO-LICENSE.txt](MESHIO-LICENSE.txt).

The MFEM fixtures come from [MFEM commit 7a1ec388](https://github.com/mfem/mfem/tree/7a1ec388350019961769cd2f29b4d8740929a521/tests/unit/data). See [MFEM-LICENSE](MFEM-LICENSE) and [MFEM-NOTICE](MFEM-NOTICE).

| Input | SHA-256 |
| --- | --- |
| ogs-cylinder.vtu | `217f4e3282310ad499d3eede682b599c2d946297177dbfb1884915a3e01ac46a` |
| ogs-layered.vtu | `3aeb81173ea6ced7757c287fd518278e37b4e4b9090e2b2715b44e383e458800` |
| ogs-mechanics-2d.vtu | `3a78e934403fd3b677ae658f6ac40dff649507c7e5b11b9947ed5f3be613d786` |
| meshio-raw-zlib.vtu | `2b6b8e8fabfdf3644ac05e76bd2073efa3e50ef411b8c8d3fb2f7fa7118e9725` |
| quad_material_attribute.vtu | `9d9954045b563428b0d4502635deeeb8887380a589fde3d61d1c260ad3c61aa1` |
| quad_attribute.vtu | `6cde7ceb62ed2b9372b0bc37f3705887ecbf3389830772931da06a8ac985f24e` |
| quad_append_b64_compress.vtu | `ff7af41504ba4b46cb3413d10ecfc38cb481e1b697340d417eee690c89cacb05` |
| quad_append_raw_compress.vtu | `523bae57192eb143dc0d2d453ffe4f400585f480d4bd93c1cde2312576f4ad8c` |
| quad_binary_compress.vtu | `40dec7840b25c56928708def47885602891275eb8ae24fb0f2ed08f180dffdb7` |
