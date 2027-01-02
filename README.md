# mojo-census

[![Mojo version](https://mojourney.dev/badge/morca-dev/census/mojo.svg)](https://mojourney.dev/repos/morca-dev/census)

The code behind [Mojourney: the Mojo ecosystem census](https://mojourney.dev).

A lake of GitHub activity built on [magmalake](https://magmalake.dev), and
a console that shows how Mojo repos have grown. Everything is Mojo, in
one pixi project: [morca](https://github.com/morca-dev/morca)
pipelines write Iceberg tables, the project's own `morca` schedules them,
and a [flare](https://github.com/ehsanmok/flare) app reads the
tables.

It runs on one Hetzner Cloud server, with its tables in Hetzner Object
Storage: the console is at <https://mojourney.dev>, and morca's UI, with
every run, log and table, at <https://orca.mojourney.dev>. The
[getting-started guide](https://morca.dev/getting-started/) builds it two
ways, with an agent from [PROMPT.md](PROMPT.md) or step by step.

```
GH Archive ──gharchive──▶ gharchive.events ──mojo_repos──▶ mojo.repos ─┬──────────┐
 (daily, 03:00 UTC,         (by day)    │    (sensor on    mojo.checked │          │
                            + .candidates,  │    .candidates)                │          │
                            .repo_hour,     │                                │          │
                            .releases       │                                │          │
  a dista task per hour)                │                               │          │
                                        └──mojo_activity──▶ mojo.activity          │
                                           (sensor on both; mojo.releases          │
                                            a dista task    mojo.activity_repos    │
                                            per day read)        (by month)        │
                            mojo.commits ◀──mojo_history───────────────────────────┤
                            mojo.migrations  (keyed by repository, 50 a run,       │
                            mojo.tags         a dista task per clone)              │
                            mojo.repo_stats ◀──mojo_stats──────────────────────────┘
                              (by month)       (daily 06:00 UTC, GitHub API)
                                   │
                                   └──mojo_embed──▶ mojo.repo_embeddings
                                      (daily 07:00 UTC, reads mojo.repos too;
                                       bge-small on the CPU, changed text only)
                                   │
                                   ▼
                          bin/console (flare)
```

- **`pipelines/gharchive.mojo`**: each day of [GH Archive](https://www.gharchive.org/)
  from 2023-01-01, at 03:00 UTC for the day before, into `gharchive.events`
  (`id`, `type`, `created_at`, `repo`, `actor`, `payload` as JSON text),
  partitioned by day. A day's hours are dista tasks: each streams its
  hour in on a reader thread while it gunzips and parses what has
  arrived, a window at a time, and writes the Parquet files on the worker
  (a 50,000-row file at a time, sorted by repository and type, in 16 MB row
  groups, so an hour in flight takes about 450 MB:
  `tools/hour_memory.mojo` measures it); the step commits each hour's files
  to the events as one append, in order, and a retry skips the hours already
  committed. A new run of a day that has rows (`morca backfill --rerun`)
  replaces them: its first hour's commit removes the day's earlier files.
  While an hour's task parses its events it also builds three small tables'
  rows: `gharchive.candidates` (one row per repository, hour and reason: the
  `detect.scan_event` rules below), `gharchive.repo_hour` (the counts
  `mojo.activity` needs, per repository, actor and hour, of **every**
  repository: about 100K rows an hour, sorted, so a repository found later
  has its whole history without reading events again) and `gharchive.releases`
  (published ReleaseEvents). The step keeps those files and commits each of
  the three tables **once a day**, at the end, with all the hours' files (the
  day's first commit to each replaces the day's earlier files, as for the
  events). That is one snapshot a table instead of 24, which took about 40 s
  of a day's 80. A retry that skips hours of events committed by the failed
  attempt builds their rows again from `gharchive.events` (the code
  gharchive_index uses), and finds the day's index commits if the attempt
  made them, so they aren't made twice. A day with no rows at all for a
  table gets one row for no repository (`repo = ""`), since a snapshot needs
  a data file. `GHARCHIVE_EVENTS=off` keeps the three tables and drops the
  events ("Without the events" below).
- **`pipelines/gharchive_gaps.mojo`**: a sensor on `gharchive.missing_hours`,
  the hours gharchive loaded a day without because the archive had no file
  for them. It looks for each until it appears, then loads the day again
  ("Missing hours" below).
- **`pipelines/gharchive_index.mojo`**: a one-off that fills those three
  tables for days loaded before gharchive wrote them, reading each hour of
  `gharchive.events` once (`morca backfill gharchive_index <days>`).
- **`pipelines/mojo_repos.mojo`**: a sensor on `gharchive.candidates`. For each
  day it reads the candidates (repository names, the `language` of repository
  objects that pull-request and fork payloads embed, commit messages
  naming `.mojo`/`.🔥` files or `mojoproject.toml`) and checks them with
  GitHub (`language: Mojo`, a `pixi.toml` or `mojoproject.toml` naming a
  Mojo package, or the pushed commit's files). Mojo repositories go into
  `mojo.repos` (created, first seen, how found, stars, forks, license,
  default branch, description, size, topics); every answer goes into
  `mojo.checked`, so a repository is asked about once, except that one
  answered `not mojo` is asked again when GitHub's search below gives it
  (at most once a week: a repository can start with a few `.mojo` files
  and become a Mojo one later; if it now is, it goes into `mojo.repos` as
  a new one does). GH Archive's recent
  hours have no push or create events and no `language` in pull requests,
  so each run also adds GitHub's search for the `language:Mojo`
  repositories created that day (and, within a week of today, pushed
  since), whatever their name (`detect.search_candidates`). Forks are left out,
  unless they publish a package on mojo-forge (`mojo.forge_packages`),
  and so is a repository it has under another name (renamed or
  transferred) when its row has GitHub's `repo_id`; one found before ids
  were recorded can be added again, and the console shows the two as one
  (see mojo_stats).
- **`pipelines/mojo_history.mojo`**: keyed by repository (the `repo`
  column of `mojo.repos`, `owner/name`), 50 a run, and a sensor on
  `mojo.repos`: each snapshot mojo_repos commits starts runs for the
  repositories it adds. Each repository is cloned in a
  dista task and its first-parent history read into `mojo.commits` (lines
  and files of Mojo at each commit, the tooling (none, magic, pixi, bazel,
  or a Python build tool that installs Mojo from PyPI: uv, poetry, pdm,
  pip), the packaging (a rattler-build `recipe.yaml`, a conda-build
  `meta.yaml`, or none) and the Mojo version the lock file or manifest
  names), `mojo.migrations` (each change of tooling, packaging or Mojo
  version) and `mojo.tags` (each git tag: the commit, annotated or not, its
  date, and the tooling, packaging and Mojo version at that commit). A repository already in a table isn't written to it
  again; one with a history and no tags is cloned without file contents
  for its tags only, so `morca backfill --rerun mojo_history @all` fills
  `mojo.tags` for repositories read before tags were.
- **`pipelines/mojo_retool.mojo`**: a one-off that re-reads the histories
  mojo_history already read and replaces their rows (mojo_refresh does it
  on its own for the repositories whose head moved; this one reads every
  repository, for when the reader changes: used when `tooling`
  learned `bazel`, a root `MODULE.bazel`/`WORKSPACE`/`BUILD.bazel`, which
  outranks pixi, and again for the Python build tools and `packaging`:
  `morca backfill --rerun mojo_retool @all`).
- **`pipelines/mojo_versions.mojo`**: keyed by repository like mojo_history
  (50 a run, a sensor on `mojo.repos`), for the repositories whose lock file
  and manifest name no Mojo version (early projects, installed with `modular
  install mojo` before magic and pixi: 105 of 211 in 2026-11). Each is
  cloned without file contents and its HEAD read for a version: lock file,
  manifest (also `pyproject.toml`, `requirements.txt`), a version file,
  CI workflows, Dockerfiles and dev containers, README, in that order of
  precedence (`versions.mojo`: `script_version`, `readme_version`,
  `pick_version`); `modular/modular` states its own in `Mojo/pixi.lock`.
  `mojo.repo_versions` has one row each: the version and its source (`lock`,
  `manifest`, `file`, `ci`, `docker`, `readme`, `repo`) and the file, and
  apart from them the release current at the last commit that touched a
  Mojo file (`version_estimate`, source `date`, from the table in
  `mojo_releases.mojo`). Rows are replaced like mojo_retool's, so
  `morca backfill --rerun mojo_versions @all` fills the repositories already
  in the lake and a rerun gives the same rows. The console shows the
  detected version with its source ("24.4, from CI"), `no-manifest` apart
  from `unknown`, and the estimate as "~24.3 by date" (the Overview's donuts
  and `/repos?version=` count it with `?estimate=1`, off by default).
  The same read collects the dependencies HEAD's manifests declare
  (`deps.mojo`: the root `pixi.toml`, `mojoproject.toml`, `pyproject.toml`,
  `requirements*.txt`, and a `recipe.yaml` at the root or in `recipe/`,
  `recipes/`, `conda/`) into `mojo.repo_deps`: a row per dependency
  (`depends`, with its table, kind `conda`/`pypi`/`git`/`url`/`path`, and
  the `owner/name` of a GitHub URL) and per name the repository publishes
  (`provides`: `[package]`, recipe, pyproject or workspace name), replaced
  with its `mojo.repo_versions` row, whose `declared_deps` counts them
  (toolchain left out; null for a row read before dependencies were). The
  console resolves them to census repositories at each build
  (`deps.resolve`: GitHub URL or `owner/name`, then a published package
  name (of several repositories of that name that publish it, the
  dependent's owner's, else the one with the most stars), then a unique
  repository name; by name only a `conda` dependency
  whose name isn't a conda-forge package (`mojo.dep_names`, from
  mojo_stats), or a `pypi` one that a census repository publishes from its
  pyproject, never a `git` one; Modular's own packages never) and shows "Depends on" (Mojo libraries, of the declared
  total) and "Used by" on each repo page, a Used by column in the Repos
  table and "Most depended on" on the Overview. "Used by" counts a
  repository that depends on a fork of the library (`mojo.dep_forks`, from
  mojo_stats), or on a republish of it the census lists (`republishes()` in
  `src/deps.mojo`, such as magmalake/flare_mlake of ehsanmok/flare), as one
  of its dependents, and the repo page and
  `/api/repos/...` give those (`used_by_forks`) and the second degree, the
  repositories that depend on it through its dependents (`second_degree`). To fill them for the
  repositories read before (new ones get them from their first run), after
  deploying the image: `docker exec scheduler morca register` (the step now
  reads and writes `mojo.repo_deps`), then `docker exec scheduler morca
  backfill --rerun mojo_versions @all` (runs of 50; the console picks the
  rows up at its next refresh).
  `tools/head_versions.mojo` tries the readers on named repositories and
  prints the dependency rows.
- **`pipelines/mojo_activity.mojo`**: daily, a sensor on
  `gharchive.repo_hour`, `gharchive.releases`, `mojo.repos` and
  `mojo.repo_stats` (for renamed repositories' new names), no API calls
  and no event bytes. For each day, every repository in
  `mojo.repos`: `mojo.activity` (events, stars as WatchEvents, forks,
  published releases, issues and pull requests opened, pushes, distinct
  actors) and `mojo.releases` (tag, name, published, prerelease), both by
  month. A repository not yet in `mojo.activity_repos` is caught up: the
  run also reads every other day `gharchive.repo_hour` has (from the day the
  repository was created) for it, a dista task a day, so a repository
  found today has its whole history. A run replaces the rows of the
  (repository, day) pairs it computed and keeps the rest, one run at a
  time, so reruns don't duplicate rows.
- **`pipelines/mojo_stats.mojo`**: daily at 06:00 UTC (daily partitions
  from 2026-11-08), one `GET /repos/{owner}/{repo}` per repository in
  `mojo.repos` into `mojo.repo_stats` (stars, forks, open issues, watchers,
  topics, archived, last push, homepage, license, description, size), by
  month of `as_of`, so stars become a time series. A repository that is
  gone, blocked or renamed is a row with that `state`, a renamed or
  transferred one's with its new name (`renamed_to`), and every answer
  with GitHub's `repo_id`. `src/names.mojo` joins a repository's names
  from these rows (the tables stay keyed by the name it was found under):
  the console shows it under its current name, redirects its old
  `/repos/` and `/api/repos/` links, searches and resolves dependencies by
  every name, and mojo_activity counts the events of each name it had. A rate limit is
  waited out by `Retry-After` / `X-RateLimit-Reset`. A rerun of a day
  replaces that day's rows. Then it asks once about each GitHub repository
  that `mojo.repo_deps` names and `mojo.repos` doesn't have, and keeps
  whether it is a fork, its `parent` and its `source` in `mojo.dep_forks`.
  Last it asks anaconda.org (`HEAD /package/conda-forge/<name>`) about each
  `conda` dependency name the console would match to a census repository
  by name, as normalised and as written, and keeps whether conda-forge has
  it in `mojo.dep_names` (asked again after 30 days, an error the next day,
  keeping its last answer): such a name, like `requests` or `sqlite`, is
  conda-forge's package and isn't matched.
- **`pipelines/mojo_issues.mojo`**: daily at 08:00 UTC (daily partitions
  from 2026-11-11), each repository's issues and pull requests from the
  GitHub API into `mojo.issues`, one row each as GitHub had it last. A run
  asks for what changed since the newest `updated_at` it has for the
  repository, or for everything the first time, at most
  `MOJO_ISSUES_MAX_PAGES` (100) pages of 100 a repository and run.
- **`pipelines/activity_watch.mojo`**: daily at 05:15 Pacific, production
  only. It writes nothing: it fails when `mojo.activity`'s newest day is more
  than two days old, so the scheduler's run-failed alert says mojo_activity
  has fallen behind.
- **`pipelines/ballast.mojo`**: dev stack only, run by hand. It holds a set
  amount of memory and cores, to check the memory morca learns to ask for.
- **`pipelines/mojo_forge.mojo`**: daily at 05:30 UTC (daily partitions
  from 2026-12-27), the packages of
  [mojo-forge](https://prefix.dev/channels/mojo-forge), the community
  channel for Mojo packages, from prefix.dev's GraphQL API into
  `mojo.forge_packages`: one row per package and day (latest version,
  summary, when first and last published), so a day's rows are the channel's size.
  `repo` is the GitHub repository whose workflow uploaded the package's
  latest file, from its attestation, not a match by name (`src/forge.mojo`):
  the repo's page links to its packages, and the home page charts the count.
  The chart's days before the first partition count that day's packages by
  when they were first uploaded.
  A rerun of a day replaces its rows. `tests/test_forge.mojo` tests it
  without the network.
- **`pipelines/mojo_embed.mojo`**: daily at 07:00 UTC (daily partitions
  from 2026-11-10), a sentence embedding of each repository's name,
  description and topics into `mojo.repo_embeddings` (384 float32 values,
  L2-normalized, as `binary`; a renamed repository's under its new name), with
  [encoder.mojo](https://github.com/magmalake/encoder.mojo) running
  `BAAI/bge-small-en-v1.5` in the step's process (no Python, no dista). The
  text is `mojo.repos`'s, overridden by the latest `ok` row of
  `mojo.repo_stats`. Only the repositories whose text or model changed are
  embedded again (`input_hash`), so most runs embed a few or none and
  commit nothing. All 1,216 repositories take about 2 s on an M4 and about
  7 s on four arm64 cores. The model isn't in the image: a run downloads
  what `MOJO_EMBED_MODEL` lacks (133 MB) from the stack's asset store
  (`morca assets ls`) or, the first time, from Hugging Face, pinned to a
  revision, and checks each file's hash.
- **`pipelines/mojo_live.mojo`**: hourly partitions (morca `Hourly`), one run
  an hour that polls every 20 minutes until the hour ends: GitHub's GraphQL
  API gives the default-branch heads of 100 repositories a query (1 point),
  and each repository whose head moved gives its latest commits. The new
  ones go to `mojo.live_commits` with the time the poll saw them, the heads
  to `mojo.live_heads`. The console's `/live` page reads the last two days
  of it every minute.
- **`pipelines/mojo_refresh.mojo`**: hourly partitions (morca `Hourly`),
  one run an hour at :30 that keeps the repositories already in the lake up
  to date, with no backfill by hand. A repository is due when its head in
  `mojo.live_heads` isn't the head it was last read for: its row of
  `mojo.refreshed`, or for one without (read only by mojo_history,
  mojo_retool or mojo_versions) the newest commit in `mojo.commits` and the
  `head_sha` of `mojo.repo_versions`. A run reads up to 60 due ones
  (`MOJO_REFRESH_MAX_REPOS`), longest stale first, each with mojo_history's
  `read_history` and mojo_versions' `read_head_version`, and replaces their
  rows in `mojo.commits`, `mojo.migrations`, `mojo.tags`,
  `mojo.contributors`, `mojo.repo_versions` and `mojo.repo_deps` the way
  mojo_retool and mojo_versions do (`src/rewrite.mojo`: each table rewritten
  in one `overwrite`, so no row is duplicated). Every try is a row of
  `mojo.refreshed` (head, time, `ok` or `failed`, failures in a row, the
  error). A repository rests 6 hours after a good read (24 for one over 1
  GB, `MOJO_REFRESH_BIG_KB`, like modular/modular) and after a failure 6
  hours, doubling up to a week, so one that can't be read isn't tried every
  run; one mojo_history hasn't read is left to it, and `MOJO_HISTORY_MAX_KB`
  skips the same repositories. It shares the `mojo_repo_rows` concurrency
  key (morca.toml) with mojo_history, mojo_retool and mojo_versions, so the
  writers of these tables take turns. `src/refresh.mojo` has the selection;
  `tests/test_refresh.mojo` tests it.
- **`pipelines/weekly_digest.mojo`**: weekly partitions (morca `Weekly`,
  ISO weeks from 2026-W46), This Week in Mojo: the modular repo section,
  drafted by a model, and the ecosystem section, counted from the census,
  assembled into an issue that the console publishes for review and
  `kit_broadcast` makes into a draft broadcast in Kit (`src/kit.mojo`), at
  most one per week (`digest.broadcasts`). Between the two sections is a
  spotlight on one community library, never the same one twice
  (`spotlight`, `src/spotlight.mojo`, `digest.spotlights`): the editor's
  queued choice with the highest priority, else the most active library. `modular_week` reads the week's first-parent commits
  of modular/modular from a clone without file contents
  (`src/modularweek.mojo`) and writes them to `digest.modular` as facts: each
  commit under `Mojo/` or `max/` with its product and area (from the paths it
  changed, `src/weekdigest.mojo`), each entry the Mojo and MAX nightly
  changelogs gained over the week, each nightly (its lockfile-pin commit) and
  each release tag. `draft_issue` sends a week's facts to GLM 5.3 on
  Modular Cloud (`src/draft.mojo`), which answers with JSON bullets that each cite the ids
  of the facts they rest on: breaking changes first, renames and other
  related changes grouped into one bullet that says when its list is
  partial, and an entry that changed shown as the words it gained and lost,
  so only the difference reads as news. A bullet citing none is dropped, and the links
  are made from the ids. The prompt, the answer and the Markdown go to
  `digest.drafts`, and the Markdown to `weekly/<week>.md` when
  `WEEKLY_DRAFTS_DIR` is set. `ecosystem_week` counts the week's new
  libraries, the ones with commits (`mojo.commits`), the stars gained and the
  libraries that gained the most (`mojo.repo_stats`' daily counts, Monday to
  Monday), the releases GH Archive has (listed, not counted: it has few) and
  the packages new or updated on mojo-forge (`mojo.forge_packages`)
  (`src/ecosystem.mojo`), as the
  console counts them, a library without a description on GitHub with its
  README's first sentence (`src/readme.mojo`), into `digest.ecosystem`; `draft_issue` puts the two
  sections together as Markdown and HTML (`src/issue.mojo`) in
  `digest.issues`, then what the forum talked about (`forum`,
  `src/forum.mojo`, `digest.forum`), with a Blogs section last when the followed blogs
  published in the week (`digest.blog_posts`, below). Scheduled for Mondays at 04:30 Pacific ("This Week in
  Mojo" below). `tests/test_weekdigest.mojo`, `tests/test_draft.mojo` and
  `tests/test_issue.mojo` test it without git or the network.
- **`pipelines/weekly_preview.mojo`**: daily at 07:30 UTC, the sections of
  the week under way as they stand, for the editor's preview, into
  `digest.sections` (`src/sections.mojo`). It publishes nothing.
- **`pipelines/weekly_publish.mojo`**: weekly partitions, by hand ("Publish
  again" in the editor): the week's text as edited since, around the sections
  its issue went out with, into `digest.editions`; the site shows a week's
  newest issue of that and `digest.issues`, and the week's draft in Kit gets
  it too (`digest.kit_updates`), unless it was edited there, scheduled or sent.
- **`pipelines/blog_feeds.mojo`**: daily partitions from 2026-12-21, at
  04:00 Pacific (half an hour before weekly_digest on Mondays). It reads
  the RSS 2.0 or Atom feed of each blog the editor follows (`src/blog_list.mojo`,
  edited at `/editor/blogs`) and rewrites `digest.blog_posts` (one row per
  post link: blog, title without the blog's name in front, date, description
  as text, first seen, hidden) and `digest.blog_feeds` (each feed and what
  its last read found) (`src/blogs.mojo`). A feed that fails (a 404, a
  timeout, a page that isn't a feed) is logged and recorded as `failed`,
  and the run goes on. `tests/test_blogs.mojo` tests it without the network.
- **`bin/console.mojo`**: an overview (`/`: repos, commits and lines of
  Mojo with their change over 30 days, repos per Mojo version family,
  monthly curves from `mojo.commits`, adoption of the newest version,
  tooling share, the repos rising in stars), the repos by size and age
  (`/repos`, sortable by lines, files or stars with `?sort=`, filterable
  with `?version=1.x` and `?active=1y`; incidental Mojo repos, which
  entered only by a pushed commit (no `language`, manifest, search, or Mojo in
  the name or description) and have fewer than 50 lines of Mojo, are
  left out of it and of the Overview's numbers unless `?incidental=1`:
  `src/incidental.mojo`), search by name, topic or
  description (`/search`); the header's switch, `?forge=1`, keeps those three
  and their JSON to the repos that publish a package on mojo-forge
  (`src/board.mojo` counts both sets), and adds its latest packages;
  the Mojo versions they moved to over time
  (`/migrations`), and a page per repository (`/repos/<owner>/<name>`:
  current stars, forks and topics from the latest `mojo.repo_stats` row,
  stars per month from `mojo.activity`, releases and tags), each also as
  JSON under `/api/` (`/api/overview`, `/api/repos`, `/api/repos?q=`, ...),
  an MCP server for agents at `POST /mcp` (`src/console_mcp.mojo`: Streamable
  HTTP, stateless; read-only tools `search_repos`, `list_repos`, `get_repo`,
  `similar_repos`, `version_adoption` and `overview`, each repo with its
  packages on mojo-forge and the first two with a `forge` filter, and
  `get_more_tools`,
  PostHog's tool for an agent to report a capability the server lacks, which
  reads nothing and only records the report in PostHog; at most
  `MCP_CALLS_PER_MINUTE` tool calls a minute per client, default 60),
  and `/llms.txt`, `/llms-full.txt`, `/sitemap.xml` and `/robots.txt` for
  crawlers and language models, all written from `src/console_pages.mojo`'s
  list of pages (`tests/test_console_routes.mojo` checks it against the
  routes). The repos and
  the overview are computed once and kept in memory; the tables' current
  snapshots are checked every five minutes and everything is read again
  only when one moved.
- **`src/`**: the tables (`lake.mojo`), the JSON scanner, HTTP, detection, git history, and `versions.mojo`, which orders Mojo versions
  across Modular's renumbering (24.x, 25.x, 0.25.x, 0.26.x, 1.x);
  `tests/test_versions.mojo` tests that order. `activity.mojo` counts a
  day's events, `stats.mojo` reads GitHub's repository JSON, and
  `replace.mojo` replaces a table's rows by partition. `overview.mojo` computes the
  Overview's numbers, `listing.mojo` the Repos table's sorting and filters,
  and `charts.mojo` draws the SVG charts.
- **`tools/drop_run.mojo`**: removes the rows one morca run appended to one
  partition (how 2026-10-13, loaded twice before gharchive replaced a
  rerun's day, was repaired).

What the magmalake libraries were missing while this was built is tracked as
GitHub issues in each library's repository (morca, iceberg.mojo,
dista.mojo, json_mlake, flare_mlake, deflate.mojo, threads.mojo, and mojoshelf);
the census's own open work is in [this repository's issues](https://github.com/mojourney/census/issues).

## Run it locally

[Develop locally](https://morca.dev/getting-started/develop) on morca.dev
covers this section with timings, what needs the network, and how to try a
change to morca, iceberg or parquet in the census before it is released. It
builds for macOS arm64 and linux-aarch64 (`pixi.toml`'s platforms); there is
no linux-64 build. The first `pixi run build` compiles every dependency and
takes about nine minutes and 19 GB under `.pixi` (`.pixi/bld`, 18 GB of it, is
build scratch).

You need [pixi](https://pixi.sh) and the mojoshelf CLI (`pixi global install
--channel https://mojoshelf.org/channel mojoshelf`). Build inside the pixi
environment; the built binaries also run from a plain shell (since
zstd-mojo 0.1.5 they find their shared libraries without `CONDA_PREFIX`),
though Postgres and `git` come from the pixi environment.

```sh
pixi run build      # build/console, build/{gharchive,mojo_repos,...} (links to one binary), build/morca (a link to morca-mojo's)
pixi run build-gharchive   # one program alone (build-console, build-mojo-stats...)
pixi run test       # version ordering, history and tag parsing, events, activity, GitHub stats
```

### The console on the deployed data

The quickest way to try a console change: build it and point it at the
warehouse the server's pipelines write. It only reads. The bucket is
private, so put its S3 key in the environment first (`AWS_ACCESS_KEY_ID` and
`AWS_SECRET_ACCESS_KEY`):

```sh
pixi run build-console
export AWS_REGION=nbg1 AWS_ENDPOINT_URL_S3=https://nbg1.your-objectstorage.com
MORCA_WAREHOUSE=s3://census-mlake-dev/warehouse PORT=8080 pixi run ./build/console
```

### The pipelines on their own

`pixi run test-daily` (network, three hours of GH Archive, about 50 seconds)
checks gharchive's day commits against a gharchive that commits an hour at a
time, through a failed-and-retried step and a rerun, and the same with
`GHARCHIVE_EVENTS=off` (`scripts/test-daily.sh`).
It needs that older build as `build/gharchive-main`, and `origin/main` no
longer is one (it already commits daily, and the check fails with "old
gharchive.candidates: not three snapshots"). Build the commit before the
change:

```sh
mkdir -p build/main-src && git archive 8922605~1 | tar -x -C build/main-src
pixi run mojo build -I build/main-src/src build/main-src/pipelines/gharchive.mojo -o build/gharchive-main
pixi run test-daily
```

No database needed; `GHARCHIVE_HOURS` keeps the download to two hourly files
(about 100 MB each):

```sh
export MORCA_WAREHOUSE=$PWD/build/warehouse
GHARCHIVE_HOURS=15,17 pixi run ./build/gharchive run --partitions 2024-06-12
pixi run ./build/mojo_repos run --partitions 2024-06-12
MOJO_HISTORY_MAX_KB=100000 pixi run ./build/mojo_history run --partitions @all
pixi run ./build/mojo_activity run --partitions 2024-06-12
pixi run ./build/mojo_versions run --partitions @all
pixi run ./build/mojo_stats run --partitions $(date +%F)   # GITHUB_TOKEN helps
pixi run ./build/mojo_forge run --partitions $(date -u +%F)
pixi run ./build/mojo_embed run --partitions $(date +%F)   # downloads the model once
PORT=8080 pixi run ./build/console      # http://127.0.0.1:8080
```

mojo_stats takes today's date: its partitions start on 2026-11-01, and a
date before that is refused. Without a token mojo_repos checks 25 candidates
a run (1000 with `GITHUB_TOKEN`). The whole sequence takes about 40 seconds
once the download is under way.

### This Week in Mojo

On the server, weekly_digest runs on Mondays at 04:30 Pacific for the week
that ended, so the issue is on the site by about 05:05. Each issue is served at `/weekly/<week>` and in the RSS feed
`/weekly/feed.xml` (one item per week, the newest issue of it, its HTML in
`content:encoded`). The newsletter is sent from Kit (kit.com), on its free
plan: the run's last step, `kit_broadcast`, makes the issue of the week that
just ended a draft broadcast through Kit's API (`KIT_API_KEY`, the
`orca/kit-api-key` secret, production only), to all subscribers, not sent,
and an editor reviews it and sends it from Kit. Each week gets one draft at
most: the step makes none for a week that has a row in `digest.broadcasts`
or a broadcast in Kit with the issue's subject (which it then records), and
none for weeks older than the last one, so a backfill makes none. An edit
made in Kit doesn't come back to the site, and a week run again adds a newer
issue to the site but leaves Kit's draft as it was ("Publish again" in the
editor updates it, below). To redo a week's draft,
delete it in Kit and the week's row in `digest.broadcasts`, then run the
week again.

The issue's own words are written by hand too. On the console,
`/editor/weekly` (behind the same login as the Spotlight pages below) opens
the week to work on: Markdown around placeholders, each a line of its own
(`{{intro}}`, `{{mojo}}`, `{{max}}`, `{{nightlies}}`, `{{spotlight}}`,
`{{ecosystem}}`, `{{forge}}`, `{{blogs}}`). Monday's run puts each section
where its placeholder is and publishes every other line as written, on the
site and in Kit's draft. Move a placeholder to move its section, delete it to
leave the section out; a week without a text gets them all in that order.
Each night weekly_preview makes the sections of the week so far, and the
page's preview shows the text around them. "Make it mine" puts a section in
the text in place of its line, to edit; from then on it is the editor's, and
no run changes it. After Monday's run, "Save and publish again" starts
weekly_publish, which puts the edited text on the site, around the sections
as they were published, and in Kit's draft. A draft edited in Kit, scheduled
or sent is left as it is, and the page says so. A text is a
JSON file beside the spotlight queue (`s3://<bucket>/editor/issues/<week>.json`,
`src/issue_text.mojo`).

The Spotlight can be chosen and written by hand. On the console,
`/editor/spotlights` (and a Spotlight link on each library's page, shown
once you have logged in) needs a morca UI login, the one for
orca.mojourney.dev: the console checks it with the stack's UI. On a
library's page in the editor you can draft its text with GLM 5.3 (a minute
or so, from its last seven days and README), edit it, and save it to the
queue with a priority; the queue page orders the entries and changes their
priorities. Each Monday's run takes the queued entry with the highest
priority (equal ones, the one saved first) whose library hasn't been a
spotlight, and uses its text as saved; priority 0 parks an entry. The line
under the text (links, stars, forks, age, license) is added from the census,
so leave those out of it. With nothing left in the queue the run picks and
writes one itself. The queue is one JSON file per library beside the warehouse
(`s3://<bucket>/editor/spotlights/`, `src/spotlight_queue.mojo`).

Before the blogs comes "On the forum" (`{{forum}}`): up to eight threads that
had posts on forum.modular.com in the week, each with a sentence or two by GLM
5.3 on what it was about. The step reads the week's posts from the forum's
public `/posts.json`, without the Nightly category; the titles, links and
counts are the forum's, and a line that names no thread of the week or has a
URL in it is dropped. If the forum or the model fails, the issue goes out
without the section. A text saved before this section existed has no
`{{forum}}` line: add one to have it.

The issue ends with a Blogs section: the posts the followed blogs published
in the week (Monday to Sunday UTC, as the rest of the issue), grouped by
blog, each title linking to the post with its description cut to about 220
characters (left out when it only repeats the title, as Modular's do). A
week without posts has no section. blog_feeds reads the feeds daily at
04:00 Pacific into `digest.blog_posts`; the blogs are Modular's
(`https://www.modular.com/blog/rss.xml`) and morca's
(`https://morca.dev/blog/rss.xml`) until the editor changes the list. On
the console, `/editor/blogs`, behind the same login as the Spotlight
pages, lists the feeds with what their last read found and adds, pauses,
resumes or removes one (a paused feed isn't read and keeps its posts; a
removed one's posts leave the issue), and lists the 60 newest posts, each
of which can be hidden from the issue. A new feed's posts come with the
next run, or at once with `morca backfill blog_feeds <today>`. The list
and the hidden posts are two JSON files beside the spotlight queue
(`s3://<bucket>/editor/blogs/feeds.json` and `hidden.json`,
`src/blog_list.mojo`); weekly_digest reads the hidden ones itself, so a
post hidden on Sunday is left out on Monday.

By hand, weekly_digest drafts one or more weeks. It needs a Modular Cloud API key (console.modular.com); the clone of modular/modular (about
100 MB without file contents) is kept in `WEEKLY_WORKDIR` and only fetched
into on later runs:

```sh
export MORCA_WAREHOUSE=$PWD/build/warehouse MODULAR_API_KEY=...
pixi run ./build/blog_feeds run --partitions $(date +%F)   # the Blogs section's posts
WEEKLY_DRAFTS_DIR=weekly pixi run ./build/weekly_digest run --partitions 2026-W46..2026-W49
```

In a Claude Code cloud session, where `MODULAR_API_KEY` may not reach
commands, set the key as `CENSUS_MODULAR_API_KEY` instead.

A week that hasn't ended is refused. Each week's draft is a request of about
12,000 to 23,000 tokens in and 6,000 to 9,500 out (2026-W46..W49), most of
them reasoning, five to seven cents, and takes about a minute. Without the key, `modular_week`
still writes `digest.modular` and the run fails at `draft_issue`;
`weekly_digest resume <run>` drafts once the key is set, without reading
git again.

### Timeouts and retries

A GH Archive hour download and a git clone each have a deadline, and a
transient failure is tried again with exponential backoff and jitter (1 s,
2 s, 4 s ... up to 30 s, each between half and all of that; a 429's or 503's
`Retry-After` instead). Each retry prints a `retry:` line in the worker's
log. A download that stops mid-body resumes from the byte it stopped at
(`Range`). A 404 (an hour not yet published, or one that never was: "Missing
hours" below) and a repository that is gone
or private are not retried; a repository whose clone still fails is logged
as failed for that run, and mojo_versions keeps its old row. The settings,
all in the environment (morca.toml's `env`):

| Variable | Default | What it bounds |
|---|---|---|
| `GHARCHIVE_CONNECT_SECONDS` | 20 | the TCP connect and TLS handshake of one request |
| `GHARCHIVE_IDLE_SECONDS` | 30 | silence on a connection: a stalled read fails after it |
| `GHARCHIVE_TIMEOUT_SECONDS` | 900 | an hour's download, every try and wait included (not the time the decoder holds it back) |
| `GHARCHIVE_RETRIES` | 4 | retries after the first try |
| `GHARCHIVE_MISSING_AFTER_HOURS` | 48 | a 404 for an hour that ended longer ago than this is a gap even when no later hour is published: with `GHARCHIVE_EVENTS=off` the day is loaded without it (#77) |
| `GHARCHIVE_GAP_DAYS` | 14 | how long after it ended gharchive_gaps looks for a missing hour |
| `GHARCHIVE_OPENDIGGER_FROM` | unset | the first day (`YYYY-MM-DD`) read from OpenDigger's archive instead of GH Archive; needs `GHARCHIVE_EVENTS=off` |
| `GIT_TIMEOUT_SECONDS` | 600 | one clone (or a blobless clone's `git show`): its process group is killed after it |
| `GIT_RETRIES` | 3 | retries of a clone after the first try |
| `GIT_LOW_SPEED_LIMIT`, `GIT_LOW_SPEED_SECONDS` | 1000, 60 | git's own stall detector (`http.lowSpeedLimit`, `http.lowSpeedTime`): under 1000 B/s for 60 s aborts the transfer |

`tests/test_fetch.mojo` checks them against a local server that stalls,
fails and cuts connections (`tests/http_faults.py`, which needs `python3`).

### Missing hours

The archive sometimes never publishes an hour. With `GHARCHIVE_EVENTS=off`
gharchive goes on without it when the archive has one of the next three
hours, or when the hour ended more than `GHARCHIVE_MISSING_AFTER_HOURS` ago,
and records it in `gharchive.missing_hours` (`day`, `hour`, `url`,
`missed_at`). Otherwise the file may only be late, and the
day fails and is retried; so does a day with more than three recent hours
missing.

`pipelines/gharchive_gaps.mojo`, a sensor on that table, then looks for the
file every 6 hours for two days and daily after that. When every missing hour
of the day is there it loads the whole day again, and after
`GHARCHIVE_GAP_DAYS` it gives up; `gharchive.settled_hours` gets a row per hour
either way (`filled`, `gave_up`). Until then the day's counts are low by that
hour. A run that waits is `deferred`, which isn't a
failure; to look at once, resume it in the UI. `scripts/test-gaps.sh` runs all
of this against a small archive on this machine.

### Without the events

`gharchive.events` is about 1.1 GB a day, 97% of the bucket, and only
gharchive_index reads it. `GHARCHIVE_EVENTS=off` (default `on`) stops
writing it: each hour's task parses the hour into the rows of
`gharchive.candidates`, `gharchive.repo_hour` and `gharchive.releases` only,
from the same parse as with the events on, so those rows are the same, byte
for byte (`tests/test_eventsoff.mojo` runs one hour both ways and compares
the files; `scripts/test-daily.sh` compares three real hours). Nothing is
written to `gharchive.events`, and the table isn't created if it is missing.

- An hour in flight takes about 200 MB instead of about 450 MB: no
  rows, no Parquet row groups, no zstd contexts (`eventrows.HOUR_INDEX_MEMORY_MB`,
  `tools/hour_memory.mojo ... noevents`).
- Retries: the index tables are still committed once a day, and a retry
  still finds those commits (`find_commit` on each of them) rather than
  committing twice. With no hourly commits to skip, a retry before the
  index commits downloads every hour again, and one after them downloads
  nothing.
- A rerun of a day loaded with the events on replaces its index rows and
  leaves its events where they are.
- The step still declares `gharchive.events` in `writes=`: a declared write
  that isn't made fails nothing, and the declaration is part of the
  pipeline's registry hash, so the hash, and which runs count as done, is
  the same whichever way it is set.
- What reads `gharchive.events` gets no new days: gharchive_index (paused;
  it has nothing to do for a day without events) and the tools
  (`dump_index gharchive.events`, `events_digest`, `compare_activity`,
  `drop_run`). The console's count of loaded days (`model.read_days`)
  counts the days named by the snapshots of the events or of
  `gharchive.repo_hour`, which gharchive commits either way.

It is off on the server: `morca.toml` sets it in gharchive's `env`.

### The morca way: Postgres, the scheduler and the UI

A Postgres that lasts between sessions, under `build/` (from conda-forge's
`postgresql`, in `pixi.toml`):

```sh
pixi run initdb -D build/pg --auth=trust --username=postgres -E UTF8 --locale=C
pixi run pg_ctl -D build/pg -l build/pg.log -o "-k $PWD/build -c listen_addresses=" -w start
pixi run createdb -h "$PWD/build" -U postgres orca
```

`scripts/env.sh` sets `MORCA_DATABASE_URL` to it, the warehouse and logs
under `build/`, `GHARCHIVE_HOURS=15,17`, `MOJO_HISTORY_MAX_KB=100000` (skips
modular/modular, which is over a gigabyte) and a 10-second sense interval.
Register the pipelines **before** loading data (a sensor only counts
snapshots made after it is registered; if you ran the pipelines on their own
above, delete `build/warehouse` first), then backfill one day:

```sh
pixi shell
. scripts/env.sh
for p in gharchive mojo_repos mojo_history mojo_activity mojo_stats; do ./build/morca locate build/$p --root .; done
./build/morca register --no-config ./build/gharchive ./build/mojo_repos ./build/mojo_history ./build/mojo_activity ./build/mojo_stats
./build/morca scheduler &                 # fires, senses, starts runs
./build/morca ui &                        # http://127.0.0.1:8270
./build/morca backfill gharchive 2024-06-12
```

`--no-config` leaves out `morca.toml`, which has the server's settings: with it,
gharchive would fill every day since 2023.

The scheduler then runs gharchive for the day, which starts mojo_repos for
the same day (sensor), whose snapshot of `mojo.repos` starts mojo_history
for the repositories it added (keyed sensor). Watch it in the UI or in
`build/logs/<pipeline>/<run>/`. If port 8270 is taken (another morca UI),
start the UI with `MORCA_UI_ADDR=127.0.0.1:8275`. `./build/morca lineage
mojo.commits` traces the histories back to the `gharchive.events` snapshot
and run they came from.
`scripts/with-postgres.sh` (from morca) runs a command against a throwaway
server instead.

Without a token, GitHub allows 60 API requests an hour, and mojo_repos
spends one to three per candidate; a day with more candidates than that
leaves the rest as `unchecked` in `mojo.checked`, and the next run checks
them first. To check them for that day once the limit has reset (an hour
later), re-run the day, which already succeeded:

```sh
./build/morca backfill --rerun --allow-append mojo_repos 2024-06-12
```

Set `GITHUB_TOKEN` to lift the limit. Stop everything with
`kill` on the scheduler's and UI's PIDs and `pg_ctl -D build/pg stop`.

### Registering on the server

`morca.toml` at the repository root says how each scheduled pipeline runs
(`max_runs`, fills, `DISTA_WORKER_SLOTS`, secrets), each setting with a
comment. `Dockerfile.morca` puts it in the image at `/opt/morca/morca.toml`
(`MORCA_CONFIG`), next to the pipelines (`MORCA_PIPELINES_DIR`), so on the
server registering is `docker exec scheduler morca register`, which a deploy
that replaces the scheduler does by itself. To change a setting: edit
`morca.toml`, merge, and deploy the new image. `mojo_retool` has no schedule and runs only by hand, but it is in the file too, so registering keeps it available for a release's upgrade steps (`upgrade.toml`). `mojo_refresh` is in it with the others: registering it is all it needs, and from then on it reads, an hour at a time, every repository whose head moved, the backlog first.

### Releasing, and the dev stack

morca's [dev stack](https://github.com/morca-dev/morca/blob/main/docs/hetzner.md#a-dev-stack)
is a second, smaller server for trying a release or a deploy-script change
before production. Its settings are `morca.toml` with the stack's
[overlay](https://github.com/morca-dev/morca/blob/main/docs/hetzner.md#a-stacks-overlay)
on it, a small file kept with the stack's own settings: the same pipelines,
without the backfill from 2023 or the keys only production has. CI registers
`morca.toml` alone and with an overlay like it (`tests/morca.overlay.toml`).

Its server exists only while a release is being tried. A release's image is
built from its tag (`ghcr.io/mojourney/census:X.Y.Z`), checked on the dev stack
and then promoted to production: [docs/releasing.md](docs/releasing.md) has the
steps, and how to ship a commit without a release. A push to `dev` builds
`ghcr.io/mojourney/census:<short sha>` and `:dev`; main builds no image. To try
a morca commit, pin it on `dev` (`morca-mojo = { git = ..., rev = "<sha>" }` in
`pixi.toml`, then `pixi lock`) and push.

### A second machine

The git-heavy pipelines, mojo_history, mojo_versions and mojo_activity, can run
on a second machine as a morca remote worker, while the CAX21 keeps the
scheduler, the UI, Postgres, the site, gharchive's fill, mojo_repos and
mojo_stats. The worker holds no database credentials and needs only outbound
HTTPS to the UI and to the bucket, no inbound ports. The census ran it on
"bgent", an Apple-silicon Mac running Docker: arm64 like the CAX21, so the same
image. (morca's [docs/workers.md](https://github.com/morca-dev/morca/blob/main/docs/workers.md)
and the [Workers page](https://morca.dev/docs/workers) cover the
general case.) It did that while gharchive's
backfill had the CAX21's cores; since 2026-11-09 they run on the server
again, and this section is how to move them back.

On the server, a token for the pool, printed once (copy it to the worker
machine as `worker-token`):

```sh
docker exec scheduler morca worker-token create --pool bgent --label bgent
```

Place the three pipelines on the pool in `morca.toml`, then deploy and register
again as in [Registering on the server](#registering-on-the-server):

```toml
[pipelines.mojo_history]
placement = "worker:bgent"
env = { DISTA_WORKER_SLOTS = "3" }
```

(the same for mojo_versions and mojo_activity). Until a worker is running their
runs wait, queued, "waiting for a worker of pool bgent".

On the worker, put the token in a Docker volume. Docker Desktop's VM may not
see a file bind-mounted from under `~/.config`: the mount shows up as an empty
directory.

```sh
docker run --rm -i --entrypoint sh -v orca-worker-secrets:/s ghcr.io/mojourney/census:<tag> \
  -c 'cat > /s/token && chmod 600 /s/token' < worker-token
```

Then the worker, with `s3.env` holding the bucket's `AWS_ACCESS_KEY_ID` and
`AWS_SECRET_ACCESS_KEY`:

```sh
docker run -d --name orca-worker --restart always \
  --env-file s3.env -v orca-worker-secrets:/etc/orca/w:ro \
  -e MORCA_WAREHOUSE=s3://census-mlake-dev/warehouse -e MORCA_LOGS=s3://census-mlake-dev/logs \
  -e AWS_REGION=nbg1 -e AWS_ENDPOINT_URL_S3=https://nbg1.your-objectstorage.com \
  -e MOJO_HISTORY_WORKDIR=/work/clones -v census-work:/work \
  ghcr.io/mojourney/census:<tag> worker --pool bgent --max-runs 3 --remote https://orca.mojourney.dev --token-file /etc/orca/w/token
```

`--max-runs 3` lets the three pipelines run at once; the worker admits runs
against its own host (its log says, for example, "grants up to 8 CPUs and
11421 MB", less `MORCA_RESERVE_CPUS` and `MORCA_RESERVE_MEMORY_MB`).
`MOJO_HISTORY_WORKDIR` keeps the clones on a volume. Check it in Ops › Pools
(`/api/pools`): heartbeat, CPUs and memory.

Limits: the worker must run the server's image tag, so deploy the server first
and then restart the worker on the same tag; and a
pipeline that needs secrets needs `MORCA_SECRET_FETCH` on the worker (these
three need none: mojo_history uses no token, and mojo_stats stays on the
server). `MORCA_WORKER_ADDR` serves the worker API on
a listener of its own, so slow page renders don't delay workers.

### Edge caching

The console answers pages and JSON with `Cache-Control: public, max-age=60,
s-maxage=1800, stale-while-revalidate=60, stale-if-error=86400` (the
warming-up page, `/checks` and any answer but a 200 with `no-store`): a
minute in the browser, 30 minutes at Cloudflare, the refresher's period.
Cloudflare may then serve its copy for a minute while it refetches, and for
a day while the console can't answer, so a deploy's restart (connection
refused, then the warming-up 503) shows readers the last page, not an error.
The README badges (`/badge/...`) say an hour instead, for GitHub's image proxy too, and five minutes for a repo the census doesn't have.
Only pages someone has fetched recently at that edge have a copy. The tunnel's
traffic goes through Cloudflare's proxy, but by default Cloudflare caches only
static file types, never HTML (`cf-cache-status: DYNAMIC`), so mojourney.dev
needs a cache rule: Caching → Cache Rules → hostname equals `mojourney.dev`,
Cache eligibility "Eligible for cache", Edge TTL "Use cache-control header if
present", and Caching → Configuration → Browser Cache TTL "Respect Existing
Headers" (its default, 4 hours, overrides the minute). Or with the API, a
token with Cache Rules: Edit on the zone and the zone ID from its Overview
page: `PUT /client/v4/zones/<zone>/rulesets/phases/http_request_cache_settings/entrypoint`
with one rule, expression `(http.host eq "mojourney.dev")`, action
`set_cache_settings`, `{"cache": true, "edge_ttl": {"mode": "respect_origin"}}`.
Check with two GETs (`curl -s -D - -o /dev/null https://mojourney.dev/ | grep
cf-cache`: `MISS`, then `HIT`; HEAD requests aren't a reliable test). PostHog keeps working: the snippet runs in
the browser, and the `mojourney-ph` Worker serves `/ph` ahead of the cache.
Don't add the rule for orca.mojourney.dev: its pages are live and some are
behind a login.

### robots.txt

mojourney.dev's robots.txt has Cloudflare's managed content signals
(Security → Settings → "Instruct AI bot traffic with robots.txt"). Cloudflare
puts them in front of the origin's file, so the console's `/robots.txt`
(`User-agent: *`, `Allow: /` and the `Sitemap:` line) shows below them; it
needs no Cloudflare change. Check with `curl -s https://mojourney.dev/robots.txt | tail -3`.
If the managed setting were off, the console's file is served alone.

### Publishing the MCP server

`/ai` tells people how to add `/mcp` to their agent. The server is also listed
in the [MCP Registry](https://registry.modelcontextprotocol.io) as
`dev.mojourney/census`, from `server.json`. The registry checks that we own
mojourney.dev by fetching `/.well-known/mcp-registry-auth`, which the console
serves (`REGISTRY_AUTH` in `src/console_ai_page.mojo`). The matching Ed25519
private key is not in the repo; it is at `~/.config/mojourney/mcp-registry-key.pem`
on the Mac.

The entry only says where the server is (its title, description, website and
the `/mcp` URL), and agents that find it there connect to that URL, which
serves whatever is deployed. So an ordinary release leaves `server.json` alone
and publishes nothing; the registry's `version` then trails the census's,
which changes nothing for anyone. Publish only when the entry itself changes:
in the PR that changes it, set `version` in `server.json` to the census
release that will carry it (the registry takes each version once), and after
that release is deployed (OpenSSL 3, `brew install mcp-publisher`):

```sh
KEY=~/.config/mojourney/mcp-registry-key.pem
MCP_PRIVATE_KEY="$(/opt/homebrew/opt/openssl@3/bin/openssl pkey -in $KEY -noout -text | sed -n '/priv:/,/pub:/p' | sed '1d;$d' | tr -d ' :\n')" \
  mcp-publisher login http --domain mojourney.dev
mcp-publisher publish
```

### Analytics

With `POSTHOG_KEY` set to a PostHog project key (`phc_...`, a public
client-side key), every console page's `<head>` loads PostHog the way the
magmalake.dev website does: `array.js` and the events go through `/ph` on
the page's own origin, with memory-only persistence (no cookies, no
`localStorage`, so no consent banner), and `site: "mojourney"` registered on
every event (morca's UI sends `site: "morca"`), so one PostHog project can hold
both sites. If the key is unset or not a `phc_` key, the snippet is left out
(`src/analytics.mojo`). With the same key, the console also sends PostHog the
MCP Analytics events of `/mcp` (`$mcp_tool_call`, `$mcp_tools_list`,
`$mcp_initialize`, and `$mcp_missing_capability` for a `get_more_tools`
report, its text cut to 2,048 characters, for the "Missing capabilities" page) from the server, batched every 10 s by a thread of its own, with a daily-salted hash of the client's IP as
its id and no IP or person profile (`src/mcp_events.mojo`). The console doesn't serve `/ph`: on mojourney.dev
the `mojourney-ph` Cloudflare Worker in magmalake/magmalake.org does
(`npx wrangler deploy -c worker/mojourney-ph/wrangler.jsonc`).

On the server the console is a morca-stack app: `[apps.console]` in
`morca.toml` has its `POSTHOG_KEY`, so a change to it ships with the image.
morca's own UI takes the key from `POSTHOG_KEY` in the stack's `hetzner.env`.
Locally: `POSTHOG_KEY=phc_... PORT=8080 pixi run ./build/console`.

### What a local run produced

On 2024-06-12, hours 15 and 17: 476,227 events (154 MB of Parquet), 23
candidates, 4 Mojo repositories (NuMojo, Mojonet, mojo-flx and
modular/modular, which was skipped for size), 3 histories read, 372
commits and 27 migrations. [docs/first-local-run.md](docs/first-local-run.md)
has the run as the scheduler did it, on morca 0.3.1.

## Table history

Every table keeps thirty days of snapshots (morca's default) and
`gharchive.events` a week (`lake.events_properties`, 168 hourly commits);
each commit deletes the metadata files beyond the last hundred. The
scheduler expires every table by that policy once a day through
`morca_maintain` (morca-mojo's; `pixi run build` links it beside
`build/morca`), keeping whatever a run that can still resume read or
committed, and the last run's snapshots. By hand:

```
./build/morca expire gharchive.events --older-than 7d --dry-run --report
./build/morca expire --all          # each table by its own policy
```

Stars and forks in `mojo.repos` are as of the day a repository was found;
`mojo.repo_stats` has them day by day from 2026-11-08, and `mojo.activity` day
by day from GH Archive.
