# Turnstile CI GitHub Actions

Two actions live in this repository:

- `withturnstile/ci@v1` (the repository root): the gate job, which asks Turnstile which jobs of a pull request
  run can be skipped and on which runner the others run.
- `withturnstile/ci/select@v1` (the `select/` folder): installs the Turnstile Select test plugin for a job.

## Gate: `withturnstile/ci`

`withturnstile/ci@v1` asks Turnstile Select which jobs of this run can be skipped. It uses only
`curl` and `jq` (both on GitHub's hosted runners), so it finishes in seconds and downloads nothing. Add a
`turnstile` job, and make each job you want gated wait for it:

```yaml
jobs:
  turnstile:
    runs-on: ubuntu-latest
    permissions:
      id-token: write
    outputs:
      skip: ${{ steps.gate.outputs.skip }}
      runner: ${{ steps.gate.outputs.runner }}
    steps:
      - id: gate
        uses: withturnstile/ci@v1

  test:
    needs: turnstile
    if: ${{ !cancelled() && !contains(fromJSON(needs.turnstile.outputs.skip || '[]'), 'test') }}
    runs-on: ubuntu-latest
    steps:
      # ... the job's steps, unchanged ...
```

- `skip` is a JSON array of job ids to skip, such as `["test"]`. A job only skips when its id is listed.
- `runner` is a JSON object from job id to runner label. It is `{}` until a Turnstile runner exists.
- The action defaults to a 90-second wait, polls every 3 seconds and keeps the latest good answer.
  On the first response Select can extend the default up to 155 seconds for a specific workflow.
  An explicit `TURNSTILE_GATE_DEADLINE_S` takes precedence. Later polls never reset the timer.
  The sandbox setup command sets `TURNSTILE_GATE_DEADLINE_S` to 240 seconds for ordinary gates by default.
  With `--keep-results`, setup allows at least 1500 seconds for the verdict.
  If Turnstile Select can't be reached, or answers with something it can't read, it writes `skip=[]` and
  `runner={}`, so every job runs. It never fails the build.
- Input `url` (default `https://select.withturnstile.com`); `TURNSTILE_SELECT_URL` in the job's environment is
  used when `url` is left at its default.

Use `sandbox setup <workflow> --keep-results <job-id>` when downstream PR checks need the Actions job's status.
The original job returns success after a verified Sandbox pass. Actions runs its steps otherwise. Jobs whose
consumers need outputs or uploaded files should stay in Actions.

## Plugin installer: `withturnstile/ci/select`

Installs the Turnstile Select test plugin for this run. The version comes from Turnstile Select, so a new
plugin release (or a rollback) reaches the repository without any change to its code, `package.json` or
lockfile. The plugin is installed outside the repository (in the runner's temp folder for npm, into the
job's Python for pytest).

### Use

The job needs `id-token: write`, so the action and the plugin can prove which repository is calling.

#### Vitest

```yaml
permissions:
  contents: read
  id-token: write
steps:
  - uses: actions/checkout@v4
  - uses: actions/setup-node@v4
  # ... install the project's dependencies as usual ...
  - uses: withturnstile/ci/select@v1
  - run: tu-select-js vitest
    env:
      TURNSTILE_SELECT_SUITE: default
```

To skip single tests inside files (not only whole files), load the action's setup file in the Vitest config.
The variable is only set in CI, so local runs are unchanged:

```ts
setupFiles: [...(process.env.TURNSTILE_SELECT_VITEST_SETUP ? [process.env.TURNSTILE_SELECT_VITEST_SETUP] : [])],
```

#### Jest

```yaml
  - uses: withturnstile/ci/select@v1
  - run: npx jest --filter="$TURNSTILE_SELECT_JEST_FILTER" --reporters=default --reporters="$TURNSTILE_SELECT_JEST_REPORTER"
```

#### pytest

```yaml
  - uses: actions/setup-python@v5
  # ... install the project's dependencies as usual ...
  - uses: withturnstile/ci/select@v1
    with:
      client: py
  - run: python -m pytest
```

#### The map job

```yaml
  - uses: withturnstile/ci/select@v1
  - run: tu-select-js map && tu-select-js upload turnstile-map.json
```

### Inputs

| Input | Default | What it does |
|---|---|---|
| `client` | `js` | `js` for Jest, Vitest and Go (`tu-select-js`), `py` for pytest. |
| `version` | empty | Pins a plugin version. Leave it empty to get the version Turnstile Select picks. |
| `api` | `https://select.withturnstile.com` | Turnstile Select's address. |
| `python` | `python3` | The Python that runs pytest (`client: py` only). |

### What it sets

- `TURNSTILE_SELECT_URL` (unless the job already sets it) and `TURNSTILE_SELECT_PLUGIN_VERSION`.
- For `py`: `TURNSTILE_SELECT=1`, which turns the pytest plugin on for the rest of the job.
- For `js`: `tu-select-js` on the `PATH`, and `TURNSTILE_SELECT_HOME`, `TURNSTILE_SELECT_VITEST_SETUP`,
  `TURNSTILE_SELECT_JEST_FILTER`, `TURNSTILE_SELECT_JEST_REPORTER`, `TURNSTILE_SELECT_JEST_SEQUENCER` and
  (from 0.1.9) `TURNSTILE_SELECT_JEST_SETUP`, each the full path of that file in the installed plugin.
- Outputs `version` and `channel`.

### If Turnstile Select can't answer

The action never fails a build because Turnstile Select is down. Without an answer (no OIDC permission, a
fork PR, a network error) it installs the version built into this action, and the plugin then decides as
usual (without a token it runs every test).

## Where this lives

The code is kept in `select/action/` of withturnstile/world and copied to the public `withturnstile/ci`
repository for each release (customer workflows can't use an action from a private repository): the gate's
`action.yml` and `gate.sh` at its root, the plugin installer in `select/`. Release it by copying everything in
`select/action/` to the root of `withturnstile/ci`, then moving the `v1` tag.
