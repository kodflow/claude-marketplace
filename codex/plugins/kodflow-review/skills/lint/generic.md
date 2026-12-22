# Generic Lint-Fix-Iterate (18+ Languages)

> Invoked from SKILL.md for any language except Go-with-ktn-linter.

## Which command

First match wins:

1. The lint command CI runs (read the workflow file).
2. The project's own entry: `make lint`, `just lint`, `task lint`, package.json `scripts.lint`, composer `scripts.lint`, `tox -e lint`, `pre-commit run --all-files`.
3. The tool from the project's environment, with the project's config: `npx --no-install eslint .`, `.venv/bin/ruff check .` (`uv run --no-sync ruff check .` only when `.venv` exists: it creates one otherwise), `bundle exec rubocop`, `vendor/bin/phpstan analyse`, `./gradlew detekt`.
4. The global tool, with the project's config.

A path or `--changed` limits every step below to those files, the final check included. Pass the files to the tools that accept them (ruff, eslint, prettier, rubocop, shellcheck). A tool that works on a whole project (`tsc`, which ignores `tsconfig.json` when given files, `cargo clippy`, `cargo fmt`, `dotnet build`, `golangci-lint`, which takes packages) runs on the project without its autofix or formatting: fix by hand only the findings inside the scope, and list the others under "Outside the scope" in the report.

`--check` runs only the linter and the type checker in their read-only form (no `--fix`, no formatter, no build, no tests) and reports. It writes nothing in the project:

- The configuration may turn the autofix on: `ruff check --no-fix`, `golangci-lint run --fix=false`.
- Caches go off or to the scratch folder: `ruff check --no-cache`, `mypy --cache-dir <scratch>/mypy`, `CARGO_TARGET_DIR=<scratch>/target` with `--locked` for `cargo check` and `cargo clippy`.
- A command of the table that builds is not run: `dotnet build`, `swift build`, and any other that leaves its output in the project (`javac` without `-d <scratch>`).
- What cannot run without writing goes under "Not run", with that reason, never as clean.

A project command that fixes or formats is not run with `--check`, a path or `--changed`: run the tool behind it in that form.

The flags of the column "No config: propose" apply only when the project has no configuration for that tool; the report says so.

## Tool Mapping

Select tools based on the detected language. Use the **first available** tool in each category.

| Language | Linter (check + fix) | No config: propose | Type Checker | Formatter |
|----------|---------------------|--------------------|--------------|-----------|
| **Python** | `ruff check --fix .` | | `mypy .` | `ruff format .` |
| **Node.js/TS** | `eslint --fix .` | | `tsc --noEmit` | `prettier --write .` |
| **Rust** | `cargo clippy --fix --allow-dirty` | | `cargo check` | `cargo fmt` |
| **Go** | `golangci-lint run --fix` | | `go vet ./...` | `goimports -w .` |
| **Java** | `checkstyle` | `-c google_checks.xml` | `javac -Xlint:all -Werror` | (build system) |
| **C/C++** | `clang-tidy --fix` | | (compiler) | `clang-format -i` |
| **C#** | `dotnet build /warnaserror` | | (Roslyn) | `dotnet format` |
| **VB.NET** | `dotnet build /warnaserror` | | (Roslyn) | `dotnet format` |
| **Ruby** | `rubocop -a` | | `steep check` or `srb tc` | (rubocop) |
| **PHP** | `phpstan analyse` | `-l max` | (phpstan) | `php-cs-fixer fix .` |
| **Kotlin** | `ktlint '**/*.kt'` | | `detekt` | `ktlint --format` |
| **Swift** | `swiftlint lint` | `--strict` | `swift build` | `swiftformat .` |
| **Elixir** | `mix credo` | `--strict` | `mix dialyzer` | `mix format` |
| **Dart** | `dart analyze` | `--fatal-infos` | (dart analyze) | `dart format .` |
| **Scala** | `scalafix --check` | | `scalac -Werror` | `scalafmt` |
| **Lua** | `luacheck .` | | N/A | `stylua .` |
| **Perl** | `perlcritic --stern lib/` | | `perl -c` | `perltidy -b` |
| **R** | `Rscript -e "lintr::lint_package()"` | | N/A | `Rscript -e "styler::style_pkg()"` |
| **Fortran** | `gfortran -fsyntax-only -Wall -Wextra` | | N/A | `fprettify` |
| **Ada** | `gnat make -gnatc -gnatwa -gnatwe` | | `gnatprove` | `gnatpp` |
| **COBOL** | `cobc -Wall -fsyntax-only` | | N/A | N/A |
| **Pascal** | `fpc -Mobjfpc -Se` | | (compiler) | `ptop` |
| **Shell** | `shellcheck` | | N/A | `shfmt -w` |

For Python, `mypy --strict .` and for Kotlin `detekt --all-rules` are also "No config: propose" flags.

---

