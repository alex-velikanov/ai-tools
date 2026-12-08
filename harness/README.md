# harness

One command to put the dev harness (hooks, secret/code scanning, evals, MCP config, a Docker runtime,
Dependabot, an agent context file) onto a new or existing project.

```bash
harness-init ~/Documents/DEV/shop --php=backend --web=frontend --db postgres
harness-init . --go                                  # current dir, Go at the root
harness-init ~/Documents/DEV/shop --php=backend --php-version 8.2 --node-version 20 --web=ui --db mysql:8.4 --install
```

Stacks take an optional subdirectory (`--php=backend`); no value means the project root.

## Where things run

| Runs in Docker Compose (per project, versions pinned) | Runs on the host (the same for every project) |
|---|---|
| PHP, Composer, PHPUnit, PHPStan, Xdebug, **the Xdebug MCP** (`app` service) | gitleaks, Semgrep, lefthook (they read source text, not your runtime) |
| Node and the dev server (`web` service) | `opencode`, `dsh`, `gh`, `sentry-cli` |
| The database: `--db postgres[:tag]` or `mysql[:tag]` (`db` service) | Go (`go.mod` can pin a `toolchain`, so Go needs no container) |
| | Playwright (`e2e/`) and the visual tool (`vr/`): they drive a browser against a URL, so they need a host Node, but any recent LTS, not your project's version |

There is deliberately no "run PHP on the host" mode. Two projects can use different PHP, Node and database versions at the same time
without touching your machine's tooling, and the Xdebug build and the MCP live in the project's own image.

### The containers run as you

`app` and `web` are started with `user: "${HOST_UID:-1000}:${HOST_GID:-1000}"`, and the PHP image bakes no user of its own. Everything
the containers write into the bind mount — `composer.lock`, `vendor/`, `node_modules/`, `dist/` — is therefore owned by you: you can edit
it on the host, and the test teardown can delete it. (Before this, the PHP container ran as a hardcoded `uid 1000`, so a developer whose
user was uid 1001 got `./composer.json is not writable` on every install; and `web` ran as root, leaving root-owned `node_modules/`.)

Compose substitutes variables but cannot run `id -u`, so the ids are supplied by whatever launches it:

- `harness-init` exports `HOST_UID`/`HOST_GID` for its own build/up/exec calls.
- The generated `./scripts/dc` wrapper does the same and then `exec docker compose "$@"`; the commands in the generated `AGENTS.md` use it.
- **Trade-off:** raw `docker compose ...` sees neither, so it falls back to `1000:1000`. That is the common case and works; on a host whose
  user has another uid it fails with `Permission denied` on the bind mount. The alternative — baking the uid into the image, or committing
  a machine-specific `.env` — makes the image or the repo machine-specific, and a rebuild silently resets it. The wrapper costs one
  indirection and stays correct on every machine.

Options: `--php-version` (default 8.3), `--node-version` (default 22), `--db` (default none; postgres 16 or mysql 8.4 unless you give a tag).

## What it does
- Copies `core/files/` (always) and `modules/<stack>/files|root/` (per stack), filling in paths and versions.
- Assembles `compose.yaml`, `.github/dependabot.yml`, `AGENTS.md` (+ `CLAUDE.md` symlink), `.gitignore` lines.
- Merges servers into `.cursor/mcp.json` without replacing existing ones. The Xdebug MCP entry is `docker compose -f <project>/compose.yaml exec -T app xdebug-mcp`.
- `git init` if needed and `lefthook install`.
- Checks the host tools it needs (including Docker) and says how to install any that are missing.

## What it never does
- Overwrite a file that already exists and differs (shows a diff, skips; `--force` to replace).
- Touch application code, commit, or push.
- Build images, start containers or add dependencies unless you pass `--install`.

Because user-edited files are preserved, re-running is safe. A hand-edited `AGENTS.md` shows as "SKIP" with a diff each time. That is expected.

## Layout
```
bootstrap.sh            the command (symlinked to /usr/local/bin/harness-init)
core/files/             copied to every project root
core/fragments/         pieces assembled into dependabot.yml / AGENTS.md / .gitignore
modules/{php,go,web}/   per-stack files/ (into the stack dir), root/ (into the project root), fragments
modules/docker/         compose fragments for the database and the app's DB environment
fixtures/app/           demo PHP+Go+React app, used only by the tests
fixtures/history/       the "buggy" TaxResolver used to seed a real fix: commit for eval harvesting
tests/golden/           snapshots of generated files for five flag combinations
test.sh                 the test suite (below)
```

