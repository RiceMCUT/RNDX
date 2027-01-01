import os
import re
import subprocess
import sys
import lzma
import base64
import struct
import io
import time


VALID_SHADER_VERSIONS = ("20b", "30")
FALLBACK_SHADER_VERSION = "20b"
NO_DEST_OPCODES = {0x19, 0x1A, 0x1B, 0x1E, 0x26, 0x28, 0x29, 0x2D, 0x41}
DECL_DEF_OPCODES = {0x1F, 0x2F, 0x30, 0x51}
PS_GRADIENT_OPCODES = {0x42, 0x5B, 0x5C}
CTAB_TARGET_RE = re.compile(r"[vp]s_[23]_[0ab]")


def expected_vcs_files(list_path="compile_shader_list.txt"):
    expected = []
    with open(list_path, "r", encoding="utf-8") as f:
        for raw_line in f:
            line = raw_line.strip()
            if not line or line.startswith("//"):
                continue

            tokens = line.split()
            versions = []
            filename = None
            for tok in tokens:
                if tok.startswith("-v-") and tok[3:] in VALID_SHADER_VERSIONS:
                    versions.append(tok[3:])
                else:
                    filename = tok

            if not filename:
                continue

            if not versions:
                versions = [FALLBACK_SHADER_VERSION]

            stem = filename[:-5] if filename.endswith(".hlsl") else filename
            for ver in versions:
                if stem.endswith("_vsxx"):
                    vs_ver = "20" if ver == "20b" else ver
                    expected.append(f"{stem[:-2]}{vs_ver}.vcs")
                elif stem.endswith("_psxx"):
                    expected.append(f"{stem[:-2]}{ver}.vcs")
                else:
                    expected.append(f"{stem}{ver}.vcs")
    return expected


def _read_cstr(buf, offset, label, name):
    if offset < 0 or offset >= len(buf):
        raise ValueError(f"{name}: invalid CTAB {label} offset {offset}")
    end = buf.find(b"\x00", offset)
    if end == -1:
        raise ValueError(f"{name}: unterminated CTAB {label} string at offset {offset}")
    return buf[offset:end].decode("ascii", errors="replace")


def validate_shader_bytecode(name, bytecode):
    if len(bytecode) < 8 or len(bytecode) % 4 != 0:
        raise ValueError(f"{name}: invalid bytecode length {len(bytecode)}")

    dwords = struct.unpack(f"<{len(bytecode) // 4}I", bytecode)
    ver = dwords[0]
    shader_type = ver >> 16
    major = (ver >> 8) & 0xFF
    if shader_type not in (0xFFFE, 0xFFFF) or major not in (2, 3):
        raise ValueError(f"{name}: invalid D3D9 shader version token 0x{ver:08x}")

    is_ps = shader_type == 0xFFFF
    saw_ctab = False
    saw_end = False
    if_depth = 0
    i = 1
    ins_idx = 0

    while i < len(dwords):
        tok = dwords[i]
        op = tok & 0xFFFF

        if op == 0xFFFE:
            clen = (tok >> 16) & 0x7FFF
            if i + 1 + clen > len(dwords):
                raise ValueError(f"{name}: truncated comment block at dword {i}")
            payload = bytecode[(i + 1) * 4 : (i + 1 + clen) * 4]
            if payload.startswith(b"CTAB"):
                buf = payload[4:]
                if len(buf) < 28:
                    raise ValueError(f"{name}: truncated CTAB header ({len(buf)} bytes)")
                _size, creator_off, _ctab_ver, _nconsts, _info_off, _flags, target_off = (
                    struct.unpack_from("<7I", buf, 0)
                )
                creator = _read_cstr(buf, creator_off, "creator", name)
                if (
                    not creator.startswith("Microsoft (R) HLSL Shader Compiler")
                    or "vkd3d" in creator.lower()
                    or "wine" in creator.lower()
                ):
                    raise ValueError(f"{name}: unsupported shader compiler in CTAB: {creator!r}")

                if target_off < 28:
                    raise ValueError(f"{name}: invalid CTAB target offset {target_off}")
                target = _read_cstr(buf, target_off, "target", name)
                if not CTAB_TARGET_RE.fullmatch(target):
                    raise ValueError(f"{name}: invalid CTAB target profile: {target!r}")
                saw_ctab = True
            i += 1 + clen
            continue

        if op == 0xFFFF:
            saw_end = True
            break

        ilen = (tok >> 24) & 0xF
        if i + 1 + ilen > len(dwords):
            raise ValueError(f"{name}: truncated instruction 0x{op:04x} at dword {i}")

        if op in (0x28, 0x29):
            if_depth += 1
        elif op == 0x2B:
            if_depth -= 1
            if if_depth < 0:
                raise ValueError(f"{name}: unmatched endif at instruction #{ins_idx}")

        if is_ps and if_depth > 0 and op in PS_GRADIENT_OPCODES:
            raise ValueError(
                f"{name}: illegal gradient/implicit-LOD opcode 0x{op:04x} inside dynamic flow control at instruction #{ins_idx}"
            )

        if op not in DECL_DEF_OPCODES:
            if op in NO_DEST_OPCODES:
                k = 0
            else:
                k = 1
                if ilen > 0 and (dwords[i + 1] & 0x2000):
                    k = 2

            const_regs = set()
            while k < ilen:
                param = dwords[i + 1 + k]
                rtype = ((param >> 28) & 0x7) | (((param >> 11) & 0x3) << 3)
                rnum = param & 0x7FF
                if rtype == 2:
                    const_regs.add(rnum)
                if param & 0x2000:
                    k += 1
                k += 1

            if len(const_regs) > 1:
                raise ValueError(
                    f"{name}: instruction #{ins_idx} (op 0x{op:04x}) reads multiple constant registers {sorted(const_regs)}"
                )

        ins_idx += 1
        i += 1 + ilen

    if not saw_ctab:
        raise ValueError(f"{name}: missing CTAB comment table")
    if not saw_end:
        raise ValueError(f"{name}: missing shader END token")


