# Third-party notices

## Mantle: Dual Kawase blur and acrylic

The Kawase sampling kernels and acrylic compositing implementation are adapted from
[darkfated/mantle](https://github.com/darkfated/mantle), pinned to commit
`815d08f7f611123b76aea1058ac2e60a94dca5fb`.

Upstream reference files under Mantle's `rndx/src/` (not local paths):

- `rndx.lua`
- `mantle_kawase_down_psxx.hlsl`
- `mantle_kawase_up_psxx.hlsl`
- `mantle_kawase_psxx.hlsl`
- `mantle_acrylic_psxx.hlsl`

Local counterparts are `src/rndx.lua`, `src/rndx_kawase_down_psxx.hlsl`,
`src/rndx_kawase_up_psxx.hlsl`, `src/rndx_kawase_psxx.hlsl`,
`src/rndx_acrylic_psxx.hlsl` and the shared `src/backdrop.hlsl`.

These components have been adapted for this RNDX branch; they are not an unmodified
Mantle distribution. Preserve this notice when redistributing the source. The
Mantle MIT notice is also included in `src/rndx.lua` so that the generated,
standalone `src/rndx_compiled.lua` retains it when distributed without this file.

Upstream license: <https://github.com/darkfated/mantle/blob/815d08f7f611123b76aea1058ac2e60a94dca5fb/LICENSE>

```text
MIT License

Copyright (c) 2026 darkfated

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Original RNDX

RNDX remains under its original MIT license, Copyright (c) 2025 Srlion; see
[`LICENSE`](LICENSE) and the retained notice in `src/rndx.lua`. Mantle also preserves
this license for its `rndx/` subtree. Existing third-party notices in other shader
sources remain in place.
