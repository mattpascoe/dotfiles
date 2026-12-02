#!/usr/bin/env bash
# Report helpers. Sourced by dot.sh only when running report.
# shellcheck disable=SC2154

function trim_line() {
  local VALUE="$1"
  VALUE="${VALUE//$'\r'/}"
  VALUE="${VALUE#"${VALUE%%[![:space:]]*}"}"
  VALUE="${VALUE%"${VALUE##*[![:space:]]}"}"
  printf '%s\n' "$VALUE"
}

function status_field() {
  local LINE="$1" KEY="$2" WORD
  local -a WORDS
  read -r -a WORDS <<< "$LINE"
  for WORD in "${WORDS[@]}"; do
    if [[ "$WORD" == "${KEY}="* ]]; then
      printf '%s\n' "${WORD#*=}"
      return 0
    fi
  done
  return 1
}

function upgrade_label() {
  local COUNT="$1"
  case "$COUNT" in
    0) printf 'pkgs up to date' ;;
    1) printf '1 upgrade' ;;
    *)
      if [[ "$COUNT" =~ ^[0-9]+$ ]]; then
        printf '%s pkg upgrades' "$COUNT"
      else
        printf 'unknown'
      fi
      ;;
  esac
}

# Underline NEEDLE inside TEXT, then pad to WIDTH. Codes are not part of the width.
function print_marked_field() {
  local TEXT="$1" WIDTH="$2" NEEDLE="$3"
  local BEFORE AFTER PAD
  if [[ -n "$NEEDLE" && "$TEXT" == *"$NEEDLE"* ]]; then
    BEFORE="${TEXT%%"$NEEDLE"*}"
    AFTER="${TEXT#*"$NEEDLE"}"
    printf '%s%b%s%b%s' "$BEFORE" "$UL" "$NEEDLE" "$UL_OFF" "$AFTER"
    PAD=$((WIDTH - ${#TEXT}))
    if [[ $PAD -gt 0 ]]; then
      printf '%*s' "$PAD" ""
    fi
  else
    printf '%-*s' "$WIDTH" "$TEXT"
  fi
}

# ok: this checkout already has origin's tip. behind: origin has commits we do not. error: could not check.
# Uses ls-remote so we do not download objects. Fetch was the pause before the host checks.
function upstream_status() {
  local BRANCH="$1" LOCAL REMOTE REMOTE_SHA
  LOCAL=$(git -C "$DOTREPO" rev-parse HEAD 2>/dev/null) || {
    printf 'error\n'
    return
  }
  REMOTE=$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=8 -o ServerAliveInterval=5 -o ServerAliveCountMax=2" \
    git -C "$DOTREPO" ls-remote origin "refs/heads/${BRANCH}" 2>/dev/null) || {
    printf 'error\n'
    return
  }
  REMOTE_SHA="${REMOTE%%$'\t'*}"
  if [[ ! "$REMOTE_SHA" =~ ^[0-9a-f]{40}$ ]]; then
    printf 'error\n'
    return
  fi
  if [[ "$REMOTE_SHA" == "$LOCAL" ]]; then
    printf 'ok\n'
    return
  fi
  # Have the remote tip locally and it is already in our history: we are ahead, not behind.
  if git -C "$DOTREPO" cat-file -e "${REMOTE_SHA}^{commit}" 2>/dev/null \
    && git -C "$DOTREPO" merge-base --is-ancestor "$REMOTE_SHA" HEAD; then
    printf 'ok\n'
    return
  fi
  printf 'behind\n'
}

# Short hashes from different clones can differ in length. Treat either as a match if one prefixes the other.
function commits_match() {
  local LEFT="$1" RIGHT="$2"
  [[ -n "$LEFT" && -n "$RIGHT" && "$LEFT" != "-" && "$RIGHT" != "-" ]] || return 1
  [[ "$LEFT" == "$RIGHT" || "$LEFT" == "$RIGHT"* || "$RIGHT" == "$LEFT"* ]]
}

# Kill a background job and the children it started (ssh, git). SIG defaults to TERM.
function stop_job() {
  local PID="$1" SIG="${2:-TERM}"
  [[ -n "$PID" ]] || return 0
  kill -0 "$PID" 2>/dev/null || return 0
  pkill -"$SIG" -P "$PID" 2>/dev/null || true
  kill -"$SIG" "$PID" 2>/dev/null || true
}

# Read a process-substitution pipe. A stuck writer cannot hold us: each read times out.
function drain_fd() {
  local FD="$1" CHUNK="" PART RC
  while true; do
    IFS= read -r -t 1 -u "$FD" PART
    RC=$?
    if [[ $RC -eq 0 ]]; then
      printf -v CHUNK '%s%s\n' "$CHUNK" "$PART"
    else
      [[ -n "$PART" ]] && printf -v CHUNK '%s%s\n' "$CHUNK" "$PART"
      break
    fi
  done
  printf '%s' "$CHUNK"
}

function report_cleanup() {
  local PID
  [[ "${REPORT_CLEANED:-}" == 1 ]] && return 0
  REPORT_CLEANED=1
  if [[ -n "${REPORT_PIDS[*]:-}" ]]; then
    for PID in "${REPORT_PIDS[@]}"; do
      stop_job "$PID" KILL
    done
    wait "${REPORT_PIDS[@]}" 2>/dev/null || true
  fi
  stop_job "${REPORT_UP_PID:-}" KILL
  [[ -n "${REPORT_UP_PID:-}" ]] && wait "$REPORT_UP_PID" 2>/dev/null || true
}

# Widths are locals in dot_report. Bash dynamic scope makes them visible here.
function print_report_heading() {
  [[ "${REPORT_HEADING:-}" == 1 ]] && return 0
  REPORT_HEADING=1
  # Two spaces stand in for the mark column so the labels line up with the fields.
  printf '%b  %-*s  %-*s  %-*s  %-*s  %-*s  %s%b\n' \
    "${BOLD}${YEL}${UL}" \
    "$W_NAME" "Host" \
    "$W_PLAT" "Platform" \
    "$W_ROLE" "Role" \
    "$W_REF" "Commit" \
    "$W_UP" "Uptime" \
    "Status" \
    "$NC"
}

function print_report_row() {
  local MARK="$1" COLOR="$2" NAME="$3" PLAT="$4" ROLE_NAME="$5"
  local REF="$6" UPTIME="$7" STATE="$8" UNDER_HASH="$9" UNDER_STATE="${10}"
  local NEEDLE
  print_report_heading
  printf '%b%s%b %-*s  %-*s  %-*s  ' \
    "$COLOR" "$MARK" "$NC" \
    "$W_NAME" "$NAME" \
    "$W_PLAT" "$PLAT" \
    "$W_ROLE" "$ROLE_NAME"
  if [[ "$UNDER_HASH" == 1 ]]; then
    NEEDLE="${REF##*@}"
    NEEDLE="${NEEDLE%\*}"
    print_marked_field "$REF" "$W_REF" "$NEEDLE"
  else
    printf '%-*s' "$W_REF" "$REF"
  fi
  printf '  %-*s  ' "$W_UP" "$UPTIME"
  if [[ "$UNDER_STATE" == 1 ]]; then
    printf '%b%s%b\n' "$UL" "$STATE" "$UL_OFF"
  else
    printf '%s\n' "$STATE"
  fi
}

# ANY_BAD, COMMIT_DIFFERS, COMPARE, and REF_COMMIT belong to dot_report.
function emit_host_output() {
  local HOST="$1" OUTPUT="$2"
  local PART LINE="" ERR="" RC=1
  local NAME PLAT ROLE_NAME BRANCH COMMIT UP UPTIME GIT REF STATE
  local MARK COLOR UNDER_HASH_FLAG=0 UNDER_STATE_FLAG=0

  while IFS= read -r PART || [[ -n "$PART" ]]; do
    if [[ "$PART" == __DOT_RC__* ]]; then
      RC="${PART#__DOT_RC__}"
    elif [[ -z "$LINE" && "$PART" == hostname=* ]]; then
      LINE="$PART"
    elif [[ -n "$PART" ]]; then
      ERR="${ERR:+$ERR }$PART"
    fi
  done <<< "$OUTPUT"

  if [[ "$RC" -eq 0 && -n "$LINE" ]]; then
    NAME=$(status_field "$LINE" hostname || true)
    PLAT=$(status_field "$LINE" platform || true)
    ROLE_NAME=$(status_field "$LINE" role || true)
    BRANCH=$(status_field "$LINE" branch || true)
    COMMIT=$(status_field "$LINE" commit || true)
    UP=$(status_field "$LINE" upgradeable || true)
    UPTIME=$(status_field "$LINE" uptime || true)
    UPTIME=$(uptime_label "$UPTIME")
    GIT=$(status_field "$LINE" git || true)
    NAME="${NAME:-$HOST}"
    PLAT="${PLAT:--}"
    ROLE_NAME="${ROLE_NAME:--}"
    if [[ -n "$BRANCH" && -n "$COMMIT" && "$BRANCH" != "-" && "$COMMIT" != "-" ]]; then
      REF="${BRANCH}@${COMMIT}"
      if [[ "$GIT" == "dirty" ]]; then
        REF="${REF}*"
      fi
    else
      REF="-"
    fi
    STATE=$(upgrade_label "$UP")
    if [[ "$COMPARE" == true ]] && ! commits_match "$REF_COMMIT" "$COMMIT"; then
      MARK=$'\u2716'
      COLOR="$RED"
      ANY_BAD=1
      COMMIT_DIFFERS=true
      UNDER_HASH_FLAG=1
    elif [[ "$UP" == "0" ]]; then
      MARK=$'\u2714'
      COLOR="$GRN"
    else
      MARK=$'\u25cf'
      COLOR="$YEL"
    fi
    if [[ "$UP" != "0" ]]; then
      UNDER_STATE_FLAG=1
    fi
  else
    ERR=$(trim_line "$ERR")
    ERR="${ERR:-status-short failed}"
    MARK=$'\u2716'
    COLOR="$RED"
    NAME="$HOST"
    PLAT="-"
    ROLE_NAME="-"
    REF="-"
    UPTIME="-"
    STATE="$ERR"
    ANY_BAD=1
  fi
  print_report_row "$MARK" "$COLOR" "$NAME" "$PLAT" "$ROLE_NAME" "$REF" "$UPTIME" "$STATE" "$UNDER_HASH_FLAG" "$UNDER_STATE_FLAG"
}

function emit_host_timeout() {
  local HOST="$1"
  ANY_BAD=1
  print_report_row $'\u2716' "$RED" "$HOST" "-" "-" "-" "-" "timed out after ${HOST_TIMEOUT}s" 0 0
}

function settle_upstream() {
  if [[ "$UPSTREAM" == "ok" ]]; then
    COMPARE=true
  elif [[ "$UPSTREAM" == "behind" ]]; then
    msg "!! Dotfile repo is NOT up to date on branch ${REF_BRANCH}. Commit comparison skipped. Use ${UL}${BLU}pull${UL_OFF}${YEL} to update."
  else
    msg "${RED}Could not check upstream. Commit comparison skipped."
  fi
  UP_SETTLED=true
}

# SSH config aliases whose block sets DOTFILE_REPORT=true. One name per line.
# Includes named in ~/.ssh/config are read. The first Host pattern is the name used to connect.
function report_hosts() {
  local SSH_DIR CONFIG INCLUDE_LINE PATHS INC EXPANDED
  SSH_DIR="$HOME/.ssh"
  CONFIG="$SSH_DIR/config"
  if [[ ! -r "$CONFIG" ]]; then
    echo "No $CONFIG" >&2
    return 1
  fi

  {
    cat "$CONFIG"
    while IFS= read -r INCLUDE_LINE; do
      # Remainder of the Include line may be several paths.
      # shellcheck disable=SC2086
      read -r _ PATHS <<< "$INCLUDE_LINE"
      # shellcheck disable=SC2086
      for INC in $PATHS; do
        if [[ "$INC" == "~"* ]]; then
          INC="${HOME}${INC:1}"
        fi
        if [[ "$INC" != /* ]]; then
          INC="$SSH_DIR/$INC"
        fi
        # shellcheck disable=SC2086
        for EXPANDED in $INC; do
          [[ -f "$EXPANDED" ]] && cat "$EXPANDED"
        done
      done
    done < <(grep -iE '^[[:space:]]*Include[[:space:]]+' "$CONFIG" || true)
  } | awk '
    BEGIN { IGNORECASE=1 }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    /^[[:space:]]*Host[[:space:]]/ {
      if (flag && length(first)) print first
      n = split($0, a, /[[:space:]]+/)
      first = ""
      for (i=1; i<=n; i++) {
        if (a[i] ~ /^[Hh][Oo][Ss][Tt]$/) continue
        if (a[i] != "" && a[i] !~ /^!/) { first = a[i]; break }
      }
      flag = 0
      next
    }
    /^[[:space:]]*SetEnv[[:space:]]/ {
      line = $0
      gsub(/[[:space:]]*=[[:space:]]*/, "=", line)
      if (line ~ /DOTFILE_REPORT=true/) flag = 1
    }
    END {
      if (flag && length(first)) print first
    }
  ' | sort -u
}

# SSH status-short for each report host, in parallel, and compare commits to this repo.
# Output stays in pipe buffers. A finished host is printed once the upstream check has settled.
# A hung host is killed so it cannot hold the others.
function dot_report() {
  local LINE HOST I NOW PENDING fd
  local REF_COMMIT REF_BRANCH FETCH_FD
  local HOST_TIMEOUT=20 UP_TIMEOUT=8 START
  local -a HOSTS SSH_OPTS OUT_FDS READY PRINTED OUTPUTS

  ANY_BAD=0
  COMMIT_DIFFERS=false
  COMPARE=false
  UP_SETTLED=false
  UPSTREAM=""
  REPORT_CLEANED=0
  REPORT_HEADING=0
  REPORT_PIDS=()
  REPORT_UP_PID=""

  local HOST_LIST
  if ! HOST_LIST=$(report_hosts); then
    msg "${RED}No SSH config to read for report hosts."
    exit 1
  fi
  if [[ -z "$HOST_LIST" ]]; then
    msg "${RED}No SSH hosts have SetEnv DOTFILE_REPORT=true."
    exit 1
  fi
  while IFS= read -r LINE || [[ -n "$LINE" ]]; do
    LINE=$(trim_line "$LINE")
    [[ -z "$LINE" ]] && continue
    HOSTS+=("$LINE")
  done <<< "$HOST_LIST"

  REF_BRANCH=$(git -C "$DOTREPO" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "-")
  REF_COMMIT=$(git -C "$DOTREPO" rev-parse --short HEAD 2>/dev/null || echo "-")
  msg "${BLU}Checking ${#HOSTS[@]} host(s) against commit ${REF_COMMIT}"

  # Printed name is the host-reported hostname, not the SSH alias, and it is not
  # known until that host returns. A fixed width keeps columns aligned as rows arrive.
  W_NAME=28
  W_PLAT=8
  W_ROLE=16
  W_REF=24
  W_UP=10

  trap 'report_cleanup; exit 130' INT TERM
  trap 'report_cleanup' EXIT

  START=$SECONDS
  exec {FETCH_FD}< <(upstream_status "$REF_BRANCH")
  REPORT_UP_PID=$!

  # ConnectTimeout covers the handshake only. ClearAllForwardings skips tunnels in ssh config
  # (those DNS lookups are not covered by ConnectTimeout). ServerAlive bounds a dead session.
  # -a overrides ForwardAgent. status-short must not receive the agent.
  SSH_OPTS=(
    -n -a
    -o ForwardAgent=no
    -o BatchMode=yes
    -o ConnectTimeout=8
    -o ConnectionAttempts=1
    -o ClearAllForwardings=yes
    -o ServerAliveInterval=5
    -o ServerAliveCountMax=2
  )

  for I in "${!HOSTS[@]}"; do
    HOST="${HOSTS[$I]}"
    READY[I]=0
    PRINTED[I]=0
    exec {fd}< <(
      ssh "${SSH_OPTS[@]}" "$HOST" 'bash "$HOME/dotfiles/dot.sh" status-short' 2>&1
      printf '\n__DOT_RC__%s\n' $?
    )
    OUT_FDS[I]=$fd
    REPORT_PIDS[I]=$!
  done

  while true; do
    NOW=$SECONDS
    if [[ "$UP_SETTLED" == false ]]; then
      if ! kill -0 "$REPORT_UP_PID" 2>/dev/null; then
        wait "$REPORT_UP_PID" 2>/dev/null || true
        UPSTREAM=$(drain_fd "$FETCH_FD")
        exec {FETCH_FD}<&-
        UPSTREAM=$(trim_line "$UPSTREAM")
        [[ -z "$UPSTREAM" ]] && UPSTREAM=error
        settle_upstream
      elif (( NOW - START >= UP_TIMEOUT )); then
        stop_job "$REPORT_UP_PID" KILL
        wait "$REPORT_UP_PID" 2>/dev/null || true
        exec {FETCH_FD}<&-
        UPSTREAM=error
        settle_upstream
      fi
    fi

    PENDING=0
    for I in "${!HOSTS[@]}"; do
      [[ "${PRINTED[$I]}" == 1 ]] && continue
      fd="${OUT_FDS[$I]}"
      if [[ "${READY[$I]}" != 1 ]]; then
        if ! kill -0 "${REPORT_PIDS[$I]}" 2>/dev/null; then
          wait "${REPORT_PIDS[$I]}" 2>/dev/null || true
          OUTPUTS[I]=$(drain_fd "$fd")
          exec {fd}<&-
          READY[$I]=1
        elif (( NOW - START >= HOST_TIMEOUT )); then
          stop_job "${REPORT_PIDS[$I]}" KILL
          wait "${REPORT_PIDS[$I]}" 2>/dev/null || true
          exec {fd}<&-
          emit_host_timeout "${HOSTS[$I]}"
          PRINTED[$I]=1
          continue
        else
          PENDING=1
          continue
        fi
      fi
      if [[ "$UP_SETTLED" == true ]]; then
        emit_host_output "${HOSTS[$I]}" "${OUTPUTS[$I]}"
        PRINTED[$I]=1
      else
        PENDING=1
      fi
    done

    [[ $PENDING -eq 0 && "$UP_SETTLED" == true ]] && break
    sleep 0.2
  done

  if [[ "$COMMIT_DIFFERS" == true ]]; then
    echo
    msg "Last 5 commits"
    git -C "$DOTREPO" log --graph --abbrev-commit -5 \
      --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(%cr) %C(bold blue)<%an>%Creset'
    echo
  fi

  exit "$ANY_BAD"
}