def validate_vcs(path):
    name = os.path.basename(path)
    with open(path, "rb") as f:
        data = f.read()

    if len(data) < 28:
        raise ValueError(f"{name}: VCS file too small ({len(data)} bytes)")

    _vcs_ver, _total, _dyn, _flags, _cmask, num_static, _crc = struct.unpack_from("<iiiIIiI", data, 0)
    if num_static <= 0 or 28 + num_static * 8 > len(data):
        raise ValueError(f"{name}: invalid static combo table count {num_static}")

    entries = []
    off = 28
    for _ in range(num_static):
        combo_id, file_off = struct.unpack_from("<ii", data, off)
        entries.append((combo_id, file_off))
        off += 8

    validated_combos = 0
    for idx, (combo_id, start_off) in enumerate(entries):
        if combo_id == -1:
            break
        end_off = entries[idx + 1][1] if idx + 1 < len(entries) else len(data)
        if start_off < 0 or end_off > len(data) or start_off >= end_off:
            raise ValueError(f"{name}: invalid static combo {combo_id} slice [{start_off}:{end_off}]")

        block = data[start_off:end_off]
        if len(block) >= 17 and block[4:8] == b"LZMA":
            uncomp_size, comp_size = struct.unpack_from("<II", block, 8)
            props = block[16:21]
            comp_data = block[21 : 21 + comp_size]
            raw = lzma.decompress(props + struct.pack("<Q", uncomp_size) + comp_data, format=lzma.FORMAT_ALONE)
        elif len(block) >= 13 and block[:4] == b"LZMA":
            uncomp_size, comp_size = struct.unpack_from("<II", block, 4)
            props = block[12:17]
            comp_data = block[17 : 17 + comp_size]
            raw = lzma.decompress(props + struct.pack("<Q", uncomp_size) + comp_data, format=lzma.FORMAT_ALONE)
        else:
            raw = block

        raw_off = 0
        while raw_off + 8 <= len(raw):
            dyn_combo_id, bytecode_size = struct.unpack_from("<iI", raw, raw_off)
            raw_off += 8
            if dyn_combo_id == -1:
                break
            if raw_off + bytecode_size > len(raw):
                raise ValueError(
                    f"{name}: truncated dynamic combo {dyn_combo_id} in static combo {combo_id}"
                )
            validate_shader_bytecode(f"{name}[s={combo_id},d={dyn_combo_id}]", raw[raw_off : raw_off + bytecode_size])
            validated_combos += 1
            raw_off += bytecode_size

    if validated_combos == 0:
        raise ValueError(f"{name}: no shader bytecode combos found")



