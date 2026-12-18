# Shared helpers for bin/citron-container and bin/citron-container-bench.
# Sourced by bash; not executable on its own.

CITRON_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CITRON_IMAGE=${CITRON_IMAGE:-localhost/citron}
CITRON_HF_REPO=ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF
CITRON_HF_MODEL=Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
CITRON_HF_SHARD=ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

require_image() {
  podman image exists "$CITRON_IMAGE" ||
    die "image $CITRON_IMAGE not found; build it with: podman build -t citron $CITRON_ROOT"
}

# The snapshot directory of the default model in the Hugging Face cache, if downloaded.
hf_snapshot() {
  local hub=${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}
  local repo=$hub/models--${CITRON_HF_REPO//\//--}
  [[ -f $repo/refs/main ]] || return 1
  local snapshot=$repo/snapshots/$(<"$repo/refs/main")
  [[ -e $snapshot/$CITRON_HF_MODEL && -e $snapshot/$CITRON_HF_SHARD ]] || return 1
  echo "$snapshot"
}

# Bind mounts accumulate here; each host directory is mounted read-only at its own path so
# file arguments, and symlinks such as those in the Hugging Face cache, resolve unchanged.
MOUNTS=()
declare -A MOUNTED=()
mount_dir() {
  local dir=$1
  [[ $dir == / ]] && die "refusing to mount / into the container"
  [[ -n ${MOUNTED[$dir]:-} ]] && return
  MOUNTED[$dir]=1
  MOUNTS+=(-v "$dir:$dir:ro")
}

# Mount the directory of FILE and of every link in its symlink chain (the Hugging Face
# cache links snapshots/ -> models--*/blobs/ -> hub/blobs/NN/); set REPLY to FILE's
# absolute path. (Not meant for $(...): the mounts must be recorded in this shell.)
mount_file() {
  local file=$1
  [[ -f $file ]] || die "file not found: $file"
  local abs hop target
  abs=$(realpath -s -- "$file")
  hop=$abs
  while :; do
    mount_dir "$(dirname "$hop")"
    [[ -L $hop ]] || break
    target=$(readlink -- "$hop")
    [[ $target == /* ]] || target=$(dirname "$hop")/$target
    hop=$(realpath -s -- "$target")
  done
  mount_dir "$(dirname "$(realpath -- "$abs")")"
  REPLY=$abs
}

# Copy the arguments into ARGS, making the values of the options listed in the caller's
# FILE_OPTIONS absolute, mounted paths. HAS[name] is set for each option seen (e.g. HAS[model]).
declare -A HAS=()
ARGS=()
rewrite_file_args() {
  ARGS=()
  while (($#)); do
    local arg=$1 name value
    shift
    if [[ $arg == --*=* ]]; then
      name=${arg%%=*}; value=${arg#*=}
    else
      name=$arg; value=
    fi
    HAS[${name#--}]=1
    if [[ " ${FILE_OPTIONS[*]} " == *" $name "* ]]; then
      if [[ $arg != *=* ]]; then
        (($#)) || die "$name requires a value"
        value=$1; shift
      fi
      if [[ -f $value || $value == */* ]]; then
        mount_file "$value"
        value=$REPLY
      fi
      ARGS+=("$name" "$value")
    else
      ARGS+=("$arg")
    fi
  done
}

# Without --shard, Citron looks for -00002-of-00002.gguf beside --model; mount that file (and
# its symlink chain) too, since it may live elsewhere, as in the Hugging Face cache.
mount_inferred_shard() {
  [[ -n ${HAS[shard]:-} ]] && return
  local i model second
  for ((i = 0; i < ${#ARGS[@]} - 1; i++)); do
    [[ ${ARGS[i]} == --model ]] && model=${ARGS[i + 1]}
  done
  [[ -n ${model:-} && $model == *-00001-of-00002.gguf ]] || return 0
  second=${model%-00001-of-00002.gguf}-00002-of-00002.gguf
  if [[ -f $second ]]; then mount_file "$second"; fi
}

# Add --model and --shard from the Hugging Face cache unless --model was given.
default_model_args() {
  if [[ -n ${HAS[model]:-} ]]; then
    mount_inferred_shard
    return
  fi
  local snapshot
  snapshot=$(hf_snapshot) ||
    die "no --model given and $CITRON_HF_REPO is not in the Hugging Face cache; download it with:
  hf download $CITRON_HF_REPO $CITRON_HF_MODEL $CITRON_HF_SHARD"
  mount_file "$snapshot/$CITRON_HF_MODEL"
  ARGS+=(--model "$REPLY")
  if [[ -z ${HAS[shard]:-} ]]; then
    mount_file "$snapshot/$CITRON_HF_SHARD"
    ARGS+=(--shard "$REPLY")
  fi
}

# The Q8_0 DFlash2 drafter, where the README's conversion writes it and citron-bench looks.
CITRON_DRAFT=build/iterate/draft-q8.gguf
draft_missing() {
  echo "$(basename "$0"): no DFlash2 drafter at $CITRON_DRAFT; see \"Building with Podman\" in README.md" >&2
}

# GPU access: the render nodes, the caller's render/video groups (rootless), and no SELinux
# relabeling so large model directories can be mounted without :z.
GPU_ARGS=(--device /dev/dri --group-add keep-groups --security-opt label=disable)

# Extra podman run arguments, split on whitespace, e.g. CITRON_PODMAN_ARGS='--env CITRON_PROFILE=decode'.
read -r -a EXTRA_ARGS <<<"${CITRON_PODMAN_ARGS:-}"
