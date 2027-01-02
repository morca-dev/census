# Changelog

The fragments in [changes/](changes/README.md) are written here at each
release.

## 1.53.2 - 2027-01-02

- **Morca 0.58.0**: the image is now built, tested and released by morca's shared CI workflows; nothing changes in how the census runs (#375).

## 1.53.1 - 2026-12-31

- **Morca 0.57.1**: TLS to the object store comes from the `tls` package, so a server that closes a connection during a request is an error and no longer ends the process (#372).

## 1.53.0 - 2026-12-31

- **Forge packages in search and the MCP tools**: `/api/search`, `/api/repos` and the MCP tools give each repo's mojo-forge packages, and `search_repos` and `list_repos` take `forge` to keep only the repos that have one (#370).

## 1.52.0 - 2026-12-31

- **One `morca.toml`**: what beta and the lab stack run differently is an overlay in ops-secrets, in place of `morca.dev.toml` and `morca.lab.toml`. Production's settings don't change. (#364)

- **Built on morca's runtime image**: the image takes `morca`, `morca_maintain`, git, the CA certificates and `llvm-symbolizer` from `ghcr.io/morca-dev/morca-runtime`, and is distroless. The census builds only its console and pipelines. (#365)

- **This Week in Mojo has an "On the forum" section**: up to eight threads from forum.modular.com, each with a short summary. An issue text saved earlier needs a `{{forum}}` line to have it. (#366)

## 1.51.0 - 2026-12-30

- **The embedding model comes from the stack's asset store** (`morca assets ls`), on morca 0.56.0: the first run after the deploy downloads it from Hugging Face once more, and the console shares that copy with deploy tools 0.39.4 or later. (#362)

## 1.50.0 - 2026-12-29

- **A Forge view**: the header's switch, or `?forge=1`, shows the home page, Repos
  and Search for only the repos that publish a package on mojo-forge. (#359)

- **Forks on mojo-forge**: a fork that publishes a package there now counts, such
  as magmalake/postgres.mojo. (#360)

## 1.49.0 - 2026-12-28

- **The home page's mojo-forge card opens the channel**: click anywhere on it to
  go to [mojo-forge on prefix.dev](https://prefix.dev/channels/mojo-forge). (#357)

## 1.48.2 - 2026-12-28

- **The census moved to github.com/mojourney/census**: its images are now
  `ghcr.io/mojourney/census`, so set `MORCA_IMAGE` to that before deploying. (#355)

## 1.48.1 - 2026-12-28

- **The newsletter's MAX changelog links work again.** Modular moved the page to [max.modular.com/releases/nightly](https://max.modular.com/releases/nightly/); new issues link it there, and the site corrects the past ones.
  (#353)

## 1.48.0 - 2026-12-28

- **Issue summaries without Markdown marks.** The home page card, the feed and the email preview no longer show the `*` and backticks of the first paragraph's italics and code.
  (#350)

- **The week's newsletter, ahead of time and after the fact.** The editor previews the week's real sections, made each night by the new weekly_preview (up to 11 cents a night), can take one over as their own text, and can publish an edited issue again, which updates the site and an untouched Kit draft (weekly_publish).
  (#351)

## 1.47.1 - 2026-12-28

- **Morca 0.54.1, dista 0.10.1 and iceberg 0.18.3**, which use [ehsanmok/sqlite](https://github.com/ehsanmok/sqlite) instead of our fork of it (#349).

## 1.47.0 - 2026-12-27

- **A shorter top on the home page**: what the census is and its coverage moved into the "?" beside the title, so the Growth charts start higher. (#343)

- **Loaded GH Archive days are counted from the data**, not from table snapshots, which expire while the data stays, so the home page's coverage no longer shrinks. (#344)

- **Write This Week in Mojo around its sections**: `/editor/weekly` holds the editor's text for a week, with placeholders such as `{{mojo}}` that weekly_digest fills in; a week without a text is assembled as before. Issues can use `**bold**` and `*italics*`. (#345)

## 1.46.0 - 2026-12-27

- **C declarations come from `libc`.** The census calls C through the shared [`libc`](https://github.com/magmalake/libc.mojo) package, and pins the Morca, dista and library revisions that do too (#340).

- **Growth and Rising come first on the home page**, ahead of the Mojo versions and categories, and the mojo-forge chart leads Growth and reaches back to the first upload, 2026-12-18. (#341)
- **A `mojo_versions` run alone now refreshes the console**: it watches `mojo.repo_versions` and `mojo.repo_deps` too, so new dependency links show at its next look instead of when another table changes. (#341)

## 1.45.0 - 2026-12-27

- **No libcurl in the image.** S3 and HTTP requests run on objectstore's own transport (evloop and OpenSSL), which reads no proxy variables (#333).

- **Depends on / Used by follow mojo-forge**: a repo that lists the mojo-forge channel and depends on one of its packages is now linked to the repo that published it, also when conda-forge has a package of the same name. (#337)

**After deploying** (deploy.sh shows these and runs the commands):

- Repos already read have no channels in mojo.repo_deps yet, so their mojo-forge dependencies aren't linked: read them again with morca backfill --rerun mojo_versions @all.

## 1.44.0 - 2026-12-27

- **git in the image has its own libcurl.** Clones and fetches over HTTPS no longer use the pixi environment's libcurl, and the image keeps libbrotlienc for brotli-mojo 0.3.0 (#332).

- **mojo-forge packages**: a new daily pipeline, mojo_forge, records every package of the mojo-forge channel in the new table `mojo.forge_packages`; the home page charts how many there are, and the page of a repo that publishes some links to them. (#334)

- **A Forge section in This Week in Mojo**: each issue lists the packages new and updated on mojo-forge that week, in place of the Mojo versions repos moved to. (#335)

**After deploying** (deploy.sh shows these and runs the commands):

- mojo_forge (new) runs daily at 05:30 UTC; the Forge section of the next weekly issue needs a run from Sunday or later (UTC): morca backfill mojo_forge <today, UTC>.

## 1.43.0 - 2026-12-25

- **An hour the archive never published no longer stops gharchive**: the day loads without it, the hour is recorded in `gharchive.missing_hours`, and the new gharchive_gaps loads the day again if it appears. (#324)

- **Resuming a cancelled run after an expiry no longer commits its data twice**: morca 0.53.0 keeps such a run's snapshots for 30 days; also iceberg 0.17.0, and at least 8 MB of stack for every thread. (#325)

- **"How it works" describes the census as it runs now**: every pipeline on the one server, the ones it left out, and links to morca.dev and magmalake.dev in place of mlake.dev. (#328)

## 1.42.0 - 2026-12-23

- **The home page links to the latest This Week in Mojo**, and the growth charts show the last 3 months, the last 12 (the default) or all of them. (#320)

## 1.41.0 - 2026-12-21

- **A Blogs section in This Week in Mojo**: a new daily pipeline, blog_feeds, reads the followed blogs' feeds (Modular's and morca's to start) into the new tables `digest.blog_posts` and `digest.blog_feeds`. Each issue then lists the week's posts last, and the editor manages the feeds and hides posts at `/editor/blogs`. (#314)
- **Builds again with pixi-build-mojo 0.3**: the tins, dista (0.9.4) and morca (0.52.3) move to releases that keep their precompiled packages, so CI builds its dependencies again. Also brings evloop 0.1.1, which keeps OpenSSL loaded for the life of the process (the TLS crash on macOS, evloop #1). (#315)

**After deploying** (deploy.sh shows these and runs the commands):

- blog_feeds (new) runs daily at 04:00 Pacific; to fill digest.blog_posts before the next weekly issue: morca backfill blog_feeds <today>.

## 1.40.3 - 2026-12-21

**Faster table scans**: a scan asks for each file's columns as soon as that file's own footer is in, instead of waiting for the slowest footer of its group.

## 1.40.2 - 2026-12-20

- **Cheaper table scans**: reads from object storage keep their connections open and spread over them, so a scan of many small files takes less time and CPU. (#309)

## 1.40.1 - 2026-12-20

- **One load a night**: gharchive's fill waits until 04:00 UTC, after the 03:00 schedule, so a day is no longer loaded twice (about 12 GB a load from OpenDigger). (#305)

## 1.40.0 - 2026-12-20

- **Mojo 1.3.0**: the census and every library it uses move from a nightly build of Mojo to the 1.3.0 release, and its HTTP library flare to upstream's 0.14.0. (#306)

## 1.39.0 - 2026-12-19

- **Spotlight editor**: "Add a library" completes the name from the census's libraries as you type. (#298)

- **Shorter header**: the console's header no longer links Migrations and Live; both pages stay at their addresses. (#299)

- **Spotlight details**: the line under a spotlight now also gives the library's forks, age and license, beside its links and stars. (#300)
- **Spotlight queue**: each entry has an Edit link. (#300)

- **Weekly issue**: a new or rising library without a description on GitHub is listed with the first sentence of its README. (#301)

- **This Week in Mojo counts from the census's own data**: GH Archive has lost most of GitHub's events (0 of 47 known pushes of 2026-W50), so issues from now on give repos with commits, from their git history, instead of repos with pushes, and stars gained, net, from each repo's daily star count; "Rising" and the spotlight's ranking use the same stars. Releases are listed but no longer counted. The totals in published issues up to 2026-W50 are too low and stay as they were. (#302)

- **Events from OpenDigger**: gharchive reads days from 2026-09-07 on from OpenDigger's archive instead of GH Archive, which now has few of GitHub's events, so activity, releases and star charts jump on the first day loaded from it. Days already loaded keep GH Archive's low counts until they are loaded again by hand. An event that arrives on a later day counts on that day. (#303)

## 1.38.1 - 2026-12-15

- **Repos GitHub no longer has**: a deleted, private or blocked repo's page says "GitHub says gone" reliably and links nothing on GitHub (commits stay listed, unlinked, with the reason on hover), and the home page's tables and the repo lists mark it `gone`. (#296)

## 1.38.0 - 2026-12-15

This Week in Mojo has a Spotlight section: each week one active community library, never one an earlier week had, picked by its commits and stars gained in the week (Modular's repos and incidental ones left out) and written up by GLM 5.3 from the census's numbers, the week's commit subjects and its README. A new step, `spotlight`, records each pick in `digest.spotlights`; a week keeps its spotlight on a rerun, and a week the model gave nothing usable for goes without one rather than failing.

A spotlight editor on the console, behind the morca UI's login: `/editor/spotlights` lists the queued spotlights by priority and changes their priorities, and `/editor/spotlight/<owner>/<name>` (linked from each library's page once logged in) drafts a library's text with GLM 5.3, lets you edit it and saves it to the queue. weekly_digest's spotlight step takes the queued entry with the highest priority whose library hasn't been spotlighted, its text as saved, before picking one itself; `digest.spotlights` gains `source` (`auto` or `editor:<user>`). The console is now declared in morca.toml (`[apps.console]`), for the Modular Cloud key and the UI's address.

## 1.37.0 - 2026-12-14

weekly_digest makes each Monday's issue a draft broadcast in Kit through Kit's API (free plan), for an editor to review and send: a new last step, `kit_broadcast`, with the `orca/kit-api-key` secret (production only). At most one broadcast per week: `digest.broadcasts` records each, Kit's own list is checked for the issue's subject before making one, and a backfill of older weeks makes none.

## 1.36.0 - 2026-12-13

- **Weekly issues link to each other**: each issue page ends with links to the older and newer issues, and the archive puts a heading over each year once there is more than one. (#289)

## 1.35.0 - 2026-12-13

- **morca-mojo 0.51.0**: alerts name a likely cause (an S3 bucket, a host, the network or memory), how widespread it is, and for a bucket what it answers now. (#287)

## 1.34.0 - 2026-12-13

- **This Week in Mojo at 04:30 Pacific**: weekly_digest runs on Mondays at 04:30 Pacific instead of 07:00, so the issue is up by about 05:05. (#285)
- **activity_watch**: a new daily pipeline (production only) that fails, and so sends the ntfy run-failed alert, every morning that mojo.activity's newest day is more than two days old. (#285)
- **Newsletter sign-up**: /weekly and each issue page have the Kit form to get This Week in Mojo by email. (#285)

## 1.33.1 - 2026-12-12

- **This Week in Mojo without activity data**: a week mojo_activity hasn't reached leaves out the pushes, stars and releases rather than print zeros. (#283)

## 1.33.0 - 2026-12-12

- **This Week in Mojo publishes**: weekly_digest is on, adds an ecosystem section counted from the census, and the console serves the issues at /weekly and as an RSS feed for Kit, which makes each a draft broadcast. (#281)

## 1.32.1 - 2026-12-12

- **This Week in Mojo drafts with GLM 5.3 on Modular Cloud:** weekly_digest now asks `zai-org/glm-5.3` through Modular Cloud's OpenAI-style API instead of Claude Sonnet 5.5, with the secret `orca/modular-cloud-api-key` (`MODULAR_API_KEY`) in place of `orca/anthropic-api-key`, a 32,000-token ceiling, and a prompt that keeps a fact's conditions and its scope within a list; the pipeline is still off in morca.toml. (#279)

## 1.32.0 - 2026-12-12

- **This Week in Mojo, milestone 1:** a new weekly_digest pipeline drafts the modular repo section of the newsletter from modular/modular's commits and nightly changelogs, with Claude Sonnet 5.5, into `digest.modular`, `digest.drafts` and `weekly/<week>.md`; it is off in morca.toml and runs only by hand. (#277)

## 1.31.2 - 2026-12-07

- **morca 0.50.2, iceberg 0.14.0, dista 0.9.0:** the census builds on the new releases; no pipeline uses their new features yet. (#275)

## 1.31.1 - 2026-12-04

- **No more daily "fill of gharchive stalled" alert.** morca-mojo 0.50.1
  only raises it when the fill's work has waited past the stall limit. (#273)

## 1.31.0 - 2026-12-02

- **Mojo 1.3.0.dev2026120205:** the census and every tin it uses move from 1.3.0.dev2026112605 to the nightly that destroys a `case .some(var x)` payload once. (#271)

## 1.30.0 - 2026-11-30

- **Incidental Mojo left out of the rankings**: repos that entered only by a pushed commit and have under 50 lines of Mojo are left out of the Repos table, the Overview and `list_repos` unless asked for with `?incidental=1`. (#268)

## 1.29.0 - 2026-11-30

- **morca 0.49.0 and dista 0.8.0:** the census builds on morca 0.49.0 (worker groups and GPUs; its migrations 70 to 72 are additive) and dista 0.8.0; no pipeline uses the new features yet. (#266)

## 1.28.2 - 2026-11-29

- **MCP events tell a repo the census lacks from a wrong argument:** a `get_repo` or `similar_repos` call for a well-formed repo that is not in the census is recorded in PostHog with the error type `not_found`, no longer `validation`. (#264)

## 1.28.1 - 2026-11-28

- **Used by picks the right repo when a copy publishes the same package:** a dependency on a name that several repos of that name publish (`numojo`: NuMojo and a copy of it) goes to the dependent's own owner's repo, else the one with the most stars, else none; since 1.28.0 it went to whichever row came first, which moved 15 links. (#262)

## 1.28.0 - 2026-11-28

- **pixi.lock wins over a leftover magic.lock:** a repository that moved from magic to pixi and kept its old `magic.lock` (ExtraMojo/ExtraMojo, shown at 25.5.0 nightly though it builds with 1.2.0) now gets its Mojo version and tooling from `pixi.lock`, at its head and in its history; a `magic.lock` still counts when there is no `pixi.lock`. Deploying reads the 11 repositories with both lock files again (the after step). (#259)

- **Used by no longer credits PyPI or conda-forge packages to Mojo repos of the same name:** a dependency matches a census repo by name only when it is a conda package conda-forge doesn't have (mojo_stats asks anaconda.org, into the new mojo.dep_names) or a PyPI package the repo publishes from its pyproject, a git dependency only by its repository (`git = "owner/name"` read too), and Modular's own packages never; after deploying, a mojo_versions run over 8 of Mosaad-M's repos (a step shown on deploy) reads their git shorthand again. (#260)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun mojo_retool alisterburt/mojo-cryoem-projection,carlca/ca_web,dorjeduck/mojo-dictionary-benchmarks,dotnethero/Philox,ExtraMojo/ExtraMojo,fourlexboehm/mojo-lambda-runtime,GrCOTE7/Mojo,IbarraSamuel/termo,marcelroed/monolithic-sup,mzaks/mojo-unicode,pbanavara/mojo_fast_nms`.
- Run `morca backfill --rerun mojo_versions alisterburt/mojo-cryoem-projection,carlca/ca_web,dorjeduck/mojo-dictionary-benchmarks,dotnethero/Philox,ExtraMojo/ExtraMojo,fourlexboehm/mojo-lambda-runtime,GrCOTE7/Mojo,IbarraSamuel/termo,marcelroed/monolithic-sup,mzaks/mojo-unicode,pbanavara/mojo_fast_nms`.
- Run `morca backfill --rerun mojo_versions Mosaad-M/arrow,Mosaad-M/cdp,Mosaad-M/fhir-arrow,Mosaad-M/mojo-pkg,Mosaad-M/pg,Mosaad-M/requests,Mosaad-M/tls,Mosaad-M/websocket`.

## 1.27.0 - 2026-11-27

- **Agents can report a missing tool:** `/mcp` lists `get_more_tools`, PostHog's tool for an agent to say what it needed and couldn't find, and sends each report to PostHog as a `$mcp_missing_capability` (its text cut to 2,048 characters), which fills MCP Analytics' "Missing capabilities" page; it reads nothing from the census, and without `POSTHOG_KEY` it answers the same and sends nothing. (#256)

## 1.26.0 - 2026-11-27

- **Repos already in the census follow their head:** a new hourly pipeline, `mojo_refresh`, reads again up to 60 repos a run whose default branch moved since their last read (oldest first, backing off after failures) and replaces their commits, migrations, tags, contributors, Mojo version and dependencies, so no backfill by hand is needed; deploying is enough, and the backlog drains in about a day and a half. (#253)

## 1.25.0 - 2026-11-26

- **Used by:** a repo that depends on magmalake/zstd.mojo counts as a user of amarbaro/mojo-libs, whose zstd codec it vendors. (#248)

- **Mojo 1.3.0.dev2026112605:** the census and every tin it uses move from 1.3.0.dev2026112505 to the first nightly with the stable `guard` statement, and to zstd-mojo with the faster 0.4.0 codec. (#249)

- **A repo once found not Mojo is asked again when GitHub's search later says Mojo** (at most once a week), so one that grew into a Mojo project, such as amarbaro/mojo-libs, enters the census; a backfill after deploying finds those not pushed in the last week. (#250)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun --allow-append --as-fill mojo_repos 2023-01-01..2026-11-26`.

## 1.24.0 - 2026-11-25

- **Mojo 1.3.0.dev2026112505:** the census and every tin it uses move from 1.3.0.dev2026111805, which miscompiled some `while True:` loops. Parquet files are now written and read by a pure-Mojo zstd, which is slower than libzstd (about 1.5x to 2.5x on the codec alone). (#243)

- **README badges:** the used-by badge counts every census repo that depends on the library, its owner's own too. (#245)

## 1.23.0 - 2026-11-25

- **MCP analytics:** `/mcp` sends PostHog's MCP Analytics events (`$mcp_tool_call`, `$mcp_tools_list`, `$mcp_initialize`) instead of `mcp_request`. (#239)
- **README badges:** each repo's page has a "used by" and a Mojo version badge to paste into its README, served under `/badge/`. (#242)

## 1.22.0 - 2026-11-24

- **Most stars:** the home page lists the ten most-starred repos under Rising, and `/api/overview` has them as `most_starred`. (#237)

## 1.21.0 - 2026-11-23

- **Use with AI:** a `/ai` page on adding the MCP server to Claude, Cursor or VS Code, linked from the footer and `/llms.txt`, and a `server.json` for the MCP Registry. (#235)

## 1.20.0 - 2026-11-23

- **morca-mojo 0.44.0:** the morca UI answers 403 to a crawler that names itself in its `User-Agent` (Meta's read past `/robots.txt`), on every page but `/robots.txt` and `/healthz`; link previews of its pages are refused too (morca #595). (#233)

## 1.19.0 - 2026-11-23

- **MCP server:** `POST /mcp` serves the census to agents as six read-only MCP tools, and with `POSTHOG_KEY` set each request is a PostHog event. (#230)

- **morca-mojo 0.43.0:** hosts you run yourself can be joined with `morca host join` (morca #591), drained and removed from Ops > Pools or with `morca --remote host ...` (morca #590), and follow the server's worker image (`morca host upgrade`, morca #593). Nothing changes for the census unless a host is joined. (#231)

## 1.18.0 - 2026-11-22

- **morca-mojo 0.42.0:** a pipeline's page in the morca UI keeps the links to its code after a run starts (morca #584); self-hosted pools and `morca host` (morca #587); opt-in working-set probing (`learn = "working_set"`, morca #588) and swap offload (`MORCA_RUN_SWAP_PCT`, morca #589), both off unless set. dista-mojo at its published 0.6.0. (#227)

## 1.17.0 - 2026-11-21

- **Mojo 1.3 nightly:** the census now requires Mojo 1.3.0.dev2026111805, with morca-mojo, dista-mojo and every tin at revisions built with it (#222).

- **By the numbers:** How it works shows mojo_embed's embedding rate and model load time (new table `mojo.measures`), how soon a GH Archive day and a push reach the site, and the console's memory and image size, each linked to its run (#124).

- **morca-mojo 0.40.0:** every container gets `MORCA_IMAGE_BYTES`, shown on /how; deploy tools 0.38.0 (morca #551). (#224)

## 1.16.0 - 2026-11-19

- **morca-mojo 0.39.0:** the UI can ask visitors for Cloudflare Turnstile before data reads, answers a missing snapshot with a quick 404, and keeps recent data reads in memory (morca #547, #548). (#220)

## 1.15.0 - 2026-11-19

- **morca-mojo 0.38.0:** the UI limits requests per client, caps data reads running at once, and puts the time in its log (morca #545). (#218)

## 1.14.0 - 2026-11-18

- **morca-mojo 0.37.0:** the UI serves a robots.txt that turns all crawlers away and marks its pages noindex (morca #542). (#215)

## 1.13.0 - 2026-11-18

- **morca-mojo 0.36.0:** the UI serves on several threads and logs each request (morca #539). (#213)

## 1.12.0 - 2026-11-17

- **morca-mojo 0.34.0:** gharchive coverage counts again under the current data version, and Weekly partitions are available; with dista 0.5.2, flare_mlake 0.14.2 and k8s-mojo 0.1.5. (#210)

- **morca-mojo 0.35.0:** pipelines say `fire=` for `fills=`; the UI's Retry is Resume, and `morca start` runs have trigger `cli`. (#211)

## 1.11.0 - 2026-11-16

- **Overview column names say what they count:** Outside the org, Lines, 30 days, and one spelling for the 30-day columns. (#201)

- **Repo page tabs**: the chart over time has Lines of Mojo, Commits and Issues tabs, each titled with its total. (#203)

## 1.10.0 - 2026-11-15

- **Upgrade steps checked in CI:** every `morca backfill` step of upgrade.toml is dry-run against earlier runs (`pixi run test-upgrade`, morca-mojo 0.31.0). (#194)

- **morca-mojo 0.32.0:** pipelines' Data tab and its cache, and morca_maintain on liblake, so the pipelines binary no longer compiles iceberg; the image carries `dev.morca.hetzner-min` for deploy.sh's tools check. (#195)

- **morca-mojo 0.33.0:** the redesigned Data tab; images need deploy tools 0.34.0 or later. (#196)

- **mojo_live runs one at a time across the cluster**, also across a deploy. (#197)

## 1.9.1 - 2026-11-14

- **Beta: the mojo_repos search fill runs a month a run**, after the other pipelines. (#190)

- **The 1.9.0 search backfill step passes `--allow-append`**, without which morca refused to rerun the days mojo_repos had already appended to. (#191)

## 1.9.0 - 2026-11-14

- **Beta: mojo_history asks for 2 GB**, not a learned size beta's host can't grant (morca#462). (#184)

- **Mojo repos found whatever their name:** mojo_repos also asks GitHub's search for `language:Mojo` repos, since GH Archive's recent hours no longer have the events that named them; a backfill after deploying finds the ones missed, such as magmalake/flare_mlake. (#185)

- **Registering works again:** mojo_repos no longer reads mojo.repo_stats, which made a cycle with mojo_stats that 1.8.0 couldn't register; CI now registers every pipeline. (#185)

- **Republishes count for their upstream:** a project using magmalake/flare_mlake, json_mlake or mozz_mlake is listed as a user of the ehsanmok repo it republishes, through a fork. (#185)

- **The console shows contributors and fork data as soon as they change**, not at its next daily rebuild. (#186)

- **Image builds retry the git download:** the image fetches git's source tarball with retries from three kernel.org mirrors and checks its sha256. (#187)

- **Every pipeline on morca-mojo 0.30.0's liblake:** the lake's iceberg and parquet code comes prebuilt with morca, so a pipeline builds faster; the mojo_repos search backfill after deploying runs as fill runs, a month a run overnight. (#188)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun --allow-append --as-fill mojo_repos 2023-01-01..2026-11-13`.

## 1.8.0 - 2026-11-14

- **Renamed and transferred repos:** shown and found under their current name, old links redirect; a backfill after deploying counts their activity under the new name. (#182)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun --allow-append mojo_activity 2026-11-13`.
- Run `morca backfill --rerun mojo_embed 2026-11-13`.

## 1.7.0 - 2026-11-14

- **Contributors per repo:** distinct commit authors, in all and per month, on the repo page and in its JSON; a backfill after deploying counts the repos read before. (#175)

- **Dependents through forks and second degree:** "Used by" counts projects that depend on a fork of a library (mojo_stats records forks in the new mojo.dep_forks), and the repo page and API show the second degree. (#176)

- **morca 0.28.0:** with json_mlake 0.5.1, flare_mlake 0.14.1, k8s-mojo 0.1.4 and dista 0.5.0; the full `mojo` package is pinned for llvm-symbolizer. (#179)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun --allow-append mojo_history @all`.
- Run `morca backfill --rerun mojo_stats 2026-11-14`.

## 1.6.0 - 2026-11-13

- **AI-friendly mojourney.dev:** the console serves `/llms.txt`, `/llms-full.txt`, `/sitemap.xml` and a `/robots.txt` with the sitemap, every page has a meta description and a link to its JSON, and `/api/repos?q=` filters as `/api/search` does. (#171)

- **morca-mojo 0.27.0:** cgroups and overlapping schedulers on by default; deploy with morca-hetzner 0.27.0. (#172)

## 1.5.1 - 2026-11-12

- **mojo_live hands over to a newer deploy** (morca-mojo 0.26.0): a run that is outdated stops between polls and succeeds, and the new code polls from the next hour. (#166)

## 1.5.0 - 2026-11-12

- **Commit types from the files a commit changes**: a commit the subject rules call other is typed like its nearest hand-labelled commits by the kinds of files it changed, and a commit can show secondary types (`Fix +test`); mojo.commits gains `changes`. (#161)

- **CI keeps Mojo's compile cache between image builds**, and pull requests build with `-g1` again, as pushed images do; a rerun of the same commit reuses part of the compile. (#162)

- **On morca-mojo 0.25.1**: images get the commit and source as environment, not `-D` defines, so the commit no longer changes what is compiled. (#163)

**After deploying** (deploy.sh shows these and runs the commands):

- Run `morca backfill --rerun mojo_retool @all`.

## 1.4.1 - 2026-11-12

- **A Mojo pin that adapts code is a migration**: a subject that moves to a Mojo version and also says it refreshed, fixed, ported, adapted or reworked something (`lock mojo 1.2.0..., refresh MOJO_NOTES`) is typed migration, not version. (#157)

- **mojo_live survives a 502 from GitHub**: a heads query GitHub fails is tried again, then split in halves, and a small batch that still fails is skipped for that poll instead of failing it; batches are 50 repos, not 100. (#158, #159)

## 1.4.0 - 2026-11-12

- **Ready for Mojo 1.3**: `Pointer` in place of the deprecated `UnsafePointer`, and `__deinit__` in place of `__del__`. (#149)

- **Issues and PRs per month**: the overview charts issues opened and closed and pull requests opened and merged each month, from mojo.issues; `/api/overview` months gain `issues`. (#150)

- **Fewer commits typed other**: tags, more prefixes (`toolchain:`, `accel:`, `migrate:`), Mojo release numbers without the word Mojo, and `Initial commit` get a type; on a sample, `other` went from 49% to 43%. (#151)

- **On morca-mojo 0.25.0, as morca** (breaking for operators): the image has `/opt/morca`, `morca.toml` (and `morca.dev.toml`, `morca.lab.toml`) and every `MORCA_*` variable in place of their orca names; a stack deploying it needs its `ORCA_*` settings renamed `MORCA_*` first. (#154)

- **Pull request images build without line tables** (`-g0`), about 15% faster with 30% less peak memory; images pushed from dev, lab and tags keep `-g1`. (#155)

## 1.3.1 - 2026-11-12

- **mojo_retool registered**: the upgrade step that re-reads every history works; 1.3.0's failed with "pipeline mojo_retool isn't registered". (#143)

- **Live polls every 20 minutes**: mojo_live checks the repositories three times an hour instead of every 3 minutes. (#144)

- **orca 0.24.0**: the census builds on orca 0.24.0 and dista 3f86c92. (#145)

- **New names**: the image is now ghcr.io/morca-dev/census; the repo moved to morca-dev/census, and orca and dista to morca-dev/morca and morca-dev/dista. (#146)

- **git without a shell**: the census runs git directly, without `sh` or `iconv`, a step towards a distroless runtime image. (#147)

## 1.3.0 - 2026-11-11

- **Commit subjects**: `mojo.commits` keeps each commit's subject line. (#102, #131)

- **Commit types**: each commit is labelled feature, fix, Mojo version, migration and so on from its subject, on the repo page and in the JSON. (#121, #132)

- **Live page**: `mojo_live` polls every census repo every 3 minutes; `/live` shows the new commits and how fresh they are. (#123, #134)

- **Version in the footer**: the console shows the release it runs. (#136)

- **Release steps**: a release's before- and after-deploy steps ship in the image as `upgrade.toml`, for deploy.sh to show and run. (#137, #138)

- **Build on Debian**: the image's build stages start from pixi's bookworm image, like its runtime stages. (#141)

**Before deploying:**

- Deploy with orca's deploy package 0.23.0 (`orca-hetzner-0.23.0`) or later: its deploy.sh reads `upgrade.toml` and runs the step below. An older one doesn't, so run it by hand.

**After deploying** (deploy.sh shows these and runs the commands):

- Run `orca backfill --rerun mojo_retool @all`.

## 1.2.0 - 2026-11-11

- **Python build tools and packaging**: tooling knows uv, poetry, pdm and pip; a new `packaging` column (rattler, conda-build). Run `mojo_retool` after deploying. (#118)

- **Issues and pull requests**: a daily pipeline, `mojo_issues` (08:00 UTC), keeps every census repo's issues and pull requests in `mojo.issues` from the GitHub API; each repo page lists its open issues and newest pull requests. Needs the GitHub token secret, as mojo_stats does. (#120, #127)

- **Embedding model from the bucket**: mojo_embed and the console fetch the model from the stack's bucket, copied there from Hugging Face once. (#128)

## 1.1.0 - 2026-11-10

- **`mojo_embed`, repository embeddings**: a daily pipeline (07:00 UTC) writes `mojo.repo_embeddings`, a bge-small-en-v1.5 vector per repository from its description and topics, with encoder-mojo 0.1.0 on the CPU; it re-embeds only repositories whose text changed and downloads the model (133 MB) to `MOJO_EMBED_MODEL` on its first run. (#100, #103)

- **orca 0.21.1**: runs held at their memory limit are killed and retried bigger, out-of-memory raises expire after 20 good runs, and learned CPUs fit the host. (#104)

- **A changelog and GitHub releases**: each PR adds a fragment to `changes/`, `scripts/changelog.sh` writes them here at a release, and a tag's CI makes its GitHub release from its section. (#105)

- **A Changelog tab**: How it works has a third tab, `/how/changelog`, with CHANGELOG.md, each entry linking its pull request; the image carries the file at `/opt/orca/CHANGELOG.md` (`CENSUS_CHANGELOG`). (#107)

- **A lab stack**: `orca.lab.toml` and `lab` images, for testing orca. (#108)

- **amd64 images**: each image is built for arm64 and amd64. (#109)

- **Reruns without `--allow-append`**: four pipelines that rewrite their rows declare `replaces=`, on orca 0.22.0. (#111)
- **Search model uses less memory**: encoder.mojo with the sized safetensors read (encoder #6). (#111)

- **Similar repos**: each repo page and its JSON list the 5 repos nearest it by embedding, with the model and snapshot they come from. (#101, #112)

- **Repo categories**: each repo gets an approximate category (ML, bindings, libraries, learning, games, web, other) from its description and embedding, as a filter on /repos, a tile on its page and a table on the overview. (#101, #113)

- **Search by meaning**: /search and /api/search list repos related to the query by embedding after the text matches; the console downloads the model (133 MB) on its first start and needs about 270 MB more memory; `CONSOLE_SEMANTIC=0` turns it off. (#101, #114)

## 1.0.0 - 2026-11-10

The census as it ran at mojourney.dev before embeddings, with orca-mojo
0.21.0, tagged after the fact at the merge of #99.

- **GH Archive**: each day from 2023-01-01 into `gharchive.events`, with its candidate, hourly and release tables (`gharchive`, `gharchive_index`).
- **Mojo repositories**: found from the candidates (`mojo_repos`), with their histories, migrations, tags and Mojo versions (`mojo_history`, `mojo_versions`, `mojo_retool`), activity by month (`mojo_activity`) and GitHub stats (`mojo_stats`).
- **The console**: a flare app at mojourney.dev over those tables.
- **The dev stack**: images from the `dev` branch, `orca.dev.toml` and the dev-only `ballast` pipeline (#87, #97, #99).
