# RNDX 代码规范

本规范仅适用于当前项目；项目风格要求不写入全局 GMod 开发规范。

## Lua 缩进与排版

- 每层使用 **4 个空格**，不用 Tab、不混用缩进；续行和嵌套表按实际语法层级缩进。
- 控制块之间、赋值/调用与后续 `return` 之间适当留一个空行；块首尾不额外留空行。
- 运算符两侧、逗号后留空格；普通注释使用 `-- 说明`。
- 格式化仅作用于 Lua 代码。VMT、shader、Base64 等嵌入长字符串是数据，保留原有字节，包括其中的 Tab。
- 排版参考：[Lib-Rice rndx.lua](https://gitea.sv.wolf109909.top:4443/RiceMCUT/Lib-Rice/raw/branch/main/lua/ricelib_libraries/rndx.lua)。本次获取版本使用 4 空格 Lua 缩进，但没有 LuaLS 类型注释；不移植其旧版 API、shader 数据或渲染逻辑。

## LuaLS 类型注释

- 公共模块、构造入口、方法、设置项和常量应提供准确的 LuaLS/EmmyLua 注释，紧贴对应声明。
- 使用 `---@class` 描述模块与 builder，必要时用 `---@type` 标注动态组装的表；只声明实际存在的成员。
- 用 `---@param`、`---@return` 描述参数与返回值；允许省略的参数标记为 `name?`，并说明默认值、单位及限制。
- 多种调用形式使用 `---@overload`，例如 `Color(col)` 与 `Color(r, g, b, a)`；不以 `any` 掩盖公开 API 类型。
- 链式方法必须保留接收者的具体类型，可使用准确的类型声明或泛型。Rect 链不能退化为普通 `table`，Circle 不能被误标为支持 `Rad`、`Radii`、`Skew`。
- 多返回值逐项标注。例如 `GetMaterial()` 返回 `IMaterial` 及 `x/y/w/h`；`Draw()` 不返回 builder。
- 使用 GMod 既有类型 `Color`、`IMaterial`、`ITexture`、`Panel`，不另造同名类型来绕过诊断。
- 弃用入口保留 `---@deprecated`，注明替代 API。简短说明使用中文，标识符保持原样。
- 注释以当前实现为准，包括 skew、阴影、圆弧及动态导出的方法；不能照搬旧版签名。

## 验证与生成产物

- 排版和注释调整不得改变可执行逻辑、常量、嵌入字符串或构建占位符。
- 运行 `luajit test_shadow_skew.lua` 与 `python3 test_ba_sdf.py`；纯排版调整可对比去除调试信息后的 LuaJIT 字节码，确认行为不变。
- `src/rndx_compiled.lua` 从 `src/rndx.lua` 重新生成，不手工维护第二份注释；生成文件继续遵循现有 `.gitignore`。

### Kawase / 亚克力回归

- 运行 `luajit test_backdrop.lua`、`python3 test_backdrop_shaders.py`，以及上面的阴影与 BA 回归。
- 重新执行 `python3 build.py` 后，用 `luajit test_backdrop.lua src/rndx_compiled.lua` 和 `luajit test_shadow_skew.lua src/rndx_compiled.lua` 检查真实打包产物。
- Stub 仅覆盖调用与数据契约，不能替代 GMod 内的像素、gamma、裁剪及自定义渲染目标验证。
- 客户端运行 `include("test_backdrop_gmod.lua")(RNDX)` 做 GPU 像素回归：偏移面板、零半径、Kawase、各分层单独生效、legacy Blur + 分层、fresnel 渐变与噪点。测试图暂时占用 `(400,250,512,256)`，不要用其他窗口遮挡。
- 分层方法与模糊正交：只有显式调用才启用对应层，模糊由 `KBlur()` / `Blur()`（或都不选）决定；`:Acrylic(opts)` 只是已弃用的兼容入口。
- legacy `Blur()` + 分层把两遍高斯模糊画进按需分配的 target 尺寸 scratch（那个 shader 按 `i.pos * Tex1Size` 采样，只能画 target 尺寸的目标），屏幕只由最终合成 pass 触碰一次。
- 合成 pass 的 UV 反校正必须用材质创建时缓存的 mapping 尺寸：`surface.DrawTexturedRectUV` 的引擎侧校正不跟随 `$basetexture` 换成 render target，读实时 `MAT:Width()` 会把形状和 fresnel 渐变整体错开。
- 金字塔中间层使用显式像素坐标 `render.DrawQuad`，匹配自定义顶点 shader 的 MVP 变换；不能直接换成 `render.DrawScreenQuadEx`。
- 改编第三方 shader 时保留版权与完整许可证；独立分发的编译 Lua 同样保留通知，来源记录在 `THIRD_PARTY_NOTICES.md`。

### 单边 Skew 回归

- `:Skew(k, side)` 让一边保持竖直：`RNDX.SKEW_NO_LEFT` 只斜右边，`RNDX.SKEW_NO_RIGHT` 只斜左边；斜边必须与双斜平行四边形落在同一条线上（角度不变），在 `|k| <= 宽/高` 内形状不超出矩形（更陡时斜边行程比矩形还宽，形状退化为被裁的对角线，双斜在同一临界点也会把宽度压成 0）。
- shader 侧几何统一走 `common_rounded.hlsl` 的 `skew_box_point()` / `skew_box_half_size()`：双斜是仿射 shear，单边是锚在该边上的 fan（非仿射，因此做逆映射），两边全平则原样返回；shader 位为 `FLAG_SKEW_NO_LEFT 8.0` / `FLAG_SKEW_NO_RIGHT 16.0`。`skew_box_point()` 必须有三个出口且顺序固定，`python3 test_backdrop_shaders.py` 钉住了这一点（镜像测试不读 shader，缺分支曾被它放过）。
- fan 是横向缩放，描边厚度与圆角半径会随行按 fan 比例变化；`test_ba_sdf.py` 的镜像必须与 shader 的分支一一对应。
- `:Flags()` 与 `:Skew()` 的第二个参数写同一份状态；`k == 0` 时边标志不生效（不下发 `FLAG_SKEW`），`blur_backdrop_into` 把 `SKEW` 归零时无需额外保存边标志。
- 阴影的单边路径把采样点经 fan 映射回矩形后按未倾斜的盒子积分，模糊的横向范围会带上 fan 缩放；这是刻意的开销取舍。
- 回归：`python3 test_ba_sdf.py`（几何）、`luajit test_shadow_skew.lua`（标志与阴影槽位）、客户端 `include("test_skew_gmod.lua")(RNDX)`（逐行扫边像素；临时占用 `(400,250,400,250)`）。
