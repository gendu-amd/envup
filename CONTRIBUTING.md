# Contributing to envup

Keep changes small, portable, and safe on machines without root or reliable
network access. Do not add a dependency when a short Bash implementation is
enough, and do not hide an unsupported case behind a successful exit.

## Environment contract

envup restores a familiar terminal workflow on macOS, Linux, WSL, and Docker.
Shared recipes describe the workflow; machine capabilities determine how it can
be provided. User identity, credentials, history, sessions, and project build
environments remain owned by the user or project.

A successful command does not prove complete capability or platform coverage:
inspect module results and the [guide's acceptance limits](docs/guide.md#functional-and-platform-acceptance).

- Keep the existing profiles and the standard default. A profile selects tools, not a
  mandatory operating system or login shell. Reuse an existing runnable tool
  that satisfies the module's version requirement. `versions.lock` selects
  GitHub release versions, not versions supplied by every provider.
- Distinguish a dependency needed to provide a tool from an optional integration
  with another selected tool. Installing a navigation tool should not require
  changing the user's shell merely to enable its shell integration.
- Apply shared defaults, then machine settings, then private overrides. Private
  and generated files must stay outside tracked configuration. Preserve live
  links to editable shared configuration; a versioned activation directory is
  not required for personal use.
- Validate the selected modules, dependencies, and link destinations before
  changing tools or configuration. Preview and execution use the same selection
  rules; preview does not claim to know unresolved remote release details.
- Check actual capabilities without installing or fetching anything. Keep the
  last operation's outcome separate from what works now. A failed operation
  must retain its reason and any partial changes, even when another capability
  remains usable.

Representative module boundaries:

| Module | Capability | Optional additions | User-owned content |
|---|---|---|---|
| zsh | usable command interaction | completion, history and navigation integrations | local overrides and history |
| git | version control with shared defaults | delta pager and lazygit | identity, credentials and repositories |
| tmux | terminal sessions and panes | restoration and terminal-dependent clipboard support | saved sessions and local overrides |
| nvim | starting and editing files | selected plugins and language services | local overrides, editor state and project files |

Lifecycle acceptance:

| Operation | Required behavior |
|---|---|
| install | provide selected capabilities; repeated runs preserve private content |
| status | inspect current capabilities; the manifest is supporting evidence |
| doctor --fix | repair managed parts and inspect again |
| upgrade | apply the chosen configuration/tool policy and report incomplete changes |
| uninstall | remove owned integration, preserve user data and reused binaries |
| clean | remove declared disposable caches, preserve configuration and user state |
| dry-run | preview without changing tools, configuration or installation state |

Unavailable routes on a restricted machine may leave an incomplete environment.
A checksum, extraction, write, or verification error is an operation failure
unless another route successfully provides the requested tool. Required and
optional checks belong to the selected capability: an unselected language
service must not fail an otherwise usable editor.

## Execution flow

1. `envup` parses options and `lib/caps.sh` resolves platform and tool paths.
   `lib/state.sh` owns per-host state and the operation lock. Upgrade keeps
   the lock while its child reloads the selected checkout.
2. `lib/install.sh` combines profiles and explicit modules. `lib/module.sh`
   orders them and retains dependency edges. `lib/authoring.sh` checks the
   selected set before installation.
3. `lib/engine.sh` runs each eligible module in isolation. Providers reuse or
   install tools, `lib/fs.sh` manages links and backups, and `lib/manifest.sh`
   records the outcome. There is no transaction across the entire profile.
4. `lib/health.sh` probes the live environment. `lib/status.sh` and `lib/doctor.sh` show these
   findings alongside the last recorded attempt.

## Module contract

A module is discovered from `modules/<name>/`; no registry is required.

```text
modules/foo/
├── meta.sh       # declarative metadata
├── hooks.sh      # optional functions only
└── files/        # optional files linked into HOME
```

Minimal example:

```bash
#!/bin/bash
# shellcheck disable=SC2034
NAME="foo"
DESCRIPTION="What the user gets"
DEPENDS=()
VERIFY_BIN="foo"
PROVIDERS=(system github_release)
GH_REPO="owner/foo"
LINKS=()
CLEAN_PATHS=()
```

Common fields:

| Field | Meaning |
|---|---|
| `NAME`, `DESCRIPTION` | module directory name and status text |
| `DEPENDS` | required modules that must reach `ok` before this module runs |
| `SELF_DEPS` | external commands needed during installation |
| `PROVIDERS` | ordered fallback chain |
| `PKG_NAMES`, `PKG_DEFAULT` | cross-family package names |
| `GH_REPO`, `GH_TAG`, `GH_BINS`, `GH_TREE` | GitHub release settings |
| `GIT_URL`, `GIT_DEST`, `GIT_SETUP` | Git provider settings |
| `SCRIPT_URL` | vendor script provider URL |
| `VERIFY_BIN`, `VERIFY_MIN_VERSION`, `VERIFY_VERSION_ARG` | health criterion |
| `LINKS` | `repo/source:absolute/target`; prefix optional links with `?` |
| `APPLIES_IF` | condition; false means skipped |
| `CLEAN_PATHS` | disposable caches only, never config or user data |

Provider preference is normally `system`, then a portable user-space release,
then Git/vendor script, then `manual`. Put all downloads through the provider
and `lib/net.sh`; module hooks must not call curl, wget, or git clone directly.
Pin GitHub versions in `versions.lock` unless compatibility requires `GH_TAG`.

`meta.sh` must contain data only. Optional `hooks.sh` may define
`pre_install`, `post_install`, `pre_uninstall`, `post_uninstall`, or `verify`.
Use `prepare_tool` only for read-only provider selection. `plan_actions`
describes extra effects without executing them. Guard side effects in
installation hooks with the current `scope` (tools, config or both).
An optional `validate_config` hook checks configuration destinations before
any selected module starts installation or repair, including in preview. It
must be read-only and work without the tool installed. Validate again before
writing if the destination could have changed.
An optional `prepare_config` hook prepares local configuration after tool provisioning, before
`pre_install` and during repair of installed modules. It must be idempotent,
support dry-run and perform no downloads or tool installation. Module loading
clears hooks before the next module; ordinary health checks do not call it.
Never execute work at source time. A `check_health` hook performs read-only
component acceptance after installation and during status/doctor: return 0 for
available components, 70 for an incomplete optional set, or another nonzero code
for a broken check. Print a short reason; never install or fetch from this hook.

## Design rules

- Preserve existing files with `safe_link`; remove only links accepted by
  `unlink_safe`.
- Every operation must support dry-run and avoid interactive prompts.
- Missing required tools fail full and tools-only installs. Use `degraded`
  for incomplete optional components or unavailable tools in config-only mode.
- Keep Bash 4.0 compatibility. In particular, an empty array under old Bash and
  `set -u` must use `${array[@]+"${array[@]}"}` when expanded. Optional positional
  arguments also need `${1+"$@"}`: Bash 4.0 rejects an empty `"$@"` under `set -u`.
- Keep per-machine shareable settings in host templates and secrets in HOME
  local overrides. Never commit a real hostname, credential, cache, or log.
- Add comments only for safety, compatibility, or behavior that is not clear
  from the code.

## Checks

Install shellcheck and bats, then run:

```bash
scripts/lint.sh
scripts/test.sh
./envup doctor --authoring
./envup install --profile minimal --dry-run
./envup install --profile standard --dry-run
./envup install --profile full --dry-run
./envup install --profile macos --dry-run
bash tests/integration/offline.sh --nvim
```

Tests live under `tests/unit/` and `tests/integration/`. Add a focused regression
test for behavior changes. CI also checks macOS, Linux, no-root, offline, Docker,
and Bash 4.2 paths. Do not weaken or delete a safety assertion to make a change
pass.

CI prepares Nvim with the existing Release provider; configuration tests require
Nvim >= 0.10. Local tests also need zsh, Lua, tmux and jq to exercise their runtime
checks. Investigate skips before claiming acceptance. Platform smoke checks a
real pinned release; the CLI integration suite also verifies private Git settings,
fast-forward upgrades, cleanup and uninstall with a local upstream.

For a new module, verify at least:

1. Package and no-root provider selection.
2. Idempotent install and safe uninstall.
3. Missing network/tool behavior.
4. Status and doctor output.
5. Profile dry-run when the module belongs to a profile.

## Pull requests

- Keep one logical change per commit.
- Update the guide when commands, modules, shortcuts or variables change;
  update both READMEs when their quick start or default behavior changes.
- Update `CHANGELOG.md` for user-visible behavior.
- Leave generated config such as `.p10k.zsh`, plugin locks, and submodule sources
  intact unless the change specifically targets them.

## Releasing

Before the first release, all notes stay in Unreleased and `VERSION` names the
planned initial version.

1. Move release notes from Unreleased to a dated version in `CHANGELOG.md` and
   update its compare links.
2. Set `VERSION` to the same plain semantic version.
3. Run all checks above.
4. Commit and create the annotated tag: `git tag -a vX.Y.Z -m "vX.Y.Z"`.
5. Push the branch and tag.

`tests/unit/release.bats` verifies agreement between `VERSION`, `CHANGELOG.md`,
and available Git tags.
