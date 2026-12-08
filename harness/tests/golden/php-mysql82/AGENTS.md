# Commands
Up:        ./scripts/dc up -d --build            # starts PHP, mysql in containers; see compose.yaml
PHP test:  ./scripts/dc exec -T app vendor/bin/phpunit
PHP lint:  ./scripts/dc exec -T app vendor/bin/phpstan analyse -c phpstan.neon.dist   # start at level 6, raise one at a time
PHP shell: ./scripts/dc exec app bash
PHP trace: Xdebug MCP (`xtrace`) runs inside the app container; trace one entry point, never a whole request. Local dev only.
DB shell:  ./scripts/dc exec db mysql -uapp -pdev app

# Structure
TODO: where domain logic, HTTP layer, and tests live; what each directory is for.

# Rules
TODO: only add a rule after an agent makes the same mistake twice. Keep this file under ~150 lines.

# CI
Check CI with `gh pr checks <n>`, then `gh run view <id> --log-failed`.
Never fetch full logs — 30k+ lines of setup noise.

# Review
`./scripts/ai-review.sh` runs an independent review on `git push` (pre-push hook).
It uses a DIFFERENT tool/model from the generator: AI_REVIEW_TOOL / AI_REVIEW_MODEL.
