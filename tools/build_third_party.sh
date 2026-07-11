#!/usr/bin/env sh
# Build pinned LZ4 and Zstandard sources into local static libraries.

set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
build_root="$repo_root/tools/build"
obj_root="$build_root/obj"
cc=${CC:-cc}
ar=${AR:-ar}

git -C "$repo_root" submodule update --init --recursive -- submodules/lz4 submodules/zstd
mkdir -p "$obj_root/lz4" "$obj_root/zstd"

lz4_root="$repo_root/submodules/lz4/lib"
lz4_objects=""
for name in lz4 lz4frame lz4hc xxhash; do
  object="$obj_root/lz4/$name.o"
  "$cc" -O3 -c "$lz4_root/$name.c" -I"$lz4_root" -o "$object"
  lz4_objects="$lz4_objects $object"
done
rm -f "$build_root/liblz4.a"
# Word splitting is intentional: each generated object path contains no spaces.
# shellcheck disable=SC2086
"$ar" rcs "$build_root/liblz4.a" $lz4_objects

zstd_root="$repo_root/submodules/zstd/lib"
zstd_objects=""
for source in "$zstd_root"/common/*.c "$zstd_root"/compress/*.c "$zstd_root"/decompress/*.c; do
  relative=${source#"$zstd_root"/}
  flat=$(printf '%s' "$relative" | tr '/.' '__')
  object="$obj_root/zstd/$flat.o"
  "$cc" -O2 -DZSTD_MULTITHREAD=0 -DZSTD_DISABLE_ASM=1 -c "$source" \
    -I"$zstd_root" -I"$zstd_root/common" -I"$zstd_root/compress" \
    -I"$zstd_root/decompress" -o "$object"
  zstd_objects="$zstd_objects $object"
done
rm -f "$build_root/libzstd.a"
# shellcheck disable=SC2086
"$ar" rcs "$build_root/libzstd.a" $zstd_objects

printf 'Built %s and %s\n' "$build_root/liblz4.a" "$build_root/libzstd.a"
