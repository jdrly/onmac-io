#!/bin/bash
job_dir=${RUNNER_TEMP:?}/jobs
job_limit=${CI_JOBS:-$(getconf _NPROCESSORS_ONLN)}
(( job_limit > 0 )) || job_limit=1
job_names=()
job_pids=()

start() {
  local name=$1
  shift
  mkdir -p "$job_dir"
  while (( $(jobs -pr | wc -l) >= job_limit )); do sleep 0.1; done
  (
    set -euo pipefail
    export CI_JOB=$name
    job_names=() job_pids=()
    SECONDS=0
    trap 'echo "$SECONDS" > "$job_dir/$CI_JOB.seconds"' EXIT
    "$@"
  ) > "$job_dir/$name.log" 2>&1 < /dev/null &
  job_names+=("$name")
  job_pids+=("$!")
}

finish() {
  local i name code open="::group::" close="::endgroup::" failed=""
  [[ -z ${CI_JOB:-} ]] || open="--- " close=""
  for i in "${!job_pids[@]}"; do
    name=${job_names[$i]}
    code=0
    wait "${job_pids[$i]}" || code=$?
    echo "$open$name: exit $code after $(cat "$job_dir/$name.seconds")s"
    cat "$job_dir/$name.log"
    echo "$close"
    [[ $code == 0 ]] || failed+=" $name"
  done
  job_names=()
  job_pids=()
  [[ -z $failed ]] || { echo "::error::failed jobs:$failed"; return 1; }
}
