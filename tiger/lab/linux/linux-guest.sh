#!/usr/bin/env bash
# Builds, packages and tests TigerOCCT in a TigerLinuxLab guest, as developer, with the same
# tiger/tools scripts Windows uses. Arguments: the work folder, the version the host computed, 1 to
# build and test the verification profile too, the Draw tier, and the mode: build (the default), or
# test-package - release validation of an uploaded package with the scripts of its source archive.
# Everything the host needs back is gathered under <work>/results.
set -u
work="$1"
version="$2"
verification="$3"
tier="$4"
mode="${5:-build}"
upload="$work/upload"
src="$work/src"
results="$work/results"
export TIGEROCCT_WORK="$work/w"
mkdir -p "$src" "$results" "$TIGEROCCT_WORK/downloads"
tar -xzf "$upload/source.tar.gz" -C "$src" --strip-components=1
release="$TIGEROCCT_WORK/release"
if [ "$mode" = "test-package" ]; then
    mkdir -p "$release"
    for f in "$upload"/*; do
        case "$f" in */source.tar.gz|*linux-guest.sh) ;; *) cp "$f" "$release/" ;; esac
    done
else
    for f in "$upload"/*; do
        case "$f" in *source.tar.gz|*linux-guest.sh) ;; *) cp "$f" "$TIGEROCCT_WORK/downloads/" ;; esac
    done
fi
tools="$src/tiger/tools"
status=0

{
    echo "== guest"
    grep PRETTY_NAME /etc/os-release
    echo "processors $(nproc), memory $(free -m | awk '/Mem:/ {print $2}') MB"
    g++ --version | head -1
    cmake --version | head -1
    echo "ninja $(ninja --version)"
    pwsh --version
} | tee "$results/guest.txt"

step() {
    # step <name> <command...>: runs one stage, records its exit code and time, keeps going.
    local name="$1"; shift
    local start; start=$(date +%s)
    "$@" > "$results/$name.out" 2>&1
    local code=$?
    echo "$name exit $code after $(( $(date +%s) - start )) s"
    tail -5 "$results/$name.out" | sed 's/^/    /'
    [ $code -ne 0 ] && status=1
    return $code
}

if [ "$mode" = "test-package" ]; then
    step package-test pwsh -NoLogo -NoProfile -File "$tools/Test-TigerOcctPackage.ps1" -PackageDirectory "$release" -Version "$version"
elif step build-package pwsh -NoLogo -NoProfile -File "$tools/Build-TigerOcct.ps1" -BuildProfile package -Jobs 4; then
    if step package pwsh -NoLogo -NoProfile -File "$tools/New-TigerOcctPackage.ps1" -SourceArchivePath "$upload/source.tar.gz"; then
        step package-test pwsh -NoLogo -NoProfile -File "$tools/Test-TigerOcctPackage.ps1"
    fi
fi
if [ "$verification" = "1" ]; then
    # Three jobs: the guest's 4 GB does not hold four of OCCT's largest translation units with the GTest suite.
    if step build-verification pwsh -NoLogo -NoProfile -File "$tools/Build-TigerOcct.ps1" -BuildProfile verification -Jobs 3; then
        step test xvfb-run -a -s "-screen 0 1280x1024x24" pwsh -NoLogo -NoProfile -File "$tools/Test-TigerOcct.ps1" -Tier "$tier" -Name "$tier-linux-x64" -Parallel 4
    fi
fi

# What comes back: the build records and logs, the package, the test results.
for b in "$TIGEROCCT_WORK"/build/*; do
    [ -d "$b" ] || continue
    n=$(basename "$b")
    mkdir -p "$results/build/$n"
    cp "$b/tigerocct-build.json" "$results/build/$n/" 2>/dev/null
    cp -r "$b/tigerocct-logs" "$results/build/$n/" 2>/dev/null
done
[ -d "$TIGEROCCT_WORK/packages" ] && cp -r "$TIGEROCCT_WORK/packages" "$results/"
[ -d "$TIGEROCCT_WORK/package-test" ] && find "$TIGEROCCT_WORK/package-test" -maxdepth 2 -name '*.log' -exec cp {} "$results/" \;
# Test logs and summaries; Draw's images stay in the guest (a full run writes close to 1 GB of them).
[ -d "$TIGEROCCT_WORK/results" ] && cp -r "$TIGEROCCT_WORK/results" "$results/tests" && find "$results/tests" -name '*.png' -delete
if [ $status -eq 0 ]; then echo "PASS linux $version"; else echo "FAIL linux $version"; fi
exit $status
