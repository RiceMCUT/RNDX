#!/usr/bin/env python3
"""Validate compiled VCS shaders on disk and embedded in src/rndx_compiled.lua."""
import base64
import os
import re
import struct
import tempfile

from build import expected_vcs_files, validate_shader_bytecode, validate_vcs


def _build_ctab_comment(creator: str, target: str, zero_target_off: bool = False) -> list[int]:
    creator_bytes = creator.encode("ascii") + b"\x00"
    target_bytes = target.encode("ascii") + b"\x00"
    creator_off = 28
    target_off = 0 if zero_target_off else creator_off + len(creator_bytes)
    header = struct.pack("<7I", 28, creator_off, 0xFFFF0300, 0, 0, 0, target_off)
    body = header + creator_bytes + (b"" if zero_target_off else target_bytes)
    while len(body) % 4 != 0:
        body += b"\x00"
    payload = b"CTAB" + body
    comment_tok = 0xFFFE | ((len(payload) // 4) << 16)
    return [comment_tok, *struct.unpack(f"<{len(payload) // 4}I", payload)]


def _reg_tok(rtype: int, rnum: int, swizzle: int = 0xE4) -> int:
    return (
        0x80000000
        | ((rtype & 0x7) << 28)
        | (((rtype >> 3) & 0x3) << 11)
        | ((swizzle & 0xFF) << 16)
        | (rnum & 0x7FF)
    )


def _dest_tok(rtype: int, rnum: int, mask: int = 0xF) -> int:
    return (
        0x80000000
        | ((rtype & 0x7) << 28)
        | (((rtype >> 3) & 0x3) << 11)
        | ((mask & 0xF) << 16)
        | (rnum & 0x7FF)
    )


def _assemble(version_tok: int, ctab: list[int], body: list[int]) -> bytes:
    dwords = [version_tok, *ctab, *body, 0x0000FFFF]
    return struct.pack(f"<{len(dwords)}I", *dwords)


def _expect_value_error(label: str, bytecode: bytes, needle: str) -> None:
    try:
        validate_shader_bytecode(label, bytecode)
    except ValueError as exc:
        assert needle in str(exc), f"{label}: expected {needle!r} in {exc!r}"
        return
    raise AssertionError(f"{label}: expected ValueError containing {needle!r}")


def _extract_gma_entries(lua_path: str) -> list[tuple[str, bytes]]:
    with open(lua_path, "r", encoding="utf-8") as f:
        text = f.read()
    m = re.search(r"local SHADERS_GMA = \[========\[([^\]]+)\]========\]", text)
    assert m, "SHADERS_GMA placeholder not found in compiled Lua"
    gma = base64.b64decode(m.group(1))
    assert gma[:4] == b"GMAD", "invalid GMA header"

    pos = 4 + 1 + 8 + 8 + 1
    for _ in range(3):
        pos = gma.index(b"\x00", pos) + 1
    pos += 4

    meta = []
    while True:
        fid = struct.unpack_from("<I", gma, pos)[0]
        pos += 4
        if fid == 0:
            break
        end = gma.index(b"\x00", pos)
        name = gma[pos:end].decode("utf-8")
        pos = end + 1
        size, _crc = struct.unpack_from("<QI", gma, pos)
        pos += 12
        meta.append((name, size))

    entries = []
    for name, size in meta:
        entries.append((name, gma[pos : pos + size]))
        pos += size
    return entries


def main() -> None:
    shaders_dir = os.path.join("src", "shaders", "fxc")
    expected = expected_vcs_files()
    assert len(expected) == 11, f"expected 11 shaders, got {len(expected)}: {expected}"

    actual = sorted(f for f in os.listdir(shaders_dir) if f.endswith(".vcs"))
    assert actual == sorted(expected), f"shader mismatch: actual={actual}, expected={sorted(expected)}"

    for filename in actual:
        validate_vcs(os.path.join(shaders_dir, filename))

    entries = _extract_gma_entries(os.path.join("src", "rndx_compiled.lua"))
    assert len(entries) == len(expected), f"GMA entry count mismatch: {len(entries)} != {len(expected)}"
    with tempfile.TemporaryDirectory() as tmpdir:
        for name, content in entries:
            out_path = os.path.join(tmpdir, os.path.basename(name))
            with open(out_path, "wb") as f:
                f.write(content)
            validate_vcs(out_path)

    # Negative tests: catch known vkd3d / D3D9 SM3.0 violations.
    valid_ctab = _build_ctab_comment("Microsoft (R) HLSL Shader Compiler 10.1", "ps_3_0")
    vkd3d_ctab = _build_ctab_comment("vkd3d-shader 2.1 (Wine bundled)", "ps_3_0")
    zero_target_ctab = _build_ctab_comment("Microsoft (R) HLSL Shader Compiler 10.1", "ps_3_0", zero_target_off=True)

    # 1. Reject vkd3d-shader creator string
    _expect_value_error("vkd3d_creator", _assemble(0xFFFF0300, vkd3d_ctab, []), "unsupported shader compiler")

    # 2. Reject corrupt CTAB target offset (target_off == 0)
    _expect_value_error("zero_target", _assemble(0xFFFF0300, zero_target_ctab, []), "target offset")

    # 3. Reject multiple distinct constant registers in one instruction: mad r0, c0, c1, r1
    mad_multi_const = [
        0x04000004,
        _dest_tok(0, 0),
        _reg_tok(2, 0),
        _reg_tok(2, 1),
        _reg_tok(0, 1),
    ]
    _expect_value_error("multi_const", _assemble(0xFFFF0300, valid_ctab, mad_multi_const), "multiple constant registers")

    # 4. Reject texld inside dynamic flow control (ifc..endif) in ps_3_0
    texld_in_if = [
        0x02000029, _reg_tok(0, 0), _reg_tok(0, 1),  # ifc r0, r1
        0x03000042, _dest_tok(0, 2), _reg_tok(0, 3), _reg_tok(10, 0),  # texld r2, r3, s0
        0x0000002B,  # endif
    ]
    _expect_value_error("texld_in_if", _assemble(0xFFFF0300, valid_ctab, texld_in_if), "dynamic flow control")

    print(f"shader validation passed ({len(actual)} VCS files on disk + {len(entries)} in GMA + 4 negative checks)")


if __name__ == "__main__":
    main()
