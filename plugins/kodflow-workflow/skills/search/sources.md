# /search — where the current fact is published

Addresses checked on 2026-12-21. Fetch them as step 3 says, and ask for the raw
field. When the exact wording or the raw JSON decides, use `curl -sSL` with a
generic User-Agent. When an address fails, go to the maintainer's site; do not
answer from memory.

| Need | Address | Condition |
|------|---------|-----------|
| Go module | `https://proxy.golang.org/<module>/@latest` | Write each capital as `!` and the lowercase letter. One answer covers ONE major version: read "Go major versions" below |
| Go release | `https://go.dev/dl/?mode=json` | |
| npm package | `https://registry.npmjs.org/<package>/latest` | |
| Python package | `https://pypi.org/pypi/<package>/json` | `info.version` |
| Rust crate | `https://crates.io/api/v1/crates/<crate>` | Send a User-Agent of your own: curl's default one gets 403 |
| GitHub release | `https://api.github.com/repos/<owner>/<repo>/releases/latest` | 404 when the project publishes only tags: read `https://api.github.com/repos/<owner>/<repo>/tags`, which is not sorted by date, or the project's download page |
| Support dates | `https://endoflife.date/api/<product>.json` | Tier 3: confirm on the maintainer's page |
| Advisory | `https://api.osv.dev/v1/vulns/<id>` | Tier 3: confirm on the maintainer's advisory or release notes. Accepts CVE, GHSA and ecosystem identifiers. Read the affected ranges, not only the summary |
| RFC | `https://www.rfc-editor.org/rfc/rfc<N>.json` | Read `obsoleted_by`, `updated_by` and `errata_url` before citing; the text is at `https://www.rfc-editor.org/rfc/rfc<N>.txt` |
| Claude Code | `https://code.claude.com/docs/en/<page>.md` | The list of pages is `https://code.claude.com/docs/llms.txt` |
| Library documentation | the `context7` tools, when they are listed | Give the version in use |

**Go major versions.** `/vN` returns the newest vN. A path without a suffix returns
v0, v1 or an old `+incompatible` release. Nothing in the answer says that a higher
major exists. So ask first for the suffix in use, then for `/v(N+1)` and up until
the answer is 404; start at `/v2` when the module is not in use yet. Check the
newest major against the maintainer's releases, since a number can be skipped.
Report both: the newest release of the major in use, and the newest major.
