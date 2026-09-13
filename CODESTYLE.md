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
