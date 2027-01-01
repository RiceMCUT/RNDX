#!/bin/sh
# wine equivalent of build_shaders.bat; enforces native Microsoft d3dcompiler_47.dll
set -e

export WINEDLLOVERRIDES="d3dcompiler_47=n"

if ! wine ShaderCompile.exe -help >/dev/null 2>&1; then
    echo "Error: native 64-bit Microsoft d3dcompiler_47.dll is required to cross-compile shaders." >&2
    echo "Wine's builtin d3dcompiler_47 (vkd3d-shader) emits invalid D3D9 SM3.0 bytecode that fails on native Windows." >&2
    echo "Install it into your Wine prefix with: winetricks d3dcompiler_47" >&2
    exit 1
fi

shader_path=$(winepath -w "$PWD/src")
cr=$(printf '\r')

while IFS= read -r line || [ -n "$line" ]; do
    line=${line%"$cr"}

    case "$line" in
        ''|*[!0-9a-zA-Z_./-]* )
            # Check for blank or comment lines after trimming leading whitespace
            trimmed=$line
            while [ "${trimmed# }" != "$trimmed" ]; do trimmed=${trimmed# }; done
            while [ "${trimmed#	}" != "$trimmed" ]; do trimmed=${trimmed#	}; done
            case "$trimmed" in
                ''|'//'*) continue ;;
            esac
            ;;
    esac

    file=""
    versions=""
    for tok in $line; do
        case "$tok" in
            -v-20b|-v-30)
                ver=${tok#-v-}
                versions="${versions:+$versions }$ver"
                ;;
            *)
                file="$tok"
                ;;
        esac
    done

    [ -n "$file" ] || continue

    if [ -z "$versions" ]; then
        echo "Warning: No valid version found in line: $line. Falling back to version 20b." >&2
        versions="20b"
    fi

    for ver in $versions; do
        echo "Compiling '$file' with version '$ver'"
        wine ShaderCompile.exe /O 3 -force -ver "$ver" -shaderpath "$shader_path" "$file"
    done
done < compile_shader_list.txt
