#!/usr/bin/env bats
# cw.bats — Test suite for the cw CLI tool

CW="$BATS_TEST_DIRNAME/cw"

setup() {
  # ── Temp git repo on branch 'dev' ──────────────────────────────────────────
  export REPO
  REPO=$(mktemp -d)
  # Resolve any symlinks so pwd inside subprocesses matches
  cd "$REPO" && REPO=$(pwd -P)
  git -C "$REPO" init -b dev 2>/dev/null \
    || { git -C "$REPO" init && git -C "$REPO" checkout -b dev 2>/dev/null; }
  git -C "$REPO" config user.email "test@test.com"
  git -C "$REPO" config user.name "Test"
  touch "$REPO/README.md"
  git -C "$REPO" add .
  git -C "$REPO" commit -m "init"

  # ── Fake claude binary ──────────────────────────────────────────────────────
  export FAKE_BIN
  FAKE_BIN=$(mktemp -d)
  export CLAUDE_LOG
  CLAUDE_LOG="$REPO/.claude_test.log"

  # The fake writes CWD and args to CLAUDE_LOG; CLAUDE_LOG is inherited via env
  cat > "$FAKE_BIN/claude" << 'FAKECLAUDE'
#!/bin/sh
echo "CLAUDE_CWD=$(pwd)" >> "$CLAUDE_LOG"
echo "CLAUDE_ARGS=$*"    >> "$CLAUDE_LOG"
FAKECLAUDE
  chmod +x "$FAKE_BIN/claude"

  # Prepend FAKE_BIN so our claude wins even after cw rebuilds PATH.
  # cw does: export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
  # Real claude lives in ~/.local/bin (not in those hardcoded dirs), so
  # FAKE_BIN ends up before ~/.local/bin in the final PATH.
  export PATH="$FAKE_BIN:$PATH"

  # Default: run all tests from inside the repo
  cd "$REPO"
}

teardown() {
  rm -rf "$REPO" "$FAKE_BIN"
}

# ── Helpers ────────────────────────────────────────────────────────────────────
_claude_was_called() {
  [ -f "$CLAUDE_LOG" ]
}

_claude_called_in() {
  grep -qF "CLAUDE_CWD=$1" "$CLAUDE_LOG"
}

