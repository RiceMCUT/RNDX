"""Check the generated LuaLS namespace without changing the executable Lua."""
import re
from pathlib import Path

source = Path("src/rndx.lua").read_text(encoding="utf-8").splitlines()
compiled = Path("src/rndx_compiled.lua").read_text(encoding="utf-8").splitlines()
assert len(source) == len(compiled)
assert "---@class RNDX" in source
assert "---@class RiceLib.Libraries.RNDX" in compiled

for before, after in zip(source, compiled):
    if before.lstrip().startswith("---@"):
        assert after == re.sub(r"(?<!\.)\bRNDX\b", "RiceLib.Libraries.RNDX", before)
    elif "SHADERS_VERSION_PLACEHOLDER" not in before and "SHADERS_GMA_PLACEHOLDER" not in before:
        assert after == before

print("generated LuaLS namespace and executable Lua checked")
