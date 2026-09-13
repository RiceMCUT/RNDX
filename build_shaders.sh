#!/bin/sh
# wine equivalent of build_shaders.bat; every entry in compile_shader_list.txt is -v-30
set -e
grep -v '^\s*\($\|//\)' compile_shader_list.txt | while read -r file _; do
    wine ShaderCompile.exe /O 3 -ver 30 -shaderpath "$PWD/src" "$file"
done