## Evals: testing the review prompt
`./evals/run.sh` runs every case in `evals/cases/` (`diff.patch` + `expected.json`) through `evals/review-prompt.md`.

- **Blind:** each review runs in an empty folder with tools and customizations off, and gets only the prompt and the diff. The expected
  answers are never in its input. One limit: safe mode does not turn off organization-managed settings or managed plugin hooks, which
  could add context. For a strictly blind score, use a machine without them.
- **Grading:** for a bug case, a second isolated call says whether a finding identifies that bug. A clean case passes if no finding has
  severity 3 or above. The script, not the model, computes the scores.
- **Gate:** recall must be at least 0.7, with at most 2 clean cases flagged. A score with no cases of its kind is reported as not measured.
- **Exit:** `0` passed, `1` below the thresholds, `2` a case or a model reply is unusable (including a failed login). With no cases at all
  it exits `0` and says that nothing was evaluated (a warning annotation in GitHub Actions).

It needs `python3` and a reviewer CLI: `claude` (needs `--safe-mode` and `--json-schema`) or `opencode` (`--format json`).
`REVIEWER` (default `claude`) picks the CLI; `MODEL` (default `sonnet` for claude, `opencode/kimi-k3.1-pro` for opencode) picks the
reviewer; `GRADER_MODEL` (default `MODEL`) picks the grader.

### How we run evals: locally (decided 2026-11-26)
**For now, evals run only on our own machines. Do not set up an API key or a token for them.**

- **Run:** from the project folder, `./evals/run.sh`. Do it after changing `evals/review-prompt.md` or switching models. Nothing runs it
  for you, including the monthly check for model drift. To score the OpenCode reviewer instead of Claude, run
  `REVIEWER=opencode MODEL=opencode/kimi-k3.1-pro ./evals/run.sh`.
- **Sign-in:** the `claude` command line must be signed in (`claude auth status`; if it is not, `claude auth login`). Signing in to the
  desktop app or the website may not sign in the command line.
- **Cost:** with a `claude.ai` subscription sign-in there is no separate API bill, and runs count against the plan's usage limits (check
  your paid extra usage setting, if you have one). If `ANTHROPIC_API_KEY` is set in your shell, runs may be billed to the API instead.
- **GitHub workflow:** `harness-init` still creates `.github/workflows/eval.yml`, and we do not give it a secret, so once a project has
  eval cases its runs are expected to fail. Disable it in the project once it is on GitHub: `gh workflow disable eval.yml`.

If we later want CI runs: `eval.yml` as written installs a pinned `claude` (Dependabot does not update that pin) and reads the
`ANTHROPIC_API_KEY` repo secret, which is billed as API use. Using a subscription token from `claude setup-token`
(`CLAUDE_CODE_OAUTH_TOKEN`) instead would need a change to the workflow, and has not been tried here.

**A project set up earlier** keeps its old files, because `harness-init` skips files that differ. If it is on GitHub with an
`eval.yml`, first run `gh workflow disable eval.yml`, before you push the new files: the new workflow passes the `ANTHROPIC_API_KEY`
secret to `claude`, so a project that has one could start billed runs. Then copy `core/files/evals/run.sh`,
`core/files/evals/harvest.sh` and `core/files/.github/workflows/eval.yml` over by hand: `--force` would also replace every other
file you have edited.

## Tests: how regressions are caught
```bash
harness/test.sh                  # fast tier, a minute or two, starts no containers
harness/test.sh full             # + real containers, several minutes
harness/test.sh --update-golden  # after an intended template change: regenerate, then review the git diff
```

