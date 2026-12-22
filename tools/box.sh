#!/usr/bin/env bash
# Drive an app on a box: open it as the test profile, press keys, read its
# log, take screenshots. One call can run several steps, joined by +.
#
#     BOX=root@YOUR_BOX_ADDRESS PROFILE="YOUR_PROFILE" tools/box.sh STEP [+ STEP]...
#     tools/box.sh try oriel + keys down select + shot details
#     tools/box.sh done
#
# `try APP` opens the build in .cache/out/ in place of the installed add-on,
# without replacing it; `start APP` opens what's there. `done` puts the box
# back. `tools/box.sh help` lists the steps. OWNER names the session driving
# the box, so two of them don't get in each other's way.
#
# Screenshots land in .cache/box/. Everything on the box stays in
# /tmp/oriel-box, which a restart clears.
set -euo pipefail
FROM=$PWD
cd "$(dirname "$0")/.."
ROOT=/tmp/oriel-box
if [[ $# = 0 || $1 = help || $1 = -h || $1 = --help ]]; then
  python3 -c 'import ast, sys; print(ast.get_docstring(ast.parse(open(sys.argv[1]).read())))' tools/box/drive.py
  echo
  echo "    try APP [--env N=V]...    start, with the build in .cache/out/ (first step only)"
  exit
fi
BOX=${BOX:?set BOX to the SSH destination, e.g. root@YOUR_BOX_ADDRESS}
OWNER=${OWNER:-$(id -un)@$(uname -n)}

quote() {
  local out='' arg
  for arg in "$@"; do out="$out '$(printf %s "$arg" | sed "s/'/'\\\\''/g")'"; done
  printf %s "${out# }"
}

tmp_paths=()
trap 'if (( ${#tmp_paths[@]} )); then rm -rf "${tmp_paths[@]}"; fi' EXIT

# Send the tools & run them in one connection. exec lets drive.py notice when it closes.
drive() {
  COPYFILE_DISABLE=1 tar -cf - -C tools/box kodirpc.py boxapp.py drive.py ${run_stage:+-C "$run_stage" "run/$script"} |
    ssh -o ConnectTimeout=5 "$BOX" "mkdir -p $ROOT/tools && tar -xf - -C $ROOT/tools && cd $ROOT/tools &&
      PROFILE=$(quote "${PROFILE:-}") OWNER=$(quote "$OWNER") SHOT_DIR=$(quote "$shot_id") PYTHONDONTWRITEBYTECODE=1 exec python3 drive.py $(quote "$@")"
}

script='' run_stage='' shot_id=''
args=("$@")
for i in "${!args[@]}"; do
  if [[ ${args[i]} = run && ($i = 0 || ${args[i-1]} = +) ]]; then
    file=${args[i+1]:?run needs a Python file}
    [[ $file = /* ]] || file=$FROM/$file
    [[ -f $file ]] || { echo "run: no file $file" >&2; exit 2; }
    [[ -z $script ]] || { echo "run works once per call" >&2; exit 2; }
    script=$(basename "$file")
    run_stage=$(mktemp -d)
    tmp_paths+=("$run_stage")
    mkdir -p "$run_stage/run"
    cp "$file" "$run_stage/run/$script"
    args[i+1]="run/$script"
  fi
done

if [[ ${args[0]} = try ]]; then
  ID=script.oriel.${args[1]:?try needs an app, a folder in apps/}
  [[ -f .cache/out/$ID/addon.xml ]] || { echo "no build in .cache/out/$ID; run tools/build.sh ${args[1]}" >&2; exit 2; }
  force=()
  for arg in "${args[@]:2}"; do
    [[ $arg = + ]] && break
    [[ $arg = --force ]] && force=(--force)
  done
  drive claim --close ${force[@]+"${force[@]}"}
  rsync -rlc --delete --rsync-path="mkdir -p $ROOT/builds && rsync" ".cache/out/$ID/" "$BOX:$ROOT/builds/$ID/"
  args=(start "${args[1]}" --build "${args[@]:2}")
fi

want_shots=0
for i in "${!args[@]}"; do
  if [[ ${args[i]} = shot && ($i = 0 || ${args[i-1]} = +) ]]; then want_shots=1; break; fi
done
[[ -n $script ]] && want_shots=1

status=0
if (( want_shots )); then
  shot_id="$$-$RANDOM"
  shot_log=$(mktemp)
  tmp_paths+=("$shot_log")
  drive "${args[@]}" | tee "$shot_log" || status=${PIPESTATUS[0]}
else
  drive "${args[@]}" || status=$?
fi

if (( want_shots )) && grep -q '^  shot: ' "$shot_log"; then
  new=$(mktemp -d)
  tmp_paths+=("$new")
  if [[ $status = 0 ]]; then
    rsync -r --remove-source-files "$BOX:$ROOT/shots/$shot_id/" "$new/"
  else
    rsync -r --remove-source-files "$BOX:$ROOT/shots/$shot_id/" "$new/" || true
  fi
  mkdir -p .cache/box
  for png in "$new"/*.png; do
    [[ -f $png ]] || continue
    out=.cache/box/$(basename "$png")
    # The video layer is a transparent hole in Kodi's captures.
    if command -v magick >/dev/null; then
      magick "$png" -background black -alpha remove -resize '1280x>' "$out"
    else
      mv "$png" "$out"
    fi
    echo "$PWD/$out"
  done
fi
exit "$status"
