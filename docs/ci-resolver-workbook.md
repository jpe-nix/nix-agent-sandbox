## CI resolver workbook

`ci-resolver` reads workbook entries from `CI_RESOLVER_WORKBOOK_DIR`: the
`automation/ci-workbook/*.md` OKF fragments of `ai-llm-prompts` (`index.md`
is skipped). An entry's one-line `ci_workbook` frontmatter field is a JSON
object with `id`, `class` (`aggregate`, `transient`, `never_retry`,
`deterministic`, `recipe` or `human`), `match.log` and the optional
`fix.command` and `reproduce`; the body is the recipe. A `deterministic` entry
runs its `fix.command` through the dispatcher's `shell` tool (the deterministic path).
`ci-resolver learn --workbook-repo <checkout>` writes `learned-<signature>.md`
entries into that checkout's `automation/ci-workbook/`; it changes files only.

### CI resolver environment

| Name | Use |
| --- | --- |
| `CI_RESOLVER_APP_ID` | GitHub App ID for checks; needed for automatic merges |

`CI_RESOLVER_MODEL_TIERS` sets the ordered, comma-separated model tiers.
The resolver uses `t2` for `opencode-local` and `t3` for the Qwen Cloud fallback.
The default, `t2,t3`, tries the local profile first and Qwen Cloud only after
`t2` fails for the same signature. The currently accepted orders are `t2` and
`t2,t3`; `t4` is unsupported. The Qwen Cloud tier is skipped for private
repositories. Set `t2` for local fixes only.
