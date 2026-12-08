# Agent rules (read before acting)

## Top rule: finish the plan, then edit

Finish the full plan before touching code. Do not create, edit, or delete any file, and do not run any
command that changes files, until the owner says to start: "go ahead", "approved", "go", "edit". Showing
a plan, answering a clarifying question, or spotting a small obvious fix is not that signal. One
go-ahead covers the plan you just presented, not work you invent afterwards. Running tests, linters and
read-only Git commands is not editing - do it without asking.

## Do not ask the owner to do your work

Run the commands yourself: tests, linters, `git status`, installs, file reads. Never ask the owner to type
a command you could type, or to look something up in the repo. Ask only for what is genuinely theirs: the
go-ahead to start editing, or a decision between options - once, with the options and your recommendation.

## Environment: PHP in Docker, Node on the host

This is a PHP + JavaScript/Node application with two toolchains and two sets of rules.

- **PHP, Composer, PHPStan, Pint, Pest/PHPUnit: inside the Docker application container only.** The
  service is `app` in `docker-compose.yml`. Never call `php` or `composer` directly on the host; prefix
  every command with `docker compose exec -T app`.
- **Node.js, npm/pnpm, frontend tooling, Playwright: natively on the host.** Do not move them into the
  container.
- **Database and other services** come from `docker-compose.yml`. Start them with
  `docker compose up -d` and check them with `docker compose ps`.

## Commands

| What | Command |
|---|---|
| PHP tests | `docker compose exec -T app vendor/bin/pest` (or `phpunit`) |
| Static analysis | `docker compose exec -T app vendor/bin/phpstan analyse --level=8` |
| Code style | `docker compose exec -T app vendor/bin/pint --test` |
| JS tests | `npm test` |
| Type check / build | `npm run typecheck` / `npm run build` |

## Rules

1. **Finish the plan first.** The top rule applies to every change, including "small" fixes.
2. **Verify honestly.** A task is done only when linters and tests have run and are green. Report the
   exact commands and their output; "should work" is not a result.
3. **Keep the roles separate.** Code written by an AI generator is reviewed before commit by a different
   tool and model through `./scripts/ai-review.sh`, which also runs as the pre-push gate. Configure it
   with `AI_REVIEW_TOOL` (`opencode`, `claude`, `dsh`, `none`), `AI_REVIEW_MODEL` and `OPENCODE_BIN`;
   record deliberate exceptions in `.review-log.md`. The generator's own self-review does not count as
   the review.
4. **Debug with xdebug, not `var_dump`.** For hard PHP bugs, trace a specific entry point with `xtrace` /
   `xstep` instead of leaving debug output in the code.
5. **No secrets.** Do not read, modify, or stage `.env` or any file containing keys or credentials.

## Adapting this template

Keep the rules and adjust the environment to the project: the service name (`app`), the compose file, and
the package manager (`npm` vs `pnpm`) are the only things that change. The split does not change: PHP runs
in the container, Node runs on the host.
