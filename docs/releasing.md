# Releasing the census

A release is checked on **beta** (the `orca-dev` stack: orca-beta.mojourney.dev
and beta.mojourney.dev), then promoted to production. Beta exists **only for
a release**: its server is made just before and deleted once production runs
the new tag. Its Postgres stays on the `orca-dev-data` Volume and its tables in
the `orca-dev-warehouse` bucket, so each release's beta starts where the last
one stopped, on a fresh OS install, and between releases only the Volume and
bucket are billed.

The deploy scripts are morca's `deploy/hetzner` (the `morca-hetzner-<version>`
package; [morca's docs/hetzner.md](https://github.com/morca-dev/morca/blob/main/docs/hetzner.md)),
at least the version the image's `dev.morca.hetzner-min` label names, at
least **0.39.1** to promote (an older `promote.sh` can leave production's
console on its old version), and at least **0.39.2** to bring beta up (an older
`up.sh` can't bring it back on its kept database). Each morca release attaches
them; run the scripts from the folder this makes, whose name has the version:

```sh
curl -fsSL https://github.com/morca-dev/morca/releases/latest/download/morca-hetzner.tar.gz | tar -xz
```

If the latest release's are older than that, run them from `deploy/hetzner` in a
checkout of morca's main.

Beta's settings are `ops-secrets/dev/hetzner.env`, and what it runs
differently from `morca.toml` is `morca.overlay.toml` beside it. A pipeline or
secret that beta mustn't have needs a line there; a deploy checks the two
together before it changes anything. Steps 1 to 3 and 5 run on the
Mac mini (bgent) or the laptop: both have beta's hcloud context (`orca-dev`)
and a SOPS key for `dev/`. Step 4 is the laptop's alone. A machine whose ssh key
isn't the one `hetzner.env` names says so in its own
`~/.config/morca-hetzner/orca-dev.local.env`, as the Mac mini does:

```sh
SSH_PUBLIC_KEY_FILE=$HOME/.ssh/beta_ed25519.pub
SSH_PRIVATE_KEY_FILE=$HOME/.ssh/beta_ed25519
```

```sh
export HETZNER_ENV=$HOME/dev/morca-dev/ops-secrets/dev/hetzner.env   # beta, in this shell only
```

## 1. The release PR

```sh
sh scripts/changelog.sh X.Y.Z      # changes/ into CHANGELOG.md and upgrade.toml
gh pr create --label no-changelog   # the label, or the fragment check fails
```

Merge it once CI is green, then tag its merge commit `vX.Y.Z` (annotated). The
tag's CI pushes `ghcr.io/mojourney/census:X.Y.Z` and makes the GitHub release.

## 2. Bring beta up, at production's tag

`MORCA_TAG` in `ops-secrets/dev/hetzner.env` must be the tag beta ran last,
which is production's: a new server starts that image on the database it
left (a value given on the command line doesn't count: the file sets it).
Step 5 keeps it so; check it first.

```sh
./up.sh --dry-run   # every command names orca-dev
./up.sh
```

On the existing Volume `up.sh` needs no restore and no `morca user add`: the
database, users and registered pipelines are the last release's. It makes
the server (cloud-init mounts the Volume; it is never formatted again),
lets in the stack's ssh key (the laptop's, which `promote.sh` needs) and the key
of the machine that runs it, writes the settings and secrets, starts the stack,
and gives the database the new server's password. Starting at
production's tag first means the next step is the upgrade production will
make. `up: done` is printed even when the check before it failed, so look for
`check: all ok` above it, and for
`curl -s -o /dev/null -w '%{http_code}\n' https://orca-beta.mojourney.dev/healthz`
to say 200 (the Cloudflare tunnel doesn't depend on the server's address).

If the Volume is gone, `up.sh --restore latest` makes a new one from the
last backup in Object Storage.

## 3. Deploy the release on beta and check it

```sh
./deploy.sh --yes X.Y.Z < /dev/null   # --yes runs the "After deploying" steps
```

Then the release check list in morca's docs/hetzner.md ("A dev stack"):
`check: all ok`, `morca-stack status`, the pipelines registered, the console
answering, a manual run per changed pipeline, and `CANARY` set in
`hetzner.env` for the partitions the release touches. Beta has been down
since the last release, so its pipelines start far behind: judge the canary
partitions and the manual runs, not how current the data is.

## 4. Promote to production

From production's settings, which only the user's laptop can decrypt (the
user runs this):

```sh
export HETZNER_ENV=$HOME/dev/morca-dev/ops-secrets/prod/hetzner.env
./promote.sh --from $HOME/dev/morca-dev/ops-secrets/dev/hetzner.env
```

`promote.sh` asks beta for its last check (`morca-stack checked`), so beta must
still be up here.

Beta's new server can have the old one's address, and then ssh on the laptop
refuses it, as its host key changed. Forget the old key first:

```sh
ssh-keygen -R <beta's address> -f ~/.local/state/morca-hetzner/known_hosts
```

Then check production, the pipelines and the console separately, as each has
a tag of its own:

- the deploy ends with `check: all ok`, and its `check:` lines for the
  scheduler and the console both name `X.Y.Z`;
- https://orca.mojourney.dev/healthz and https://mojourney.dev answer 200, and
  `pixi run morca --remote orca.mojourney.dev status` shows the pipelines as
  expected, none newly paused or failed;
- https://mojourney.dev/how shows the new version (it is cached for up to half
  an hour; add `?x=1` or the like to get past that).

If the console is still on the old version, with production's settings:

```sh
./deploy.sh X.Y.Z console=-   # "-": the console follows the main tag from now on
```

## 5. Delete beta's server

Once production runs `X.Y.Z` and its check passed, record the tag beta's
database is at, then delete the server:

```sh
# in ops-secrets: dev/hetzner.env's MORCA_TAG=X.Y.Z, committed and pushed
export HETZNER_ENV=$HOME/dev/morca-dev/ops-secrets/dev/hetzner.env
./backup.sh                                          # a last backup, to the bucket
hcloud --context orca-dev server shutdown orca-dev --wait   # Postgres stops cleanly
./down.sh --yes
hcloud --context orca-dev server list   # orca-dev is gone; orca-dev-data stays
```

`down.sh` without `--all`: never delete the Volume, which is beta's database.
If the release has to be rolled back, bring beta up again (step 2) to try the
fix before promoting it.

Tell the other sessions when beta goes up and when it's deleted.

## Shipping a commit without a release

For a fix that shouldn't wait for a release, as `57f18ab` on 2026-12-24. CI
pushes an image for each commit on the `dev` branch, tagged with its short
sha, so:

1. Merge the fix to `main`, then merge `main` into `dev` and push it. Check
   first that `dev` has nothing that isn't on `main`, as it would ship too.
2. Wait for `dev`'s CI to pass and `ghcr.io/mojourney/census:<sha>` to exist.
3. Follow steps 2 to 5 above with `<sha>` in place of `X.Y.Z`.

`deploy.sh` runs and shows upgrade steps only for a version, so a commit's are
skipped: look in `changes/` for `[[step]]` entries and do them by hand. The
next release prints its steps as usual, these included. Production shows the
sha as its version until then.