**Fast tier** (also runs in CI on every push, and as this repo's pre-push hook):
- `bash -n` on every script.
- The eval scripts, against a stand-in `claude` (no model, no network): the isolation flags and what the reviewer is given, both
  thresholds, unusable replies and cases, a project with no cases, and `harvest.sh` writing valid JSON.
- Golden snapshots: the full generated file tree for five flag combinations (php+web+postgres, php 8.2+mysql, go only, web on Node 20,
  everything with Postgres 18). Any change to what the harness generates shows up as a diff.
- Every generated `compose.yaml` passes `docker compose config`.
- Behaviour: re-running changes nothing, a hand-edited `AGENTS.md` and an existing MCP entry are never overwritten, bad versions, unknown
  databases and unknown options are rejected.
- The skills installer (link, copy, skip diverged, leave foreign skills alone) and the skills' frontmatter.
- Markdown links resolve; gitleaks finds nothing in the repo.

**The visual tool (`vr/`) has its own repository and its own tests**: [`alex-velikanov/visual-regressions`](https://github.com/alex-velikanov/visual-regressions)
(fast, browser and judge tiers; CI runs fast and browser, with Chromium, on every push). The harness only fetches it. `harness/VR_VERSION` pins the release as a
tag and the full commit it must point at (`v0.1.0 8804f35a…`): the tag is the readable version, the commit is what is trusted, so a tag that was
moved upstream is refused instead of installed. `--web` puts that release in `vr/` (the tool's files, not its tests or CI), and `.vr-version`
records the tag and commit. To move the pin, get the commit of the new tag with `git ls-remote https://github.com/alex-velikanov/visual-regressions
'refs/tags/<tag>' 'refs/tags/<tag>^{}'`: for annotated tags, use the peeled `refs/tags/<tag>^{}` entry as the commit ID; for lightweight tags,
use the direct `refs/tags/<tag>` entry (look at the commit in the release, not only the tag name). Edit `VR_VERSION`, then run `harness-init . --web --update-vr`. The fast
tier tests all this against a local fixture repository, so it needs no network:
- `--web` installs the pinned release: `vr.sh` is executable, `.vr-version` is the tag and commit, and the release's tests, CI files and git data
  are not installed. A tag that points at another commit than the pin is refused before any project files are written.
- Re-running changes nothing. A newer pin alone does not touch `vr/` (the files are kept and the way to update is shown); the same tag at
  another commit counts as another release. `--update-vr` moves it to the new release, replaces local edits to the tool, adds new files, removes
  files retired from the previous release, and keeps your `pages.json`, `rubric.md`, and extra project files (an extra file whose path the new
  release starts to use is replaced by the release's file). Cleanup uses the previous release recorded in `.vr-version`, which must still be
  available and still point at the commit recorded there; for an explicit same-tag update, the recorded commit itself must be available and verified.
  Otherwise the update stops before writing anything. A marker with no commit
  (written before pins carried one) is taken by tag, and gains the commit. Unversioned installations keep files whose release ownership is unknown.
- A missing tag or an unreachable repository stops the run with a clear message before any project files are written; without `--web` nothing is
  fetched; `--dry-run` installs no vr. `VR_REPO_URL`, `VR_VERSION` and `VR_COMMIT` override the repository, the tag and the commit (a tag
  needs its commit: the run says how to look it up).

**Full tier** (needs Docker, Semgrep, gitleaks, lefthook, Node, Go; builds real images):
- The demo app end to end: `harness-init --install`, gitleaks blocks a leaked key, hooks pass, the pinned PHP runs as a non-root user,
  `composer install`, PHPUnit, PHPStan, Xdebug loaded, the Xdebug MCP handshake and a real `xtrace` **inside the container**, the exact
  `.cursor/mcp.json` entry works as Cursor would spawn it, a real Postgres connection, `go test -race`, a web build in the container,
  Playwright on the host against the containerised dev server, eval harvesting, Semgrep over the whole project including the Dockerfile.
- **Two projects at once with different versions:** PHP 8.2 + Node 20 + MySQL 8.4 beside PHP 8.4 + Node 22 + Postgres 16, each on its own
  port. It asserts each container runs its own pinned versions, connects to its own database, has a working Xdebug MCP, and serves on its port.
- `--with-llm` also runs the eval harness through `claude -p` (uses plan tokens).

## Manual, once per project
1. Fill in `AGENTS.md` Structure and Rules with real facts; check the Commands.
2. Set `vr/pages.json` to real paths (web); pages are shot at desktop, tablet and mobile by default.
3. Push to GitHub; branch protection on `main`; `gh workflow disable eval.yml` ([evals run locally](#how-we-run-evals-locally-decided-2026-11-26)).
4. Sentry: project, rate limits first, then SDK.
5. After ~2 weeks of real use: `./evals/harvest.sh`, curate ~12 cases (about half clean).

## Related

- **Dev flow** — which skill runs at which step of a task, and why: [`../skills/dev-flow/DEV-FLOW.md`](../skills/dev-flow/DEV-FLOW.md). Run `/dev-flow` in a project to see which step you're on.
- **Skills** (`/critique-plan`, `/verify`, `/review-code`, `/cleanup`, `/harness-init`, `/dev-flow`) live in [`../skills/`](../skills/README.md). They are installed per machine, not per project, so `harness-init` does not copy them.
- **Walkthrough** — a full new-project example: [`WALKTHROUGH-php-react.md`](WALKTHROUGH-php-react.md).

The design rationale lives in `../README.md` (the baseline doc).

## License

MIT — see [LICENSE](../LICENSE).
