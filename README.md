# PushNotice Action

Post CI and deploy notifications to [PushNotice.chat](https://pushnotice.chat) (private Telegram notifications) from GitHub Actions.

Create a key in the PushNotice bot with `/key_new <name>` and save it as the repository secret `PUSHNOTICE_KEY`.

## Usage

```yaml
jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: chrisspiegl/pushnotice-action@v1
        with:
          key: ${{ secrets.PUSHNOTICE_KEY }}
          status: start
          env: production

      - run: ./deploy.sh

      - uses: chrisspiegl/pushnotice-action@v1
        if: always()
        with:
          key: ${{ secrets.PUSHNOTICE_KEY }}
          status: ${{ job.status }}   # success | failure | cancelled
          env: production
```

The message defaults to `<workflow> on <repo>@<ref>: <status>` and carries an **Open run** button that links to the workflow run.

## Inputs

| Input | Default | Description |
|---|---|---|
| `key` | required | PushNotice v2 key |
| `text` | `<workflow> on <repo>@<ref>: <status>` | Message text (markdown) |
| `status` | | `start`, `success`, `failure`, `cancelled` → level `info`, `success`, `error`, `warn` |
| `level` | from status, else `info` | Overrides the level (`debug`, `info`, `success`, `warn`, `error`, `critical`) |
| `title` | | Title line |
| `source` | repository name | Source label |
| `env` | | Environment label |
| `link` | run URL | URL for the "Open run" button, `none` for no button |
| `silent` | PushNotice default | `true` / `false` |
| `api-url` | `https://api.pushnotice.chat/v2/notify` | Endpoint |
| `fail-on-error` | `false` | Fail the step when sending fails. By default a PushNotice outage only logs a warning and never fails your deploy |

## Outputs

| Output | Description |
|---|---|
| `id` | Notification id (empty if sending failed) |

## Without the action

```yaml
- name: Notify
  if: always()
  env:
    PN_KEY: ${{ secrets.PUSHNOTICE_KEY }}
    STATUS: ${{ job.status }}
  run: |
    curl -fsS --max-time 15 -X POST https://api.pushnotice.chat/v2/notify \
      -H "Authorization: Bearer $PN_KEY" -H 'Content-Type: application/json' \
      -d "$(jq -n --arg t "Deploy ${GITHUB_REPOSITORY}@${GITHUB_REF_NAME}: ${STATUS}" \
            --arg u "${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}" \
            '{text:$t, level:"info", link:{url:$u, label:"Open run"}}')" || true
```

## License

MIT
