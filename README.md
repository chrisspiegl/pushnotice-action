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
| `key` | required | PushNotice v2 key (`pn_live_…`) |
| `text` | `<workflow> on <repo>@<ref>: <status>` | Message text (markdown) |
| `status` | | `start`, `success`, `failure`, `cancelled` → level `info`, `success`, `error`, `warn` |
| `level` | from status, else `info` | Overrides the level (`debug`, `info`, `success`, `warn`, `error`, `critical`) |
| `title` | | Title line |
| `source` | repository name | Source label |
| `env` | | Environment label |
| `topic` | | Telegram forum topic id (positive integer) to post into. Get it with `/getchatid` inside the topic. Not for project keys, see below |
| `type` | | **Internal beta.** Event type for routing, e.g. `deploy.finished` |
| `to` | | **Internal beta.** Destination handle, or up to 5 comma-separated handles (`chris,ops`). Project keys only |
| `link` | run URL | URL for the "Open run" button, `none` for no button |
| `links` | | Extra URL buttons, one per line as `Label=https://url`. See below |
| `silent` | PushNotice default | `true` / `false` |
| `api-url` | `https://api.pushnotice.chat/v2/notify` | Endpoint |
| `fail-on-error` | `false` | Fail the step when sending fails. By default a PushNotice outage only logs a warning and never fails your deploy |

### Extra link buttons

`links` adds URL buttons next to "Open run", one per line as `Label=https://url`. The label is optional (a plain URL gets the host as its label).

```yaml
- uses: chrisspiegl/pushnotice-action@v1
  with:
    key: ${{ secrets.PUSHNOTICE_KEY }}
    status: ${{ job.status }}
    links: |
      Open site=https://staging-admin.niyama.academy
```

The buttons follow "Open run" in one row (with `link: none` only your buttons are sent). A notification has at most 3 buttons in total, so with the run button you can add 2; extra lines are dropped with a warning. Lines that are not an http(s) URL, have an empty URL or a label over 64 characters log a warning and are skipped: they never fail the step, not even with `fail-on-error: true`. Only the first `=` separates label and URL when the URL part starts with `http://` or `https://`, so query strings like `https://x.example/?a=b` work as they are. Empty `links` changes nothing.

### Send to a topic

To post into a topic of a group with a classic key, pass the topic id (send `/getchatid` inside the topic to get it):

```yaml
- uses: chrisspiegl/pushnotice-action@v1
  with:
    key: ${{ secrets.PUSHNOTICE_KEY }}
    status: ${{ job.status }}
    topic: 1234
```

It is sent as the number `topic` in the notify body, only when set, and must be a positive integer. An invalid value only logs a warning and the notification is sent without a topic, so a typo never turns a good run red. A key bound to a topic answers `403 topic_not_allowed` for a different topic. With routing (internal beta) project keys, `topic` is rejected with `400 use_to`: use `to` instead, a destination can itself be a topic.

### Routing inputs (internal beta)

`type` and `to` are for server-side routing with a project key and are only available to beta users; they may change. They are sent as `type` and `to` in the v2 notify body only when set, so existing workflows behave exactly as before. `to` is a wish, not an order: handles that are unknown or not allowed for the key are dropped by the server, and force-override routes win over it. Project keys reject the old `chat`/`topic` fields, so name destinations with `to` or let the routes decide.

```yaml
- uses: chrisspiegl/pushnotice-action@v1
  with:
    key: ${{ secrets.PUSHNOTICE_KEY }}   # project key
    status: ${{ job.status }}
    type: deploy.finished
    to: chris,ops
```

## Outputs

| Output | Description |
|---|---|
| `id` | Id returned by PushNotice, an opaque string such as `evt_…` (project keys) or `dlv_…` (empty if sending failed) |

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
