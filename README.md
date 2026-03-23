# cw — Claude Code + Git Worktree launcher

`cw` is a small Zsh utility that pairs [Claude Code](https://claude.ai/code) with Git worktrees so you can run multiple Claude sessions in parallel — each in its own isolated branch — without them stepping on each other.

```
your-repo/
└── .claude/worktrees/
    ├── feature-a/    ← Claude session A (branch: claude/feature-a)
    └── bugfix-b/     ← Claude session B (branch: claude/bugfix-b)
```

Each worktree gets your `.env*` files and `.claude/` settings copied in automatically, so Claude starts with the right context everywhere.

## Requirements

- **zsh** (the script shebang is `#!/usr/bin/env zsh`)
- **git** ≥ 2.5 (worktree support)
- **Claude Code CLI** — install via npm:
  ```bash
  npm install -g @anthropic-ai/claude-code
  ```

## Installation

**Option 1 — one-liner (recommended):**
```bash
git clone https://github.com/tilmanbeyer/cw.git
cd cw
bash install.sh          # installs to ~/.local/bin by default
```

Custom destination:
```bash
bash install.sh /usr/local/bin
```

Make sure the destination is in your `PATH`. For `~/.local/bin` add to your `~/.zshrc`:
```zsh
export PATH="$HOME/.local/bin:$PATH"
```

**Option 2 — manual:**
```bash
cp cw ~/.local/bin/cw
chmod +x ~/.local/bin/cw
```

## Usage

```
cw                        Interactive menu — pick main branch or a worktree
cw .                      Launch Claude in the main project directory
cw new <name>             Create worktree at .claude/worktrees/<name>,
                          branch claude/<name>, then launch Claude
cw <name>                 Launch Claude in an existing worktree
cw list / cw ls           Show all worktrees (git worktree list)
cw rm <name>              Remove worktree and delete its branch
cw --help / -h            Show this help
```

All commands that launch Claude forward any extra arguments:
```bash
cw . --resume
cw new my-feature --continue
```

### Interactive menu

Running `cw` with no arguments shows a numbered menu:

```
  Claude Code Launcher
  ─────────────────────────
  1) Start normally (main branch)
  2) Create new worktree
  3) Open worktree: my-feature (claude/my-feature)
  q) Quit

  Choice:
```

## How worktrees work

`cw new <name>` does the following:

1. Creates `.claude/worktrees/<name>` as a Git worktree linked to a new branch `claude/<name>` (based off your current branch).
2. Adds `.claude/` to `.git/info/exclude` so worktree config never appears in `git status`.
3. Copies `.claude/settings.local.json`, `hooks/`, `commands/`, and `skills/` into the new worktree.
4. Copies all `.env*` files from the repo root (preserving directory structure), skipping `.git/`, `node_modules/`, and other worktrees.
5. Launches `claude` inside the new worktree.

`cw rm <name>` removes the worktree directory and deletes the branch. Unmerged commits are silently tolerated.

## Running tests

Tests use [bats-core](https://github.com/bats-core/bats-core):

```bash
brew install bats-core   # macOS
./cw-test                # run all 39 tests
```

`cw-test` auto-installs `bats-core` via Homebrew if it is not found.

## License

MIT
