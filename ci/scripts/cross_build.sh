# Shared by cross and board. No host SDK, include paths or linker flags.
cross_build() {
  local log="$LOGS/$lane.log" wrappers="$STD_ROOT/compilers/wrappers" arch tool id rc
  local -a args extra
  : > "$log"
  if [[ ! "$CROSS_TARGET" =~ ^(aarch64|x86_64)-linux-(gnu|musl)$ ]]; then
    warn "Unsupported Linux target: $CROSS_TARGET"; return 1
  fi
  arch="${CROSS_TARGET%%-*}"
  cache_args || return 1
  read -r -a extra <<< "$CROSS_ARGS"
  if [[ -n "$CROSS_TOOLCHAIN" ]]; then
    [[ -f "$CROSS_TOOLCHAIN" ]] || { warn "Missing $CROSS_TOOLCHAIN"; return 1; }
    tool="$(cd "$(dirname "$CROSS_TOOLCHAIN")" && pwd)/$(basename "$CROSS_TOOLCHAIN")"
    id="$(cksum < "$tool" | awk '{print $1}')"
    args=("-DCMAKE_TOOLCHAIN_FILE=$tool")
    CROSS_OUT="$BUILD_DIR-cross/$CROSS_TARGET-toolchain-$id"
  else
    have zig || { warn "zig missing"; return 1; }
    CROSS_OUT="$BUILD_DIR-cross/$CROSS_TARGET-zig-$(zig version)"
    args=("-DCMAKE_SYSTEM_NAME=Linux" "-DCMAKE_SYSTEM_PROCESSOR=$arch"
          "-DCMAKE_C_COMPILER=$wrappers/zig-cc;-target;$CROSS_TARGET"
          "-DCMAKE_CXX_COMPILER=$wrappers/zig-cxx;-target;$CROSS_TARGET"
          "-DCMAKE_AR=$wrappers/zig-ar" "-DCMAKE_RANLIB=$wrappers/zig-ranlib"
          "-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY" "-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY"
          "-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY" "-DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER")
  fi
  (
    unset SDKROOT MACOSX_DEPLOYMENT_TARGET LDFLAGS CPPFLAGS CFLAGS CXXFLAGS CPATH CPLUS_INCLUDE_PATH C_INCLUDE_PATH LIBRARY_PATH CMAKE_PREFIX_PATH PKG_CONFIG_PATH
    export CCACHE_NAMESPACE="${CCACHE_NAMESPACE:-cppci}-$CROSS_OUT"
    cmake -S "$SRC_DIR" -B "$CROSS_OUT" -G "$CMAKE_GENERATOR" \
      -DCMAKE_BUILD_TYPE=Debug "${args[@]}" "${CACHE_ARGS[@]}" "${extra[@]}" \
      "-DCMAKE_C_FLAGS=$WARN_FLAGS" "-DCMAKE_CXX_FLAGS=$WARN_FLAGS" &&
      cmake --build "$CROSS_OUT" -j "${JOBS:-4}" "${@}"
  ) >> "$log" 2>&1
  rc=$?
  cache_report
  return "$rc"
}