_claude_args_contain() {
  grep -qF -- "$1" "$CLAUDE_LOG"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 1. Not in git repo
# ═══════════════════════════════════════════════════════════════════════════════

@test "not in git repo: falls through to exec claude" {
  local notr
  notr=$(mktemp -d)
  cd "$notr"
  run "$CW"
  rm -rf "$notr"
  _claude_was_called
}

@test "not in git repo: passes args to claude" {
  local notr
  notr=$(mktemp -d)
  cd "$notr"
  run "$CW" --some-arg foo
  rm -rf "$notr"
  _claude_args_contain "--some-arg"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 2. cw list / cw ls
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw list: shows git worktree list" {
  run "$CW" list
  [ "$status" -eq 0 ]
  [[ "$output" == *"$REPO"* ]]
}

@test "cw ls: alias for list" {
  run "$CW" ls
  [ "$status" -eq 0 ]
  [[ "$output" == *"$REPO"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 3. cw .
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw .: launches claude in git root" {
  run "$CW" .
  _claude_called_in "$REPO"
}

@test "cw .: forwards extra args to claude" {
  run "$CW" . --resume
  _claude_args_contain "--resume"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 4. cw --help / -h
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw --help: exits 0" {
  run "$CW" --help
  [ "$status" -eq 0 ]
}

@test "cw --help: shows usage text" {
  run "$CW" --help
  [[ "$output" == *"USAGE"* ]]
}

@test "cw -h: exits 0" {
  run "$CW" -h
  [ "$status" -eq 0 ]
}

@test "cw -h: shows usage text" {
  run "$CW" -h
  [[ "$output" == *"cw"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 5. cw new — happy path
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new: creates worktree directory" {
  run "$CW" new myfeature
  [ -d "$REPO/.claude/worktrees/myfeature" ]
}

@test "cw new: creates branch claude/myfeature" {
  run "$CW" new myfeature
  git -C "$REPO" show-ref --verify --quiet "refs/heads/claude/myfeature"
}

@test "cw new: registers worktree with git" {
  run "$CW" new myfeature
  git -C "$REPO" worktree list | grep -q "claude/myfeature"
}

@test "cw new: launches claude in the new worktree dir" {
  run "$CW" new myfeature
  _claude_called_in "$REPO/.claude/worktrees/myfeature"
}

@test "cw new: prints creating message" {
  run "$CW" new myfeature
  [[ "$output" == *"Creating worktree"* ]]
}

@test "cw new: prints launching message" {
  run "$CW" new myfeature
  [[ "$output" == *"Launching Claude"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 6. .git/info/exclude
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new: writes .claude/ to .git/info/exclude" {
  run "$CW" new myfeature
  grep -qxF '.claude/' "$REPO/.git/info/exclude"
}

@test "cw new: .git/info/exclude entry is idempotent (no duplicate lines)" {
  run "$CW" new myfeature
  # Tear down first worktree so we can create a second one cleanly
  git -C "$REPO" worktree remove "$REPO/.claude/worktrees/myfeature" --force
  git -C "$REPO" branch -D "claude/myfeature"
  run "$CW" new myfeature2
  count=$(grep -cxF '.claude/' "$REPO/.git/info/exclude")
  [ "$count" -eq 1 ]
}

@test "cw new: creates .git/info/ directory if missing" {
  rm -rf "$REPO/.git/info"
  run "$CW" new myfeature
  [ -d "$REPO/.git/info" ]
  grep -qxF '.claude/' "$REPO/.git/info/exclude"
}

@test "cw new: preserves existing lines in .git/info/exclude" {
  mkdir -p "$REPO/.git/info"
  echo "existing-line" > "$REPO/.git/info/exclude"
  run "$CW" new myfeature
  grep -qF "existing-line" "$REPO/.git/info/exclude"
  grep -qxF '.claude/' "$REPO/.git/info/exclude"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 7. cw new — worktree directory already exists
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new: reopens existing worktree without error" {
  run "$CW" new myfeature
  rm -f "$CLAUDE_LOG"
  run "$CW" new myfeature
  [ "$status" -eq 0 ]
}

@test "cw new: prints 'already exists' when reopening" {
  run "$CW" new myfeature
  rm -f "$CLAUDE_LOG"
  run "$CW" new myfeature
  [[ "$output" == *"already exists"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 8. cw new — branch exists but directory does not
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new: reuses existing branch successfully" {
  git -C "$REPO" branch "claude/myfeature"
  run "$CW" new myfeature
  [ "$status" -eq 0 ]
  _claude_called_in "$REPO/.claude/worktrees/myfeature"
}

@test "cw new: prints branch-reuse message" {
  git -C "$REPO" branch "claude/myfeature"
  run "$CW" new myfeature
  [[ "$output" == *"already exists"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 9. cw new — extra args forwarded to claude
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new: extra args are forwarded to claude" {
  run "$CW" new myfeature --resume --debug
  _claude_args_contain "--resume"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 10. _copy_env_files (exercised via cw new)
# ═══════════════════════════════════════════════════════════════════════════════

@test "_copy_env_files: copies .env file into worktree" {
  echo "SECRET=abc" > "$REPO/.env"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.env" ]
}

@test "_copy_env_files: copies .env.local file into worktree" {
  echo "LOCAL=1" > "$REPO/.env.local"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.env.local" ]
}

@test "_copy_env_files: reports correct count for multiple files" {
  echo "A=1" > "$REPO/.env"
  echo "B=2" > "$REPO/.env.local"
  run "$CW" new myfeature
  [[ "$output" == *"Copied 2 .env file(s)"* ]]
}

@test "_copy_env_files: skips files inside node_modules/" {
  mkdir -p "$REPO/node_modules/pkg"
  echo "NM=1" > "$REPO/node_modules/pkg/.env"
  run "$CW" new myfeature
  [ ! -f "$REPO/.claude/worktrees/myfeature/node_modules/pkg/.env" ]
}

@test "_copy_env_files: skips files inside .git/" {
  echo "GIT=1" > "$REPO/.git/.env"
  run "$CW" new myfeature
  [ ! -f "$REPO/.claude/worktrees/myfeature/.git/.env" ]
}

@test "_copy_env_files: skips files inside the worktrees dir itself" {
  # Create first worktree, put an .env there, then create second — should not cross-copy
  run "$CW" new first
  echo "WT=1" > "$REPO/.claude/worktrees/first/.env"
  run "$CW" new second
  [ ! -f "$REPO/.claude/worktrees/second/.claude/worktrees/first/.env" ]
}

@test "_copy_env_files: preserves nested subdirectory structure" {
  mkdir -p "$REPO/apps/web"
  echo "WEB=1" > "$REPO/apps/web/.env"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/apps/web/.env" ]
}

@test "_copy_env_files: always prints a count line" {
  run "$CW" new myfeature
  [[ "$output" == *"Copied"*".env file(s)"* ]]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 11. _copy_claude_config (exercised via cw new)
# ═══════════════════════════════════════════════════════════════════════════════

@test "_copy_claude_config: copies settings.local.json" {
  mkdir -p "$REPO/.claude"
  echo '{}' > "$REPO/.claude/settings.local.json"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.claude/settings.local.json" ]
}

@test "_copy_claude_config: copies hooks directory" {
  mkdir -p "$REPO/.claude/hooks"
  touch "$REPO/.claude/hooks/pre-commit"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.claude/hooks/pre-commit" ]
}

@test "_copy_claude_config: copies commands directory" {
  mkdir -p "$REPO/.claude/commands"
  touch "$REPO/.claude/commands/deploy.sh"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.claude/commands/deploy.sh" ]
}

@test "_copy_claude_config: copies skills directory" {
  mkdir -p "$REPO/.claude/skills"
  touch "$REPO/.claude/skills/test.md"
  run "$CW" new myfeature
  [ -f "$REPO/.claude/worktrees/myfeature/.claude/skills/test.md" ]
}

@test "_copy_claude_config: succeeds gracefully when .claude/ items are missing" {
  # No .claude dir exists at all — should not error
  run "$CW" new myfeature
  [ "$status" -eq 0 ]
}

@test "_copy_claude_config: creates .claude/ directory in destination" {
  run "$CW" new myfeature
  [ -d "$REPO/.claude/worktrees/myfeature/.claude" ]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 12. cw rm / cw remove
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw rm: removes the worktree directory" {
  run "$CW" new myfeature
  run "$CW" rm myfeature
  [ ! -d "$REPO/.claude/worktrees/myfeature" ]
}

@test "cw rm: deletes the branch" {
  run "$CW" new myfeature
  run "$CW" rm myfeature
  ! git -C "$REPO" show-ref --verify --quiet "refs/heads/claude/myfeature"
}

@test "cw rm: prints 'Removed worktree' message" {
  run "$CW" new myfeature
  run "$CW" rm myfeature
  [[ "$output" == *"Removed worktree"* ]]
}

@test "cw remove: alias works identically to rm" {
  run "$CW" new myfeature
  run "$CW" remove myfeature
  [ ! -d "$REPO/.claude/worktrees/myfeature" ]
}

@test "cw rm: tolerates branch with unmerged commits (exits 0)" {
  run "$CW" new myfeature
  # Add an unmerged commit — 'git branch -d' would fail, but cw uses '|| true'
  git -C "$REPO/.claude/worktrees/myfeature" config user.email "test@test.com"
  git -C "$REPO/.claude/worktrees/myfeature" config user.name "Test"
  touch "$REPO/.claude/worktrees/myfeature/extra.txt"
  git -C "$REPO/.claude/worktrees/myfeature" add extra.txt
  git -C "$REPO/.claude/worktrees/myfeature" commit -m "unmerged work"
  run "$CW" rm myfeature
  [ "$status" -eq 0 ]
}

# ═══════════════════════════════════════════════════════════════════════════════
# 13. cw <existing-name>
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw <name>: launches claude in the worktree directory" {
  run "$CW" new myfeature
  rm -f "$CLAUDE_LOG"
  run "$CW" myfeature
  _claude_called_in "$REPO/.claude/worktrees/myfeature"
}

@test "cw <name>: forwards extra args to claude" {
  run "$CW" new myfeature
  rm -f "$CLAUDE_LOG"
  run "$CW" myfeature --continue
  _claude_args_contain "--continue"
}

# ═══════════════════════════════════════════════════════════════════════════════
# 14. cw <unknown-name>
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw <unknown>: exits with status 1" {
  run "$CW" doesnotexist
  [ "$status" -eq 1 ]
}

@test "cw <unknown>: error message mentions the unknown name" {
  run "$CW" doesnotexist
  [[ "$output" == *"doesnotexist"* ]]
}

@test "cw <unknown>: does NOT launch claude" {
  run "$CW" doesnotexist
  ! _claude_was_called
}

# ═══════════════════════════════════════════════════════════════════════════════
# 15. Missing required arguments
# ═══════════════════════════════════════════════════════════════════════════════

@test "cw new without name: exits non-zero" {
  run "$CW" new
  [ "$status" -ne 0 ]
}

@test "cw rm without name: exits non-zero" {
  run "$CW" rm
  [ "$status" -ne 0 ]
}
