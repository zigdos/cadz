#!/usr/bin/env bash
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
OCCT=${OCCT:-${ZDOS_PORTS_SRC:?set OCCT or ZDOS_PORTS_SRC}/OCCT}
ZIGDOS=${ZIGDOS:-$HERE/../zdos}
CORES=$(getconf _NPROCESSORS_ONLN)
export JOBS=${JOBS:-$((CORES > 5 ? CORES - 3 : CORES > 1 ? CORES - 1 : 1))}
INC=$HERE/build/occt/include

TOOLKITS="FoundationClasses/TKernel FoundationClasses/TKMath
ModelingData/TKG2d ModelingData/TKG3d ModelingData/TKGeomBase ModelingData/TKBRep
ModelingAlgorithms/TKGeomAlgo ModelingAlgorithms/TKTopAlgo ModelingAlgorithms/TKPrim
ModelingAlgorithms/TKShHealing ModelingAlgorithms/TKBO ModelingAlgorithms/TKBool
ModelingAlgorithms/TKMesh ModelingAlgorithms/TKFillet ModelingAlgorithms/TKOffset ModelingAlgorithms/TKHLR
DataExchange/TKDE DataExchange/TKXSBase DataExchange/TKDESTEP"
SKIP='/(GTests|STEPCAFControl)/|/(DESTEP_(ConfigurationNode|Provider)|STEPConstruct_(Styles|RenderingProperties))'

if [ ! -f "$INC/Standard_Version.hxx" ]; then
    mkdir -p "$INC"
    find "$OCCT/src" \( -name '*.hxx' -o -name '*.lxx' -o -name '*.gxx' -o -name '*.pxx' -o -name '*.h' \) \
        -not -path '*/GTests/*' -not -path '*/Draw/*' -exec ln -sf -t "$INC" {} +
    v() { sed -n "s/^set *(OCC_VERSION_$1 *\"\{0,1\}\([0-9]*\).*/\1/p" "$OCCT/adm/cmake/version.cmake"; }
    sed -e "s/@OCC_VERSION_MAJOR@/$(v MAJOR)/g" -e "s/@OCC_VERSION_MINOR@/$(v MINOR)/g" \
        -e "s/@OCC_VERSION_MAINTENANCE@/$(v MAINTENANCE)/g" -e '/@SET_OCC_VERSION_DEVELOPMENT@/d' \
        "$OCCT/adm/templates/Standard_Version.hxx.in" > "$INC/Standard_Version.hxx.tmp"
    mv "$INC/Standard_Version.hxx.tmp" "$INC/Standard_Version.hxx"
fi

# OCCT writes outside an array when a range comes reversed: a crash in some chamfers
FIX=$INC/Extrema_GGExtPC.hxx
if [ -L "$FIX" ]; then
    sed -e '1i // Changed for CADZ on 2026-12-27: "aFirstUsedKnot >= aLastUsedKnot" was "=="' \
        -e 's/if (aFirstUsedKnot == aLastUsedKnot)/if (aFirstUsedKnot >= aLastUsedKnot)/' "$FIX" > "$FIX.tmp"
    grep -q 'if (aFirstUsedKnot >= aLastUsedKnot)' "$FIX.tmp"
    mv "$FIX.tmp" "$FIX"
fi

compile() {
    local o=$1 s i=0
    shift
    local new=1
    [ -f "$o" ] && { new=0; for s in "$@"; do [ "$s" -nt "$o" ] && new=1; done; }
    [ $new = 1 ] || return 0
    case $1 in *.c) ${CXX/c++/cc} $(sed "s/-std=[a-z+0-9]*//g" <<< "$FLAGS") -c "$1" -o "$o"; return ;; esac
    if [ $# = 1 ]; then
        $CXX $FLAGS -c "$1" -o "$o.tmp.o" 2> "$o.log" && mv "$o.tmp.o" "$o" && rm -f "$o.log" && return 0
        echo "FAILED $1 ($o.log)"
        return 1
    fi
    for s in "$@"; do echo "#include \"$s\""; done > "$o.cxx"
    if [ ! -f "$o.apart" ] && $CXX $FLAGS -c "$o.cxx" -o "$o.tmp.o" 2> "$o.log"; then
        mv "$o.tmp.o" "$o"
        rm -f "$o.log"
        return 0
    fi
    : > "$o.apart"
    local bad=0 parts=()
    for s in "$@"; do
        i=$((i + 1))
        if $CXX $FLAGS -c "$s" -o "$o.$i.part" 2> "$o.$i.log"; then
            rm -f "$o.$i.log"
            parts+=("$o.$i.part")
        else
            echo "FAILED $s ($o.$i.log)"
            bad=1
        fi
    done
    [ $bad = 0 ] || return 1
    zig ld.lld -r -o "$o.tmp.o" "${parts[@]}" 2>/dev/null && mv "$o.tmp.o" "$o" || {
        for i in "${!parts[@]}"; do mv "${parts[$i]}" "$o.$i.o"; done
        : > "$o"
    }
    rm -f "$o".*.part
}
export -f compile

