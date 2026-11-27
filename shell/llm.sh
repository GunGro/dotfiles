# shellcheck shell=bash
# Local LLM helpers: one llama-server on loopback serves both editor
# completion (llama.vim in nvim) and chat edits (Aider). Nothing leaves the
# machine. Opt in with DOTFILES_LLM=1 in shell/local_env.sh.
#
#   llm-serve [coder|coder7b]  start llama-server (tmux window "llm" when in tmux)
#                              coder:   Qwen3-Coder-30B-A3B, completion + chat (default)
#                              coder7b: Qwen2.5-Coder-7B, completion only, all on the GPU
#   llm-stop                   stop it and free the GPU
#   llm-status                 up or not, the model, GPU memory in use
#   pair [aider args] [files]  Aider in a tmux split beside you (PAIR_HERE=1: this pane)
#
# Overrides: LLM_PORT (8080), LLM_NCMOE (30: expert layers kept in RAM; lower is
# faster while it fits in VRAM). nvim loads llama.vim only while the server is
# up, so start the server first and then nvim.

: "${LLM_HOST:=127.0.0.1}"
: "${LLM_PORT:=8080}"
LLM_FLAG="${XDG_RUNTIME_DIR:-/tmp}/llm-server"

_llm_args() {
    case "$1" in
        coder) _llm_alias=qwen3-coder-30b _llm_a=(-hf unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF:Q4_K_M
                --alias qwen3-coder-30b -ngl 99 --n-cpu-moe "${LLM_NCMOE:-30}"
                -c 40960 -np 2 --kv-unified -fa on -ctk q8_0 -ctv q8_0 --jinja) ;;
        coder7b) _llm_alias=qwen2.5-coder-7b _llm_a=(-hf ggml-org/Qwen2.5-Coder-7B-Q8_0-GGUF
                --alias qwen2.5-coder-7b -ngl 99 -c 16384 -np 2 --kv-unified
                -fa on -ctk q8_0 -ctv q8_0) ;;
        *) echo "llm-serve: unknown model '$1' (coder, coder7b)" >&2; return 2 ;;
    esac
}

llm-up() {
    curl -sf -m 2 "http://$LLM_HOST:$LLM_PORT/health" >/dev/null 2>&1
}

llm-serve() {
    local name="${1:-coder}" n=0
    _llm_args "$name" || return
    if ! command -v llama-server >/dev/null; then
        echo "llm-serve: llama-server is not on PATH" >&2
        return 2
    fi
    if llm-up; then
        echo "llm-serve: already up ($(cat "$LLM_FLAG" 2>/dev/null || echo unknown model)); llm-stop first to switch"
        return 0
    fi
    local cmd="llama-server --host $LLM_HOST --port $LLM_PORT ${_llm_a[*]}"
    if [ -n "${TMUX:-}" ]; then
        tmux new-window -d -n llm "$cmd; rm -f '$LLM_FLAG'; echo 'llama-server exited'; read -r line"
    else
        local log="${XDG_STATE_HOME:-$HOME/.local/state}/llm-server.log"
        mkdir -p "${log%/*}"
        nohup sh -c "$cmd; rm -f '$LLM_FLAG'" >"$log" 2>&1 &
        echo "llm-serve: log in $log"
    fi
    printf 'llm-serve: loading %s ' "$name"
    while [ "$n" -lt 300 ]; do
        n=$((n + 1))
        if llm-up; then
            echo "$_llm_alias" >"$LLM_FLAG"
            echo "up on $LLM_HOST:$LLM_PORT"
            return 0
        fi
        printf .
        sleep 2
    done
    echo
    echo "llm-serve: not up after 10 min (first download?); see the llm window or log" >&2
    return 1
}

llm-stop() {
    pkill -f "llama-server --host $LLM_HOST --port $LLM_PORT" && echo "llm-stop: stopped"
    rm -f "$LLM_FLAG"
}

llm-status() {
    if llm-up; then
        echo "up: $(cat "$LLM_FLAG" 2>/dev/null || echo unknown model) on $LLM_HOST:$LLM_PORT"
    else
        echo "down"
    fi
    command -v nvidia-smi >/dev/null &&
        nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader
}

pair() {
    if ! command -v aider >/dev/null; then
        echo "pair: aider not found (uv tool install --python 3.12 aider-chat)" >&2
        return 2
    fi
    if ! llm-up; then
        echo "pair: no model server; run llm-serve first" >&2
        return 2
    fi
    local model
    model=$(cat "$LLM_FLAG" 2>/dev/null)
    if [ "$model" = qwen2.5-coder-7b ]; then
        echo "pair: coder7b is a completion model; llm-stop && llm-serve coder for chat" >&2
        return 2
    fi
    local cmd=(env LITELLM_LOCAL_MODEL_COST_MAP=True aider --model "openai/${model:-qwen3-coder-30b}" "$@")
    if [ -n "${TMUX:-}" ] && [ -z "${PAIR_HERE:-}" ]; then
        tmux split-window -h -c "$PWD" "$(printf '%q ' "${cmd[@]}")"
    else
        "${cmd[@]}"
    fi
}