class GMAWriter:
    HEADER = b"GMAD"
    VERSION = 3

    def __init__(self, name, steam_id64):
        self.name = name
        self.steam_id64 = steam_id64
        self.author = "unknown"
        self.description = ""
        self.entries = []

    def add_file(self, name, content):
        self.entries.append({"name": name, "content": content})

    @staticmethod
    def _write_c_string(f, s):
        if "\0" in s:
            raise ValueError("String contains null byte")
        f.write(s.encode("utf-8") + b"\x00")

    def get_data(self):
        buffer = io.BytesIO()
        buffer.write(self.HEADER)
        buffer.write(struct.pack("B", self.VERSION))
        buffer.write(struct.pack("<Q", self.steam_id64))
        buffer.write(struct.pack("<Q", int(time.time())))
        buffer.write(b"\x00")
        self._write_c_string(buffer, self.name)
        self._write_c_string(buffer, self.description)
        self._write_c_string(buffer, self.author)
        buffer.write(struct.pack("<i", 1))
        for i, e in enumerate(self.entries, start=1):
            buffer.write(struct.pack("<I", i))
            self._write_c_string(buffer, e["name"])
            buffer.write(struct.pack("<Q", len(e["content"])))
            buffer.write(struct.pack("<I", 0))
        buffer.write(struct.pack("<I", 0))
        for e in self.entries:
            buffer.write(e["content"])
        buffer.write(struct.pack("<I", 0))
        return buffer.getvalue()


def main():
    # Directory containing the shaders to be compiled.
    shaders_dir = os.path.join("src", "shaders", "fxc")
    if os.path.isdir(shaders_dir):
        for filename in os.listdir(shaders_dir):
            if filename.endswith(".vcs"):
                os.remove(os.path.join(shaders_dir, filename))

    if os.name == "nt":
        subprocess.run(["cmd", "/c", "build_shaders.bat"], check=True)
    else:
        subprocess.run(["sh", "build_shaders.sh"], check=True)

    version = str(int(time.time()))
    writer = GMAWriter(f"RNDX_{version}", 12345678901234567)

    if not os.path.exists(shaders_dir):
        print(f"Error: The directory '{shaders_dir}' does not exist.")
        sys.exit(1)

    expected = expected_vcs_files()
    actual = sorted(
        filename
        for filename in os.listdir(shaders_dir)
        if os.path.isfile(os.path.join(shaders_dir, filename))
    )
    missing = sorted(set(expected) - set(actual))
    if missing:
        print(f"Error: Missing compiled shader file(s): {', '.join(missing)}")
        sys.exit(1)

    for filename in actual:
        file_path = os.path.join(shaders_dir, filename)
        if filename.endswith(".vcs"):
            validate_vcs(file_path)
        with open(file_path, "rb") as file:
            content = file.read()
        # Prefix the filename with the Unix timestamp version.
        new_filename = f"shaders/fxc/{version}_{filename}"
        writer.add_file(new_filename, content)

    binary_data = writer.get_data()

    b64_encoded_data = base64.b64encode(binary_data).decode("utf-8")

    # Load and modify the src/rndx.lua file by replacing placeholders.
    rndx_path = os.path.join("src", "rndx.lua")
    if not os.path.exists(rndx_path):
        print(f"Error: The file '{rndx_path}' does not exist.")
        sys.exit(1)

    with open(rndx_path, "r", encoding="utf-8") as f:
        lua_content = f.read()

    lua_content = lua_content.replace("SHADERS_VERSION_PLACEHOLDER", version)
    lua_content = lua_content.replace(
        "SHADERS_GMA_PLACEHOLDER", b64_encoded_data)
    lua_content = "".join(
        re.sub(r"(?<!\.)\bRNDX\b", "RiceLib.Libraries.RNDX", line)
        if line.lstrip().startswith("---@") else line
        for line in lua_content.splitlines(keepends=True)
    )

    # Write the updated content back to the file.
    output_path = os.path.join("src", "rndx_compiled.lua")
    with open(output_path, "w", encoding="utf-8") as f:
        f.write(lua_content)

    print(f"Processing complete. Output written to: {output_path}")


if __name__ == "__main__":
    main()
