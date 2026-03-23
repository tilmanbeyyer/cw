#!/usr/bin/env zsh
# cw - Claude Code + Git Worktree launcher
# Usage: cw [. | new <name> | <name> | list | rm <name>]

set -euo pipefail
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

WORKTREES_SUBDIR=".claude/worktrees"

# Find git root from current directory
GIT_ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || {
  echo "Not a git repository. Starting Claude normally..."
  exec claude "$@"
}

WORKTREES_DIR="$GIT_ROOT/$WORKTREES_SUBDIR"

_list_worktrees() {
  git -C "$GIT_ROOT" worktree list
}

_start_claude_in() {
  local dir="$1"
  shift
  (cd "$dir" && exec claude "$@")
}

_copy_claude_config() {
  local dest="$1"
  mkdir -p "$dest/.claude"
  # Copy config, hooks, commands, skills — but not worktrees (avoid recursion)
  for item in settings.local.json hooks commands skills; do
    local src="$GIT_ROOT/.claude/$item"
    if [ -e "$src" ]; then cp -r "$src" "$dest/.claude/$item"; fi
  done
}

_copy_env_files() {
  local dest="$1"
  local count=0
  # Find all .env* files under GIT_ROOT, skipping .git/, node_modules/, and the worktrees dir
  while IFS= read -r -d '' file; do
    local rel="${file#$GIT_ROOT/}"
    local target_dir
    target_dir=$(dirname "$dest/$rel")
    mkdir -p "$target_dir"
    cp "$file" "$dest/$rel"
    echo "  .env: $rel"
    count=$(( count + 1 ))
  done < <(find "$GIT_ROOT" -name ".env*" \
    -not -path "*/.git/*" \
    -not -path "*/node_modules/*" \
    -not -path "$WORKTREES_DIR/*" \
    -print0)
  echo "  Copied $count .env file(s)"
}

_new_worktree() {
  local name="${1:?Usage: cw new <name>}"
  local branch="claude/$name"
  local dest="$WORKTREES_DIR/$name"

  if [ -d "$dest" ]; then
    echo "Worktree '$name' already exists. Opening it..."
    _start_claude_in "$dest" "${@:2}"
    return
  fi

  echo "Creating worktree '$name' on branch '$branch'..."
  mkdir -p "$WORKTREES_DIR"
  # Base new worktrees off the current branch of the main worktree
  local default_branch
  default_branch=$(git -C "$GIT_ROOT" branch --show-current 2>/dev/null)
  [[ -z "$default_branch" ]] && default_branch="main"
  git -C "$GIT_ROOT" fetch origin "$default_branch" --quiet 2>/dev/null || true
  if git -C "$GIT_ROOT" show-ref --verify --quiet "refs/heads/$branch"; then
    echo "Branch '$branch' already exists, reusing it..."
    git -C "$GIT_ROOT" worktree add "$dest" "$branch"
  else
    git -C "$GIT_ROOT" worktree add "$dest" -b "$branch" "origin/$default_branch"
  fi

  # Exclude .claude/ from git tracking in all worktrees (written once to the shared exclude file)
  local exclude_file="$GIT_ROOT/.git/info/exclude"
  mkdir -p "$GIT_ROOT/.git/info"
  if ! grep -qxF '.claude/' "$exclude_file" 2>/dev/null; then
    echo ".claude/" >> "$exclude_file"
  fi

  _copy_claude_config "$dest"
  _copy_env_files "$dest"
  echo "Launching Claude in worktree: $name"
  _start_claude_in "$dest" "${@:2}"
}

_remove_worktree() {
  local name="${1:?Usage: cw rm <name>}"
  local dest="$WORKTREES_DIR/$name"
  local branch="claude/$name"

  git -C "$GIT_ROOT" worktree remove "$dest" --force
  git -C "$GIT_ROOT" branch -d "$branch" 2>/dev/null || true
  echo "Removed worktree '$name'"
}

_interactive_menu() {
  # Collect worktree names and branches via --porcelain (no external tools needed)
  local worktree_names=() worktree_branches=()
  local cur_path='' cur_branch='' in_wanted=0

  while IFS= read -r line; do
    if [[ "$line" == "worktree "* ]]; then
      cur_path=${line#worktree }
      if [[ "$cur_path" != "$GIT_ROOT" && "$cur_path" == "$WORKTREES_DIR"* ]]; then
        in_wanted=1
      else
        in_wanted=0
      fi
    elif [[ $in_wanted == 1 && "$line" == "branch "* ]]; then
      cur_branch=${line#branch refs/heads/}
      worktree_names+=("${cur_path##*/}")
      worktree_branches+=("$cur_branch")
    fi
  done < <(git -C "$GIT_ROOT" worktree list --porcelain)

  echo ""
  echo "  Claude Code Launcher"
  echo "  ─────────────────────────"
  echo "  1) Start normally (main branch)"
  echo "  2) Create new worktree"

  local num_wt=${#worktree_names[@]}
  # Zsh arrays are 1-indexed, bash arrays are 0-indexed
  local array_base=0
  [[ -n "${ZSH_VERSION:-}" ]] && array_base=1
  local i=3
  while [[ $i -le $((num_wt + 2)) ]]; do
    local idx=$((i - 3 + array_base))
    echo "  $i) Open worktree: ${worktree_names[$idx]} (${worktree_branches[$idx]})"
    ((i++))
  done
  echo "  q) Quit"
  echo ""
  printf "  Choice: "
  read -r choice

  if [[ "$choice" == "1" ]]; then
    _start_claude_in "$GIT_ROOT"
  elif [[ "$choice" == "2" ]]; then
    printf "  Worktree name (will create branch claude/<name>): "
    read -r new_name
    [[ -n "$new_name" ]] && _new_worktree "$new_name"
  elif [[ "$choice" == "q" || "$choice" == "Q" ]]; then
    exit 0
  elif [[ "$choice" =~ ^[0-9]+$ ]]; then
    if [[ "$choice" -ge 3 && "$choice" -le $((num_wt + 2)) ]]; then
      local idx=$((choice - 3 + array_base))
      _start_claude_in "$WORKTREES_DIR/${worktree_names[$idx]}"
    fi
  fi
}

_help() {
  echo ""
  echo "  cw — Claude Code + Git Worktree launcher"
  echo ""
  echo "  USAGE"
  echo "    cw                  Interactive menu"
  echo "    cw .                Start Claude in the main project directory"
  echo "    cw new <name>       Create worktree at .claude/worktrees/<name>,"
  echo "                        branch claude/<name>, then launch Claude"
  echo "    cw <name>           Launch Claude in an existing worktree"
  echo "    cw list             Show all worktrees (git worktree list)"
  echo "    cw rm <name>        Remove worktree and delete its branch"
  echo "    cw --help           Show this help"
  echo ""
  echo "  WORKTREE LOCATION"
  echo "    $WORKTREES_DIR/<name>"
  echo ""
}

# --- Main dispatch ---
case "${1:-}" in
  ""|"--menu")       _interactive_menu ;;
  "--help"|"-h")     _help ;;
  ".")               _start_claude_in "$GIT_ROOT" "${@:2}" ;;
  "list"|"ls")       _list_worktrees ;;
  "new")             _new_worktree "${@:2}" ;;
  "rm"|"remove")     _remove_worktree "${@:2}" ;;
  *)
    if [ -d "$WORKTREES_DIR/$1" ]; then
      _start_claude_in "$WORKTREES_DIR/$1" "${@:2}"
    else
      echo "Unknown worktree '$1'. Use 'cw list' to see existing, 'cw new $1' to create."
      exit 1
    fi
    ;;
esac
