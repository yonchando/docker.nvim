#!/usr/bin/env bash
# Run the docker.nvim headless test scripts.
#
#   tests/run.sh                  run all tests (docker tests are skipped if no daemon)
#   tests/run.sh config spinner   run only tests/test_config.lua and tests/test_spinner.lua
#   tests/run.sh --actions        also run test_actions_docker.lua, which creates, starts,
#                                 stops and removes a throwaway container `docker-nvim-test`
#                                 (from nginx:alpine), and removes a throwaway tag
#                                 `docker-nvim-test:rmi`. It never touches anything else.
#
# nui.nvim is found via $NUI, or the usual lazy.nvim / vim.pack / packer locations.
# Each test prints PASS/FAIL lines and ends with "ALL PASS" or "N FAILED".

set -u
cd "$(dirname "$0")/.."

ACTIONS=0
ONLY=()
for arg in "$@"; do
    case "$arg" in
        --actions) ACTIONS=1 ;;
        -h | --help)
            sed -n '2,13p' "$0"
            exit 0
            ;;
        *) ONLY+=("$arg") ;;
    esac
done

find_nui() {
    if [ -n "${NUI:-}" ] && [ -d "$NUI/lua/nui" ]; then
        echo "$NUI"
        return
    fi
    local data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
    for dir in "$data/lazy/nui.nvim" "$data"/site/pack/*/opt/nui.nvim "$data"/site/pack/*/start/nui.nvim; do
        if [ -d "$dir/lua/nui" ]; then
            echo "$dir"
            return
        fi
    done
}

NUI_DIR="$(find_nui)"
if [ -z "$NUI_DIR" ]; then
    echo "nui.nvim not found; set NUI=/path/to/nui.nvim" >&2
    exit 2
fi

# Tests that talk to a real Docker daemon (read-only, except test_actions_docker).
DOCKER_TESTS=" cli sections_load container_lines container_details icons_images drivers load_on_open actions_docker "
HAVE_DOCKER=0
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    HAVE_DOCKER=1
fi

# Without a docker CLI, :Docker refuses to open; put a fake one (always "daemon down")
# on PATH so the panel tests still run. Docker tests are skipped in that case anyway.
if ! command -v docker >/dev/null 2>&1; then
    PATH="$PWD/tests/bin:$PATH"
    export PATH
fi

ORDER=(config panel_toggle title_help spinner cli sections_load container_lines container_details
    icons_images highlights drivers load_on_open actions actions_visual actions_images compose console missing_cli actions_docker)
if [ ${#ONLY[@]} -gt 0 ]; then
    ORDER=("${ONLY[@]}")
fi

TEST_CONTAINER=docker-nvim-test
TEST_IMAGE=docker-nvim-test:rmi # an extra tag on nginx:alpine: removing it only untags
cleanup_container() {
    docker rm -f "$TEST_CONTAINER" >/dev/null 2>&1 || true
    docker rmi "$TEST_IMAGE" >/dev/null 2>&1 || true
}

failed=0
for name in "${ORDER[@]}"; do
    file="tests/test_${name}.lua"
    if [ ! -f "$file" ]; then
        printf '%-20s missing (%s)\n' "$name" "$file"
        failed=1
        continue
    fi
    if [[ "$DOCKER_TESTS" == *" $name "* ]] && [ "$HAVE_DOCKER" -eq 0 ]; then
        printf '%-20s skipped (no docker daemon)\n' "$name"
        continue
    fi
    if [ "$name" = actions_docker ]; then
        if [ "$ACTIONS" -eq 0 ]; then
            printf '%-20s skipped (pass --actions to run; uses a throwaway container)\n' "$name"
            continue
        fi
        if docker ps -a --format '{{.Names}}' | grep -qx "$TEST_CONTAINER"; then
            printf '%-20s skipped (a container named %s already exists)\n' "$name" "$TEST_CONTAINER"
            continue
        fi
        if docker image inspect "$TEST_IMAGE" >/dev/null 2>&1; then
            printf '%-20s skipped (an image named %s already exists)\n' "$name" "$TEST_IMAGE"
            continue
        fi
        if ! docker create --name "$TEST_CONTAINER" nginx:alpine >/dev/null 2>&1; then
            printf '%-20s skipped (could not create %s from nginx:alpine)\n' "$name" "$TEST_CONTAINER"
            continue
        fi
        trap cleanup_container EXIT
        docker tag nginx:alpine "$TEST_IMAGE"
    fi

    out="$(nvim --headless -u NONE -i NONE --cmd "set rtp+=.,$NUI_DIR" --cmd "runtime plugin/docker.lua" \
        -c "edit README.md" -c "luafile $file" -c "qa!" 2>&1 | sed 's/PASS /\nPASS /g;s/FAIL /\nFAIL /g')"
    [ "$name" = actions_docker ] && cleanup_container

    pass=$(grep -c '^PASS' <<<"$out")
    fail=$(grep -c '^FAIL' <<<"$out")
    if [ "$fail" -eq 0 ] && [ "$pass" -gt 0 ] && ! grep -qE 'E5113|[0-9]+ FAILED' <<<"$out"; then
        printf '%-20s ok   (%d checks)\n' "$name" "$pass"
    else
        printf '%-20s FAIL (%d passed, %d failed)\n' "$name" "$pass" "$fail"
        grep -E '^FAIL|E5113|Error' <<<"$out" | sed 's/^/    /'
        failed=1
    fi
done
exit "$failed"