## Execution Workflow

### Step 0: Build and test before any change

```text
Build and run all the tests once, before the formatter.
Skip this when the result is already known (in your brief, or from a previous language).
Note which checks fail: the Contract, item 1, says what to do with them.
```

### Step 1: Format first

```text
Run the project's own formatter: its script, or the tool it configures.
When the project configures none, skip this step and say so in the report.
Formatting before linting avoids style-only lint noise.
```

### Step 2: Run linter (check mode)

```bash
# Example for Python:
ruff check . 2>&1
```

Run it in every folder of the language ("Routing" in `SKILL.md`); the report names any folder left out.

Parse the output to count issues. If 0 issues, skip to Step 5.

### Step 3: Fix issues

Two strategies based on tool capabilities:

**Auto-fix mode** (preferred): If the linter supports `--fix`:
```bash
ruff check --fix .
eslint --fix .
cargo clippy --fix --allow-dirty
rubocop -a
```

**Manual-fix mode**: If no auto-fix (e.g., phpstan, checkstyle):
1. Parse each issue (file, line, message)
2. Read the affected file
3. Apply the fix (who edits: "Who fixes" in `SKILL.md`)
4. Move to next issue

### Step 4: Re-run for convergence

```text
Build and run the tests of the touched packages.
Compare with the checks that passed before this round and apply the Contract,
item 1, to any new failure.
Re-run the linter in the same folders.
IF 0 issues, or only contested ones:
  → Continue to Step 5
IF other issues AND iteration < 5:
  → Go back to Step 3
IF other issues AND iteration >= 5:
  → Skip Step 5, go to Step 6: it runs every test, then reports what is left
```

### Step 5: Type checking (if available)

```text
Run type checker for detected language (see table above).
IF type errors found:
  → Fix type errors 
  → Re-run type checker
  → Max 3 iterations for type checking
```

### Step 6: Final verification

```text
Build and run every test of Step 0, untouched packages included (a new failure is
handled as in Step 4).
Re-run the linter in the same folders.
IF other issues than contested ones AND iteration < 5 (the count of Step 4 goes on):
  → Go back to Step 3
Report results: remaining issues, then contested findings with their reason.
```

---

## Tool Availability Check

Before running a tool, verify that this one exists, in the project's environment or on the PATH, one check for each tool of the row (`detect-project.sh` reports it under `tools{}`):

```bash
# In the marker's folder, one check per tool
command -v ruff || [ -x .venv/bin/ruff ]
command -v eslint || [ -x node_modules/.bin/eslint ]
command -v phpstan || [ -x vendor/bin/phpstan ]
```

A tool named in `Gemfile.lock` runs with `bundle exec`, one declared in Gradle with `./gradlew`; `tools{}` does not see them: try the command before skipping.

If the primary tool is not available, skip with a clear message:

```text
WARNING: ruff not installed. Skipping Python linting.
Install with: pip install ruff
```

Do NOT fail the entire `/lint` run because one language's tool is missing.

---

## ABSOLUTE RULES

1. **Contract** - The Contract and False positives sections of `SKILL.md` bind every fix
2. **Format before lint** - With the project's own formatter only
3. **Iterate until convergence** - Max 5 iterations for lint, 3 for typecheck
4. **Tool-missing = skip with warning** - Never block on missing tools; the report lists it under "Not run"
5. **Report** - The Final Report of `SKILL.md`

---

## Detection without the script

Used only when `detect-project.sh` reports an error or prints nothing. Look for the markers of each line, at the root (the first one of the line counts) and below it:

| Marker | Language |
|--------|----------|
| `go.mod` | go (also look for ktn-linter) |
| `Cargo.toml` | rust |
| `package.json` | nodejs (a `tsconfig.json` beside it adds typescript) |
| `tsconfig.json` at the root, alone | typescript |
| `pyproject.toml`, `setup.py`, `setup.cfg`, `requirements.txt` | python |
| `pom.xml`, `build.gradle`, `build.gradle.kts` | java (kotlin with Kotlin sources) |
| `*.csproj`, `*.sln` | csharp |
| `Gemfile` | ruby |
| `composer.json` | php |
| `mix.exs` | elixir |
| `pubspec.yaml` | dart |
| `build.sbt` | scala |
| `Package.swift` | swift |
| `fpm.toml` | fortran |
| `alire.toml` | ada |
| `CMakeLists.txt` | c_cpp |

Look below the root (`git ls-files --cached --others --exclude-standard`, vendor, node_modules and testdata left out) whether or not the root has a marker: a `package.json` at the root does not rule out a Go module in `services/api/`. A manifest below the root counts only when source files of its language exist. When no marker counts anywhere, and with at least 5 files of one extension, go by the extensions `.lua`, `.pl`, `.R`, `.pas`, `.vb`, `.cob`, `.f90`, `.adb`, `.scala`, `.kt`.
