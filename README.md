# PlanB

Personal data export & knowledge-base tooling. Each module exports one platform's data (notes, follows, etc.) from the user's own logged-in session into structured files that can be folded into an Obsidian vault or fed to downstream LLM pipelines.

## Modules

| Module | Platform | Status |
|---|---|---|
| [`xhs-export/`](xhs-export/) | 小红书 Xiaohongshu | favorites list + detail enrichment working; followings via HAR extract working |

## Shared architecture

All modules follow the same pattern: **drive the user's real logged-in Chrome over CDP** rather than reversing the target site's signature algorithms or copying cookies server-side.

```
┌──────────────────────┐        SSH reverse tunnel         ┌────────────────────┐
│  local Chrome        │ ──── localhost:9222 (CDP) ───────▶│  remote server     │
│  (logged in)         │                                   │  module entry .sh  │
└──────────────────────┘                                   │  ├─ playwright-cli │
                                                           │  └─ uv run python  │
                                                           │     module/py/*.py │
                                                           └────────────────────┘
```

Why this shape:

- **Real session, real IP** — lowest risk vs. IDC-IP + copied cookies.
- **No signature reversing** — the page's own JS signs every request.
- **Shell-first** — each module is a thin `.sh` driver that issues `playwright-cli` commands; Python is reserved for stdin-in / stdout-out data projections.

## Dependencies (shared across all modules)

| Dependency | Purpose | Install |
|---|---|---|
| [`playwright-cli`](https://www.npmjs.com/package/@playwright/cli) | Drives Chrome over CDP from shell | `npm install -g @playwright/cli@latest` |
| [`microsoft/playwright-cli` skill](https://skills.sh/microsoft/playwright-cli/playwright-cli) | Teaches Claude Code (& other agents) how to use the CLI | `npx skills add microsoft/playwright-cli@playwright-cli -g -y` |
| [`uv`](https://docs.astral.sh/uv/) | Python env/runner for the `py/` helpers | `curl -LsSf https://astral.sh/uv/install.sh \| sh` |
| `bash`, `curl`, `awk` | Standard Unix | — |

The Python helpers use the standard library only, so `pyproject.toml` declares **no** external dependencies — `uv` is used purely for a stable, project-local Python environment.

### Install (fresh server)

```bash
# 1. playwright-cli binary (invoked by every module's .sh)
npm install -g @playwright/cli@latest
playwright-cli --version   # sanity check

# 2. playwright-cli skill (so Claude Code knows the command set)
npx skills add microsoft/playwright-cli@playwright-cli -g -y

# 3. uv (project env manager)
curl -LsSf https://astral.sh/uv/install.sh | sh

# 4. From the repo root, materialise the project venv (optional — `uv run`
#    does it on first use, but running it up-front surfaces any issues)
uv sync
```

### Prerequisite on the local side

The local Chrome must be launched with `--remote-debugging-port=9222` and left logged into the target site. Forward that port to the server:

```bash
# on the local machine
ssh -R 9222:localhost:9222 <server>
```

On the server you should then be able to reach the browser:

```bash
curl -fsS http://localhost:9222/json/version  # returns a Chrome version JSON blob
```

## Layout

```
PlanB/
├── pyproject.toml                 # uv project (stdlib only)
├── uv.lock                        # pinned (committed for reproducibility)
├── .venv/                         # gitignored
├── README.md                      # this file
├── .gitignore
└── xhs-export/                    # xhs module (entry script + assets + data)
    ├── xhs-favorites.sh           #   favorites entry point
    ├── xhs-followings.sh          #   followings entry point (HAR extract)
    ├── py/                        #   stdin/stdout data projections
    │   ├── state_progress.py
    │   ├── dump_list.py
    │   ├── list_todo.py
    │   ├── slim_note.py
    │   └── extract_har_followings.py
    ├── favorites-list.jsonl       #   data (gitignored)
    ├── favorites-enriched.jsonl   #   data (gitignored)
    ├── favorites-digest.md        #   data (gitignored)
    ├── followings.jsonl           #   data (gitignored)
    └── xhs-data-export-task.md    #   original task brief
```

Each module owns its own entry script at `<module>/<platform>-<task>.sh`. Entry scripts `realpath` themselves and `cd` to the repo root at startup, so relative paths and the `uv` project env resolve consistently no matter where you invoke them from.

## Per-module usage

Run from the repo root:

```bash
cd /root/workspace/PlanB
./xhs-export/xhs-favorites.sh harvest        # scroll favorites tab, save full list
./xhs-export/xhs-favorites.sh enrich 30      # enrich 30 un-enriched notes
./xhs-export/xhs-favorites.sh                # print usage

# Following list (requires a mobile HAR capture — see script usage)
./xhs-export/xhs-followings.sh extract capture.har   # parse HAR → followings.jsonl
./xhs-export/xhs-followings.sh                        # print capture instructions
```

## Risk / safety notes

- The driven browser is the user's own; requests carry the real session + real IP, identical to normal browsing.
- Every module uses randomized 1.2–2.4 s delays between page actions. Do **not** remove these.
- **Any HTTP 461/471 from a target site is a risk-control signal** — stop the script immediately, investigate, and do not blindly retry.
- Private data (exported JSONL, digest Markdown) is gitignored. Do not commit it.