# Zig's own C++ library for WebAssembly is built without exceptions
WASM="-mcpu=generic+exception_handling+bulk_memory+simd128+nontrapping_fptoint+sign_ext+mutable_globals -fwasm-exceptions"
WASM+=" -mllvm -wasm-enable-eh -Xclang -exception-model=wasm -D_REENTRANT -U_LIBCPP_HAS_NO_THREADS -D_LIBCPP_HAS_THREAD_API_PTHREAD"
WASM+=" -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_MMAN -I$HERE/src/web"
runtime() {
    local out=$1 lib
    lib=$(zig env | sed -n 's/.*"lib_dir": "\(.*\)".*/\1/p')
    mkdir -p "$out/runtime"
    export FLAGS="-std=c++23 -O2 -g0 -w -DNDEBUG -fdeclspec -fvisibility=hidden -fvisibility-inlines-hidden -D_LIBCPP_BUILDING_LIBRARY -DLIBCXX_BUILDING_LIBCXXABI
        -D_LIBCXXABI_BUILDING_LIBRARY -D__WASM_EXCEPTIONS__ -I$lib/libcxx/src -I$lib/libcxxabi/src -I$lib/libcxxabi/include -I$lib/libunwind/include"
    FLAGS=$(echo $FLAGS)
    { ls "$lib"/libunwind/src/Unwind-wasm.c "$lib"/libcxxabi/src/*.cpp "$lib"/libcxx/src/{,ryu/,filesystem/}*.cpp | grep -vE 'cxa_noexception|random_shuffle|cxa_thread_atexit|int128_builtins'
    } | awk -v out="$out/runtime" '{ n = split($0, p, "/"); print out "/" p[n-2] "-" p[n] ".o " $0 }' > "$out/runtime/list"
    nice xargs -P "$JOBS" -L 1 bash -c 'compile "$@"' _ < "$out/runtime/list" || return 1
    rm -f "$out/libcxx.a"
    zig ar rcs "$out/libcxx.a" "$out"/runtime/*.o
}

build() {
    local t=$1
    local out=$HERE/build/occt/$t
    if [ -f "$out/libocct.a" ]; then
        echo "== $t: there already (delete build/occt/$t to compile it again)"
        return
    fi
    mkdir -p "$out/obj"
    case $t in
        zdos-*) CXX="$ZIGDOS/sdk/bin/zdos-c++ --arch=${t#zdos-}" ;;
        wasm32-*) CXX="zig c++ -target $t $WASM" ;;
        *bsd | native) CXX="zig c++" ;; # only on itself
        *) CXX="zig c++ -target $t" ;;
    esac
    export CXX
    export FLAGS="-std=c++17 -O2 -g0 -w -DNDEBUG -DOCCT_NO_DEPRECATED -DOCCT_STATIC_BUILD -ffunction-sections -fdata-sections -fno-sanitize=undefined -I$INC
        -ffile-prefix-map=$OCCT/src/=OCCT/ -ffile-prefix-map=$INC/=OCCT/"
    FLAGS=$(echo $FLAGS)
    case $t in wasm32-*) FLAGS+=" -include shim.h" ;; esac
    case $t in zdos-*) FLAGS+=" -DOCCT_CLOCALE_POSIX2008 -DEDQUOT=122 -include sys/utsname.h" ;; esac
    case $t in *windows*) FLAGS+=" -D_WIN32_WINNT=0x0601 -DNOMINMAX -DUNICODE -D_UNICODE -D_USE_MATH_DEFINES -std=gnu++17" ;; wasm32-*) ;; *) FLAGS+=" -fPIC" ;; esac
    local skip=$SKIP
    case $t in wasm32-*) skip+='|/(OSD_signal|Standard_StackTrace)\.cxx' ;; esac
    local k
    for k in $TOOLKITS; do
        find "$OCCT/src/$k" \( -name '*.cxx' -o -name '*.cpp' -o -name '*.c' \) | grep -vE "$skip" | sort | awk -v out="$out/obj" '
            { n = split($0, p, "/"); k = p[n-1]
              if (!/\.cxx$/) { print out "/" p[n] ".o " $0; next }
              most = k ~ /^(RWStep|Step(AP|Basic|Data|Dim|Elem|FEA|Geom|Kine|Repr|Shape|Visual))/ ? 24 : 8
              if (k != was || c >= most) { if (l) print l; if (k != was) b = 0; b++; c = 0; was = k; l = out "/" k "-" b ".o" }
              l = l " " $0; c++ }
            END { if (l) print l }'
    done > "$out/list"
    echo "== $t: $(wc -l < "$out/list") batches, $JOBS at a time"
    nice xargs -P "$JOBS" -L 1 bash -c 'compile "$@"' _ < "$out/list" || { echo "$t: some failed" >&2; return 1; }
    find "$out/obj" -name '*.o' -size +0 -not -name '*.tmp.o' | sort > "$out/objects"
    case $t in wasm32-*) runtime "$out" || return 1 ;; esac
    rm -f "$out/new.a"
    zig ar rcs "$out/new.a" "@$out/objects"
    mv "$out/new.a" "$out/libocct.a"
    rm -rf "$out"/{obj,runtime,list,objects}
    ls -la "$out/libocct.a"
}
if [ $# -eq 0 ]; then
    case $(uname -s) in
        Linux) set -- "$(uname -m)-linux-gnu.2.28" ;;
        Darwin) set -- "$(uname -m | sed s/arm64/aarch64/)-macos" ;;
        *BSD) set -- "$(uname -m | sed s/amd64/x86_64/)-$(uname -s | tr A-Z a-z)" ;;
        *) set -- native ;;
    esac
fi
for t in "$@"; do build "$t"; done
