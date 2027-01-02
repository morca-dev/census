"""The lake's tables, shared by the pipelines and the console."""

from std.os import getenv, setenv

from morca.tables import (
    BatchBuilder,
    PartitionField,
    PartitionSpec,
    Schema,
    Table,
    load_dataset,
    parse_transform,
    table_exists,
)

comptime EVENTS = "gharchive.events"
comptime REPOS = "mojo.repos"
comptime COMMITS = "mojo.commits"
comptime MIGRATIONS = "mojo.migrations"
comptime CHECKED = "mojo.checked"
comptime REPO_STATS = "mojo.repo_stats"
comptime ACTIVITY = "mojo.activity"
comptime RELEASES = "mojo.releases"
comptime ACTIVITY_REPOS = "mojo.activity_repos"
comptime TAGS = "mojo.tags"
comptime CONTRIBUTORS = "mojo.contributors"
comptime REPO_VERSIONS = "mojo.repo_versions"
comptime REPO_DEPS = "mojo.repo_deps"
comptime DEP_FORKS = "mojo.dep_forks"
comptime DEP_NAMES = "mojo.dep_names"
comptime FORGE_PACKAGES = "mojo.forge_packages"
comptime CANDIDATES = "gharchive.candidates"
comptime REPO_HOUR = "gharchive.repo_hour"
comptime GH_RELEASES = "gharchive.releases"
comptime MISSING_HOURS = "gharchive.missing_hours"
comptime SETTLED_HOURS = "gharchive.settled_hours"
comptime REPO_EMBEDDINGS = "mojo.repo_embeddings"
comptime ISSUES = "mojo.issues"
comptime LIVE_COMMITS = "mojo.live_commits"
comptime LIVE_HEADS = "mojo.live_heads"
comptime MEASURES = "mojo.measures"
comptime REFRESHED = "mojo.refreshed"
comptime DIGEST_MODULAR = "digest.modular"
comptime DIGEST_DRAFTS = "digest.drafts"
comptime DIGEST_ECOSYSTEM = "digest.ecosystem"
comptime DIGEST_ISSUES = "digest.issues"
comptime DIGEST_SECTIONS = "digest.sections"
comptime DIGEST_EDITIONS = "digest.editions"
comptime DIGEST_KIT_UPDATES = "digest.kit_updates"
comptime DIGEST_BROADCASTS = "digest.broadcasts"
comptime DIGEST_SPOTLIGHTS = "digest.spotlights"
comptime DIGEST_FORUM = "digest.forum"
comptime DIGEST_BLOG_FEEDS = "digest.blog_feeds"
comptime DIGEST_BLOG_POSTS = "digest.blog_posts"

comptime EVENTS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"id","required":true,"type":"long"},'
    '{"id":2,"name":"type","required":true,"type":"string"},'
    '{"id":3,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"repo","required":true,"type":"string"},'
    '{"id":5,"name":"actor","required":false,"type":"string"},'
    '{"id":6,"name":"payload","required":false,"type":"string"}]}'
)

comptime REPOS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"created_at","required":false,"type":"timestamptz"},'
    '{"id":3,"name":"first_seen","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"found_by","required":true,"type":"string"},'
    '{"id":5,"name":"stars","required":false,"type":"long"},'
    '{"id":6,"name":"forks","required":false,"type":"long"},'
    '{"id":7,"name":"license","required":false,"type":"string"},'
    '{"id":8,"name":"default_branch","required":false,"type":"string"},'
    '{"id":9,"name":"description","required":false,"type":"string"},'
    '{"id":10,"name":"size_kb","required":false,"type":"long"},'
    '{"id":11,"name":"language","required":false,"type":"string"},'
    '{"id":12,"name":"fork","required":false,"type":"boolean"},'
    '{"id":13,"name":"topics","required":false,"type":'
    '{"type":"list","element-id":14,"element":"string","element-required":true}},'
    '{"id":15,"name":"repo_id","required":false,"type":"long"}]}'
)
"""mojo_history is keyed on `repo` (`owner/name`), the name the repository
was found under, which stays its key after a rename (`names.mojo`).
`topics` and `repo_id` (GitHub's id) came later (ensure_table adds them;
rows from before read them as null)."""

comptime COMMITS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"sha","required":true,"type":"string"},'
    '{"id":3,"name":"committed_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"seq","required":true,"type":"long"},'
    '{"id":5,"name":"mojo_lines","required":true,"type":"long"},'
    '{"id":6,"name":"mojo_files","required":true,"type":"long"},'
    '{"id":7,"name":"tooling","required":true,"type":"string"},'
    '{"id":8,"name":"mojo_version","required":false,"type":"string"},'
    '{"id":9,"name":"version_source","required":false,"type":"string"},'
    '{"id":10,"name":"packaging","required":false,"type":"string"},'
    '{"id":11,"name":"subject","required":false,"type":"string"},'
    '{"id":12,"name":"changes","required":false,"type":"string"}]}'
)
"""`packaging`, `subject` and `changes` (`filemix.FileMix.encode`, #121)
came later (ensure_table adds them; rows from before read them as null until
mojo_retool reads their history again)."""

comptime MIGRATIONS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"sha","required":true,"type":"string"},'
    '{"id":3,"name":"committed_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"kind","required":true,"type":"string"},'
    '{"id":5,"name":"from_value","required":false,"type":"string"},'
    '{"id":6,"name":"to_value","required":false,"type":"string"}]}'
)


comptime CHECKED_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"checked_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"outcome","required":true,"type":"string"},'
    '{"id":4,"name":"signals","required":false,"type":"string"},'
    '{"id":5,"name":"how","required":false,"type":"string"},'
    '{"id":6,"name":"first_seen","required":false,"type":"timestamptz"},'
    '{"id":7,"name":"sha","required":false,"type":"string"}]}'
)
"""Every candidate mojo_repos asked GitHub about, so it asks once (a
`not mojo` that GitHub's search contradicts is asked again: the newest row
wins, `detect.answer`)."""

comptime REPO_STATS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"as_of","required":true,"type":"date"},'
    '{"id":3,"name":"fetched_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"state","required":true,"type":"string"},'
    '{"id":5,"name":"stars","required":false,"type":"long"},'
    '{"id":6,"name":"forks","required":false,"type":"long"},'
    '{"id":7,"name":"open_issues","required":false,"type":"long"},'
    '{"id":8,"name":"watchers","required":false,"type":"long"},'
    '{"id":9,"name":"topics","required":false,"type":'
    '{"type":"list","element-id":10,"element":"string","element-required":true}},'
    '{"id":11,"name":"archived","required":false,"type":"boolean"},'
    '{"id":12,"name":"pushed_at","required":false,"type":"timestamptz"},'
    '{"id":13,"name":"homepage","required":false,"type":"string"},'
    '{"id":14,"name":"license","required":false,"type":"string"},'
    '{"id":15,"name":"description","required":false,"type":"string"},'
    '{"id":16,"name":"size_kb","required":false,"type":"long"},'
    '{"id":17,"name":"default_branch","required":false,"type":"string"},'
    '{"id":18,"name":"renamed_to","required":false,"type":"string"},'
    '{"id":19,"name":"repo_id","required":false,"type":"long"}]}'
)
"""One row per repository per daily refresh (mojo_stats). `state` is `ok`,
`renamed` (GitHub redirected to `renamed_to`), `gone` (404/410), `blocked`
(451) or `error HTTP n`. `repo_id` is GitHub's id for the repository, which
a rename keeps (null on rows from before it was recorded, #181)."""

comptime ACTIVITY_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"day","required":true,"type":"date"},'
    '{"id":3,"name":"events","required":true,"type":"long"},'
    '{"id":4,"name":"stars","required":true,"type":"long"},'
    '{"id":5,"name":"forks","required":true,"type":"long"},'
    '{"id":6,"name":"releases","required":true,"type":"long"},'
    '{"id":7,"name":"issues_opened","required":true,"type":"long"},'
    '{"id":8,"name":"prs_opened","required":true,"type":"long"},'
    '{"id":9,"name":"pushes","required":true,"type":"long"},'
    '{"id":10,"name":"actors","required":true,"type":"long"}]}'
)
"""A repository's GH Archive events on one day (UTC), for the repositories
in mojo.repos; a row only for days with an event. `stars` counts
WatchEvents, `forks` ForkEvents, `releases` published ReleaseEvents,
`issues_opened`/`prs_opened` IssuesEvents/PullRequestEvents with action
`opened`, `pushes` PushEvents, `actors` distinct actors of any event."""

comptime RELEASES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"day","required":true,"type":"date"},'
    '{"id":3,"name":"tag","required":true,"type":"string"},'
    '{"id":4,"name":"name","required":false,"type":"string"},'
    '{"id":5,"name":"published_at","required":false,"type":"timestamptz"},'
    '{"id":6,"name":"prerelease","required":false,"type":"boolean"},'
    '{"id":7,"name":"actor","required":false,"type":"string"}]}'
)
"""Published ReleaseEvents of the repositories in mojo.repos; `day` is the
event's day, which the table is replaced by."""

comptime ACTIVITY_REPOS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"added_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"days","required":true,"type":"long"}]}'
)
"""The repositories mojo_activity has caught up: their activity on every
day gharchive.events had when they were added (`days`). Later days include
them as members of mojo.repos."""

comptime TAGS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"tag","required":true,"type":"string"},'
    '{"id":3,"name":"commit","required":true,"type":"string"},'
    '{"id":4,"name":"annotated","required":true,"type":"boolean"},'
    '{"id":5,"name":"tagged_at","required":false,"type":"timestamptz"},'
    '{"id":6,"name":"tooling","required":false,"type":"string"},'
    '{"id":7,"name":"mojo_version","required":false,"type":"string"},'
    '{"id":8,"name":"packaging","required":false,"type":"string"}]}'
)
"""Each repository's git tags (mojo_history): the commit a tag points at
(peeled), the tagger's date for an annotated tag or the commit's for a
lightweight one, and the tooling, Mojo version and packaging at that commit when it
is on the first-parent history mojo.commits has."""

comptime CONTRIBUTORS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"month","required":true,"type":"date"},'
    '{"id":3,"name":"author","required":true,"type":"string"},'
    '{"id":4,"name":"commits","required":true,"type":"long"}]}'
)
"""Each repository's contributors by month (mojo_history,
`contributors.read_authors`): one row per (repository, month, person) with
the commits they authored or co-authored that month, over every commit
reachable from HEAD. `month` is its first day, by author time; `author` is
`contributors.author_id`, a hash of the email (no emails or names are
kept). Bots are left out."""

comptime REPO_VERSIONS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"read_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"head_sha","required":false,"type":"string"},'
    '{"id":4,"name":"mojo_version","required":false,"type":"string"},'
    '{"id":5,"name":"version_source","required":false,"type":"string"},'
    '{"id":6,"name":"version_file","required":false,"type":"string"},'
    '{"id":7,"name":"version_estimate","required":false,"type":"string"},'
    '{"id":8,"name":"estimate_source","required":false,"type":"string"},'
    '{"id":9,"name":"last_mojo_commit","required":false,"type":"timestamptz"},'
    '{"id":10,"name":"declared_deps","required":false,"type":"long"}]}'
)
"""One row per repository (mojo_versions): the Mojo version its HEAD states
and where (`lock`, `manifest`, `file`, `ci`, `docker`, `readme`, `repo`), the
file it was read from, and, apart from it, the release current at the last
commit that touched a Mojo file (`version_estimate`, source `date`). A
repository with a manifest still has its row; the console prefers the
version mojo.commits has and falls back to this one. `declared_deps` came
later (ensure_table adds it): the number of distinct dependencies HEAD's
manifests declare, toolchain left out, null for a row read before."""

comptime REPO_EMBEDDINGS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"model","required":true,"type":"string"},'
    '{"id":3,"name":"model_rev","required":true,"type":"string"},'
    '{"id":4,"name":"input_hash","required":true,"type":"string"},'
    '{"id":5,"name":"input","required":true,"type":"string"},'
    '{"id":6,"name":"dim","required":true,"type":"int"},'
    '{"id":7,"name":"vector","required":true,"type":"binary"},'
    '{"id":8,"name":"embedded_at","required":true,"type":"timestamptz"}]}'
)
"""One row per repository (mojo_embed): the sentence embedding of its name,
description and topics (`input`, the text the model read). `vector` is `dim`
float32 values, little-endian, L2-normalized, so a dot product is the
cosine. `model` names the model (MOJO_EMBED_MODEL_NAME) and `model_rev` is
a hash of its weights; `input_hash` hashes the input and model_rev, and a
run re-embeds a repository only when it changes."""

comptime REPO_DEPS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"read_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"relation","required":true,"type":"string"},'
    '{"id":4,"name":"kind","required":true,"type":"string"},'
    '{"id":5,"name":"dep_name","required":true,"type":"string"},'
    '{"id":6,"name":"dep_repo","required":false,"type":"string"},'
    '{"id":7,"name":"section","required":false,"type":"string"},'
    '{"id":8,"name":"file","required":true,"type":"string"}]}'
)
"""What each repository's manifests at HEAD declare (mojo_versions, beside
mojo.repo_versions and replaced with it): a row per dependency (`relation`
`depends`; `kind` `conda`, `pypi`, `git`, `url` or `path`; `dep_repo` the
`owner/name` of a GitHub URL) and per name the repository publishes itself
under (`provides`; `package`, `recipe`, `pyproject` or `workspace`), with
the table or requirements list (`section`) and the file; and a row per conda
channel a pixi manifest lists (`channel`; `dep_name` the channel as written,
`section` its place, `workspace.channels.0`), which repositories read before
1.45.0 don't have. Which of them are
Mojo libraries of the census, and the reverse counts, the console works out
(`deps.resolve`), so they follow mojo.repos without a rerun."""

comptime DEP_FORKS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"fetched_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"state","required":true,"type":"string"},'
    '{"id":4,"name":"fork","required":false,"type":"boolean"},'
    '{"id":5,"name":"parent","required":false,"type":"string"},'
    '{"id":6,"name":"source","required":false,"type":"string"}]}'
)
"""The GitHub repositories that census repositories name as dependencies
(mojo.repo_deps' `dep_repo`) and that aren't census repositories
themselves, asked about once each by mojo_stats: whether each is a `fork`,
and its `parent` and the root of its fork network (`source`). `state` is
mojo.repo_stats': `ok`, `gone`, `blocked` or `error HTTP n` (asked again).
The console rolls a fork's dependents up into its source (`deps.resolve`)."""

comptime DEP_NAMES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"name","required":true,"type":"string"},'
    '{"id":2,"name":"fetched_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"state","required":true,"type":"string"},'
    '{"id":4,"name":"conda_forge","required":false,"type":"boolean"}]}'
)
"""The names of `conda` dependencies that the console would match to a
census repository by name (`deps.conda_lookups`), by `deps.norm_name`,
asked about by mojo_stats: whether conda-forge has a package of that name
(`conda_forge`, from anaconda.org, under the name as normalised or as
written). `state` is `ok` (answered) or `error HTTP n` / `error` (asked
again the next day, `conda_forge` null). A name conda-forge has is its
package, not the repository's, and doesn't resolve by name
(`deps.resolve`); a name never answered counts as not conda-forge's."""

comptime CANDIDATES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"hour","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"reason","required":true,"type":"string"},'
    '{"id":4,"name":"first_seen","required":true,"type":"timestamptz"},'
    '{"id":5,"name":"sha","required":false,"type":"string"}]}'
)
"""What gharchive's hour tasks found while they parsed the events: one row
per (repository, hour, reason), the reasons `detect.scan_event` knows
(`name`, `language`, `push`, `manifest`, `description`). `first_seen` is the
earliest event of that repository in the hour that made it a candidate for
any reason, `sha` the first pushed commit that may touch `.mojo` files."""

comptime REPO_HOUR_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"hour","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"actor","required":false,"type":"string"},'
    '{"id":4,"name":"events","required":true,"type":"long"},'
    '{"id":5,"name":"stars","required":true,"type":"long"},'
    '{"id":6,"name":"forks","required":true,"type":"long"},'
    '{"id":7,"name":"releases","required":true,"type":"long"},'
    '{"id":8,"name":"issues_opened","required":true,"type":"long"},'
    '{"id":9,"name":"prs_opened","required":true,"type":"long"},'
    '{"id":10,"name":"pushes","required":true,"type":"long"}]}'
)
"""Every event of GH Archive counted per (repository, actor, hour), sorted
by repository, so a day's distinct actors of a repository are the distinct
`actor`s of its rows. Counts as in `mojo.activity`; `actor` is null for an
event without one. About half a row an event."""

comptime GH_RELEASES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"actor","required":false,"type":"string"},'
    '{"id":4,"name":"tag","required":true,"type":"string"},'
    '{"id":5,"name":"name","required":false,"type":"string"},'
    '{"id":6,"name":"published_at","required":false,"type":"timestamptz"},'
    '{"id":7,"name":"prerelease","required":true,"type":"boolean"}]}'
)
"""Every published ReleaseEvent, of every repository."""


def candidates_schema() raises -> Schema:
    return Schema.parse(CANDIDATES_SCHEMA)


def repo_hour_schema() raises -> Schema:
    return Schema.parse(REPO_HOUR_SCHEMA)


def gh_releases_schema() raises -> Schema:
    return Schema.parse(GH_RELEASES_SCHEMA)


comptime MISSING_HOURS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"day","required":true,"type":"date"},'
    '{"id":2,"name":"hour","required":true,"type":"int"},'
    '{"id":3,"name":"url","required":true,"type":"string"},'
    '{"id":4,"name":"missed_at","required":true,"type":"timestamptz"}]}'
)
"""The hours gharchive loaded a day without because the archive had no file
for them (`gaps`), a row each time it did. What came of each is in
`gharchive.settled_hours`."""


def missing_hours_schema() raises -> Schema:
    return Schema.parse(MISSING_HOURS_SCHEMA)


comptime SETTLED_HOURS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"day","required":true,"type":"date"},'
    '{"id":2,"name":"hour","required":true,"type":"int"},'
    '{"id":3,"name":"status","required":true,"type":"string"},'
    '{"id":4,"name":"settled_at","required":true,"type":"timestamptz"}]}'
)
"""What gharchive_gaps made of the rows of `gharchive.missing_hours`:
`filled` (the file appeared and the day was loaded again) or `gave_up`. An
hour without a row here after its `missed_at` is still looked for. A table of
its own, because a sensor can't write the table it senses."""


def settled_hours_schema() raises -> Schema:
    return Schema.parse(SETTLED_HOURS_SCHEMA)


def index_properties() -> Dict[String, String]:
    """The tables written beside gharchive.events keep its week of snapshots,
    and `gharchive.candidates` and `gharchive.releases` small row groups, so a
    scan for a few repositories reads a few of each file's row groups."""
    var p = _week_of_snapshots()
    p["write.parquet.row-group-size-rows"] = "16384"
    return p^


def repo_hour_properties() -> Dict[String, String]:
    """`gharchive.repo_hour`: a day is one file in (repo, actor, hour) order,
    and 16,384-row groups only made a dictionary larger than plain. With
    dictionaries (the default), zstd 9 and row groups of up to 1M rows a day
    is 41% smaller on 1.9M rows (magmalake/mojo-census#28). A scan for a few
    repositories still skips by the file's and pages' min/max, which the sort
    makes tight."""
    var p = _week_of_snapshots()
    p["write.parquet.row-group-size-rows"] = "1048576"
    p["write.parquet.compression-level"] = "9"
    return p^


def hour_spec(source_id: Int, name: String) raises -> PartitionSpec:
    """By the day of a timestamp column."""
    return PartitionSpec(
        0,
        [PartitionField.single(source_id, 1000, name, parse_transform("day"))],
    )


def candidates_spec() raises -> PartitionSpec:
    return hour_spec(2, "hour_day")


def repo_hour_spec() raises -> PartitionSpec:
    return hour_spec(2, "hour_day")


def gh_releases_spec() raises -> PartitionSpec:
    return hour_spec(2, "created_day")


def events_schema() raises -> Schema:
    return Schema.parse(EVENTS_SCHEMA)


def _week_of_snapshots() -> Dict[String, String]:
    """A week of snapshots (168 hourly commits) instead of thirty days, which
    keeps `metadata.json`, rewritten on every commit, small. The scheduler's
    expiry also keeps whatever a live run still needs."""
    var p = Dict[String, String]()
    p["history.expire.max-snapshot-age-ms"] = String(7 * 86_400_000)
    return p^


def events_properties() -> Dict[String, String]:
    """gharchive.events' table properties beyond morca's defaults: a week of
    snapshots, and zstd 9 rather than the default level: about 13% smaller,
    for 0.35 s more write time in an hour task of 2.4 s
    (magmalake/mojo-census#28). Needs iceberg-mojo's
    `write.parquet.compression-level`; an older one ignores the property."""
    var p = _week_of_snapshots()
    p["write.parquet.compression-level"] = "9"
    return p^


def events_spec() raises -> PartitionSpec:
    """gharchive.events is partitioned by the day of `created_at`."""
    return PartitionSpec(
        0,
        [PartitionField.single(3, 1000, "created_day", parse_transform("day"))],
    )


def _month_spec(source_id: Int, name: String) raises -> PartitionSpec:
    return PartitionSpec(
        0,
        [PartitionField.single(source_id, 1000, name, parse_transform("month"))],
    )


def repo_stats_schema() raises -> Schema:
    return Schema.parse(REPO_STATS_SCHEMA)


def repo_stats_spec() raises -> PartitionSpec:
    """By the month of `as_of`: about four refreshes a partition."""
    return _month_spec(2, "as_of_month")


def activity_schema() raises -> Schema:
    return Schema.parse(ACTIVITY_SCHEMA)


def activity_spec() raises -> PartitionSpec:
    """By the month of `day`."""
    return _month_spec(2, "month")


def releases_schema() raises -> Schema:
    return Schema.parse(RELEASES_SCHEMA)


def releases_spec() raises -> PartitionSpec:
    return _month_spec(2, "month")


def activity_repos_schema() raises -> Schema:
    return Schema.parse(ACTIVITY_REPOS_SCHEMA)


def tags_schema() raises -> Schema:
    return Schema.parse(TAGS_SCHEMA)


def contributors_schema() raises -> Schema:
    return Schema.parse(CONTRIBUTORS_SCHEMA)


def repo_versions_schema() raises -> Schema:
    return Schema.parse(REPO_VERSIONS_SCHEMA)


comptime ISSUES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"number","required":true,"type":"long"},'
    '{"id":3,"name":"kind","required":true,"type":"string"},'
    '{"id":4,"name":"state","required":true,"type":"string"},'
    '{"id":5,"name":"title","required":true,"type":"string"},'
    '{"id":6,"name":"labels","required":false,"type":'
    '{"type":"list","element-id":7,"element":"string","element-required":true}},'
    '{"id":8,"name":"author","required":false,"type":"string"},'
    '{"id":9,"name":"comments","required":true,"type":"long"},'
    '{"id":10,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":11,"name":"updated_at","required":true,"type":"timestamptz"},'
    '{"id":12,"name":"closed_at","required":false,"type":"timestamptz"},'
    '{"id":13,"name":"merged_at","required":false,"type":"timestamptz"},'
    '{"id":14,"name":"fetched_at","required":true,"type":"timestamptz"}]}'
)
"""One row per issue or pull request of a census repository (mojo_issues),
as GitHub had it when last fetched: `kind` is `issue` or `pr`, `state`
`open` or `closed`. Titles only, no bodies."""


def issues_schema() raises -> Schema:
    return Schema.parse(ISSUES_SCHEMA)


comptime LIVE_COMMITS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"sha","required":true,"type":"string"},'
    '{"id":3,"name":"subject","required":false,"type":"string"},'
    '{"id":4,"name":"committed_at","required":true,"type":"timestamptz"},'
    '{"id":5,"name":"seen_at","required":true,"type":"timestamptz"}]}'
)
"""Commits to census repos' default branches as the live poller (mojo_live)
saw them: appended a poll at a time, newest last."""

comptime LIVE_HEADS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"head","required":false,"type":"string"},'
    '{"id":3,"name":"seen_at","required":true,"type":"timestamptz"}]}'
)
"""Each census repo's default-branch head at the poller's last look,
rewritten whole by a poll that saw one move."""


comptime REFRESHED_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"repo","required":true,"type":"string"},'
    '{"id":2,"name":"head","required":false,"type":"string"},'
    '{"id":3,"name":"read_at","required":false,"type":"timestamptz"},'
    '{"id":4,"name":"tried_at","required":true,"type":"timestamptz"},'
    '{"id":5,"name":"outcome","required":true,"type":"string"},'
    '{"id":6,"name":"failures","required":true,"type":"long"},'
    '{"id":7,"name":"error","required":false,"type":"string"}]}'
)
"""One row per repository mojo_refresh has tried to read again, rewritten
whole by each run that read some (`refresh.mojo`): `head` is the
default-branch head (from mojo.live_heads) its rows in mojo.commits,
mojo.repo_versions and the other history tables were last read for, and
`read_at` when; `tried_at` is the last try, `outcome` `ok` or `failed`,
`failures` the failed tries since the last `ok` (the back-off) and `error`
the last one's. A failed try keeps the `head` and `read_at` of the last
good one. A repository with no row was read only by mojo_history,
mojo_retool or mojo_versions."""


comptime MEASURES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"pipeline","required":true,"type":"string"},'
    '{"id":2,"name":"run","required":true,"type":"long"},'
    '{"id":3,"name":"name","required":true,"type":"string"},'
    '{"id":4,"name":"value","required":true,"type":"double"},'
    '{"id":5,"name":"unit","required":true,"type":"string"},'
    '{"id":6,"name":"at","required":true,"type":"timestamptz"}]}'
)
"""One row per measurement a pipeline run took of itself (#124), appended
by the step that measured it: `run` is morca's run number (0 for a run
outside morca), `name` what was measured (`embed_texts_per_s`,
`embed_model_load_s`), `value` in `unit`, `at` when. The How it works page
shows the newest of each (`measures.latest_measures`)."""


comptime DIGEST_MODULAR_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"fact_id","required":true,"type":"string"},'
    '{"id":3,"name":"kind","required":true,"type":"string"},'
    '{"id":4,"name":"product","required":true,"type":"string"},'
    '{"id":5,"name":"area","required":false,"type":"string"},'
    '{"id":6,"name":"at","required":false,"type":"timestamptz"},'
    '{"id":7,"name":"sha","required":false,"type":"string"},'
    '{"id":8,"name":"title","required":true,"type":"string"},'
    '{"id":9,"name":"body","required":false,"type":"string"},'
    '{"id":10,"name":"change","required":false,"type":"string"},'
    '{"id":11,"name":"files","required":false,"type":"long"},'
    '{"id":12,"name":"notes","required":false,"type":"boolean"},'
    '{"id":13,"name":"url","required":false,"type":"string"}]}'
)
"""One row per fact of a week of modular/modular (`weekdigest.Fact`, which
says what each column holds), written by weekly_digest's modular_week step
and partitioned by `week` (`2026-W49`), so a rerun of a week replaces its
rows."""

comptime DIGEST_DRAFTS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"draft_id","required":true,"type":"string"},'
    '{"id":3,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"status","required":true,"type":"string"},'
    '{"id":5,"name":"model","required":true,"type":"string"},'
    '{"id":6,"name":"prompt","required":true,"type":"string"},'
    '{"id":7,"name":"raw","required":false,"type":"string"},'
    '{"id":8,"name":"markdown","required":false,"type":"string"},'
    '{"id":9,"name":"facts","required":true,"type":"long"},'
    '{"id":10,"name":"bullets","required":true,"type":"long"},'
    '{"id":11,"name":"dropped","required":true,"type":"long"},'
    '{"id":12,"name":"input_tokens","required":true,"type":"long"},'
    '{"id":13,"name":"output_tokens","required":true,"type":"long"},'
    '{"id":14,"name":"calls","required":true,"type":"long"}]}'
)
"""One row per draft of a week's issue, appended by weekly_digest's
draft_issue step, so a week drafted again keeps its earlier drafts and the
newest `created_at` is the current one. `draft_id` is `<week>-<created_at
in seconds>`; `status` is `ok`, or why there is no `markdown` (`no facts`);
`prompt` is the request's system prompt and user message, and `raw` the
model's JSON as it came back, both kept for audit; `facts` counts the
facts sent, `bullets` the bullets kept and `dropped` those removed for
citing no fact of the week; the tokens are summed over `calls` requests (2
after a retry)."""


def _week_spec() raises -> PartitionSpec:
    return PartitionSpec(
        0, [PartitionField.single(1, 1000, "week", parse_transform("identity"))]
    )


def digest_modular_schema() raises -> Schema:
    return Schema.parse(DIGEST_MODULAR_SCHEMA)


def digest_modular_spec() raises -> PartitionSpec:
    """By `week`, as the pipeline is partitioned."""
    return _week_spec()


def digest_drafts_schema() raises -> Schema:
    return Schema.parse(DIGEST_DRAFTS_SCHEMA)


comptime DIGEST_ECOSYSTEM_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"kind","required":true,"type":"string"},'
    '{"id":3,"name":"rank","required":true,"type":"long"},'
    '{"id":4,"name":"repo","required":false,"type":"string"},'
    '{"id":5,"name":"value","required":true,"type":"long"},'
    '{"id":6,"name":"total","required":true,"type":"long"},'
    '{"id":7,"name":"text","required":false,"type":"string"},'
    '{"id":8,"name":"detail","required":false,"type":"string"},'
    '{"id":9,"name":"url","required":false,"type":"string"}]}'
)
"""One row per fact of a week of the Mojo ecosystem as the census sees it
(`ecosystem.EcoFact`, which says what each column holds), written by
weekly_digest's ecosystem_week step and partitioned by `week`, so a rerun
of a week replaces its rows."""


def digest_ecosystem_schema() raises -> Schema:
    return Schema.parse(DIGEST_ECOSYSTEM_SCHEMA)


def digest_ecosystem_spec() raises -> PartitionSpec:
    """By `week`, as the pipeline is partitioned."""
    return _week_spec()


comptime DIGEST_ISSUES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"issue_id","required":true,"type":"string"},'
    '{"id":3,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"title","required":true,"type":"string"},'
    '{"id":5,"name":"summary","required":true,"type":"string"},'
    '{"id":6,"name":"markdown","required":true,"type":"string"},'
    '{"id":7,"name":"html","required":true,"type":"string"},'
    '{"id":8,"name":"model","required":true,"type":"string"}]}'
)
"""One row per assembled issue of This Week in Mojo, appended by
weekly_digest's draft_issue step: the modular section's draft and the
ecosystem section, as Markdown (what an editor reads) and as the HTML the
console serves at /weekly and in /weekly/feed.xml; weekly_digest's
kit_broadcast step makes the week's newest one a draft broadcast in Kit
(`digest.broadcasts`). A week assembled again keeps its earlier rows; the newest
`created_at` is the current one. `issue_id` is the draft's id; `summary` is the first paragraph,
the feed item's description."""


def digest_issues_schema() raises -> Schema:
    """`digest.issues`', and `digest.editions`': the issues weekly_publish
    makes from a text edited after the week's issue was out, `issue_id` the
    week and the time. A week's current issue is the newest in the two. They
    are apart because morca takes no two pipelines that read what the other
    writes."""
    return Schema.parse(DIGEST_ISSUES_SCHEMA)


comptime DIGEST_SECTIONS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"source","required":true,"type":"string"},'
    '{"id":4,"name":"name","required":true,"type":"string"},'
    '{"id":5,"name":"markdown","required":true,"type":"string"}]}'
)
"""One row per generated section of a week of This Week in Mojo and run
(`sections`): `name` is its placeholder in the editor's text, `markdown`
the section, empty when it had nothing to say. `source` is `issue`
(weekly_digest, for the issue it published; weekly_publish uses the newest)
or `preview` (weekly_preview, nightly, for the week under way). A run's
rows share their `created_at`; nothing is removed."""


def digest_sections_schema() raises -> Schema:
    return Schema.parse(DIGEST_SECTIONS_SCHEMA)


comptime DIGEST_BROADCASTS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"issue_id","required":true,"type":"string"},'
    '{"id":3,"name":"broadcast_id","required":true,"type":"long"},'
    '{"id":4,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":5,"name":"subject","required":true,"type":"string"},'
    '{"id":6,"name":"how","required":true,"type":"string"}]}'
)
"""One row per week that has a draft broadcast in Kit, appended by
weekly_digest's kit_broadcast step, which makes none for a week that has
a row: at most one broadcast per week. `issue_id` is the issue it was made
from (`digest.issues`), `broadcast_id` Kit's id, and `how` is `created`,
or `found` when Kit already had a broadcast with the issue's subject."""


def digest_broadcasts_schema() raises -> Schema:
    """`digest.broadcasts`', and `digest.kit_updates`': a row each time
    weekly_publish looks at a week's broadcast, `issue_id` the issue its
    content is from (either table's) and `how` `updated` (it now has a newer
    issue), or why it was left as it was: `kept: edited in Kit`,
    `kept: scheduled or sent`, `kept: not in Kit`."""
    return Schema.parse(DIGEST_BROADCASTS_SCHEMA)


comptime DIGEST_SPOTLIGHTS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"status","required":true,"type":"string"},'
    '{"id":4,"name":"repo","required":false,"type":"string"},'
    '{"id":5,"name":"score","required":false,"type":"long"},'
    '{"id":6,"name":"week_commits","required":false,"type":"long"},'
    '{"id":7,"name":"stars_gained","required":false,"type":"long"},'
    '{"id":8,"name":"stars","required":false,"type":"long"},'
    '{"id":9,"name":"candidates","required":false,"type":"string"},'
    '{"id":10,"name":"prompt","required":false,"type":"string"},'
    '{"id":11,"name":"raw","required":false,"type":"string"},'
    '{"id":12,"name":"markdown","required":false,"type":"string"},'
    '{"id":13,"name":"model","required":false,"type":"string"},'
    '{"id":14,"name":"input_tokens","required":false,"type":"long"},'
    '{"id":15,"name":"output_tokens","required":false,"type":"long"},'
    '{"id":16,"name":"source","required":true,"type":"string"}]}'
)
"""The Spotlight of each issue of This Week in Mojo: one row per attempt,
appended by weekly_digest's spotlight step. `status` is `ok` (`repo` is
the week's spotlight and `markdown` its section), `no candidate` (no
library qualified) or `no text` (the model gave nothing usable; `raw` has
its answer). A week's newest `ok` row is its spotlight, and a week that
has one keeps it on a rerun. No library is the spotlight of two weeks: one
named by a week's `ok` row isn't a candidate for another. `candidates` is
the runners-up, best first, as `repo score` lines, for the editor.
`source` is `auto` (picked and written by the step) or `editor:<user>`
(taken from the editor's queue, `spotlight_queue`; `raw` is the text as
saved)."""


def digest_spotlights_schema() raises -> Schema:
    return Schema.parse(DIGEST_SPOTLIGHTS_SCHEMA)


comptime DIGEST_FORUM_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"week","required":true,"type":"string"},'
    '{"id":2,"name":"created_at","required":true,"type":"timestamptz"},'
    '{"id":3,"name":"status","required":true,"type":"string"},'
    '{"id":4,"name":"posts","required":true,"type":"long"},'
    '{"id":5,"name":"threads","required":true,"type":"long"},'
    '{"id":6,"name":"lines","required":true,"type":"long"},'
    '{"id":7,"name":"prompt","required":false,"type":"string"},'
    '{"id":8,"name":"answer","required":false,"type":"string"},'
    '{"id":9,"name":"markdown","required":false,"type":"string"},'
    '{"id":10,"name":"model","required":true,"type":"string"},'
    '{"id":11,"name":"input_tokens","required":true,"type":"long"},'
    '{"id":12,"name":"output_tokens","required":true,"type":"long"}]}'
)
"""One row per attempt at a week's forum section of This Week in Mojo
(`forum`), appended by weekly_digest's forum step: the posts and threads of
the week it read, the prompt, the model's answer, how many threads the
section has and its Markdown. `status` is `ok`, or why there is no
section. A week's section is its newest `ok` row."""


def digest_forum_schema() raises -> Schema:
    return Schema.parse(DIGEST_FORUM_SCHEMA)


comptime DIGEST_BLOG_FEEDS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"url","required":true,"type":"string"},'
    '{"id":2,"name":"name","required":true,"type":"string"},'
    '{"id":3,"name":"site","required":false,"type":"string"},'
    '{"id":4,"name":"active","required":true,"type":"boolean"},'
    '{"id":5,"name":"added_at","required":true,"type":"timestamptz"},'
    '{"id":6,"name":"added_by","required":false,"type":"string"},'
    '{"id":7,"name":"checked_at","required":true,"type":"timestamptz"},'
    '{"id":8,"name":"status","required":true,"type":"string"},'
    '{"id":9,"name":"error","required":false,"type":"string"},'
    '{"id":10,"name":"items","required":true,"type":"long"},'
    '{"id":11,"name":"new_posts","required":true,"type":"long"}]}'
)
"""The blogs This Week in Mojo follows, one row per feed, as blog_feeds
last read them: the editor's list (`blog_list`, edited at /editor/blogs;
`active` false while paused), and what the read found: `status` `ok`,
`paused` (not read) or `failed` (`error` says why: an HTTP status, a
timeout, a body that is no feed), the `items` the feed had and the
`new_posts` it added. Rewritten whole by each run; a feed removed from the
list is gone from it."""


def digest_blog_feeds_schema() raises -> Schema:
    return Schema.parse(DIGEST_BLOG_FEEDS_SCHEMA)


comptime DIGEST_BLOG_POSTS_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"link","required":true,"type":"string"},'
    '{"id":2,"name":"feed","required":true,"type":"string"},'
    '{"id":3,"name":"blog","required":true,"type":"string"},'
    '{"id":4,"name":"title","required":true,"type":"string"},'
    '{"id":5,"name":"published","required":false,"type":"timestamptz"},'
    '{"id":6,"name":"description","required":false,"type":"string"},'
    '{"id":7,"name":"first_seen","required":true,"type":"timestamptz"},'
    '{"id":8,"name":"hidden","required":true,"type":"boolean"}]}'
)
"""The posts of the blogs This Week in Mojo follows (`blogs.Post`), one row
per `link`, written by blog_feeds: `feed` is its feed's URL
(`digest.blog_feeds`) and `blog` its name, `title` without the blog's name
in front, `description` as text, `first_seen` the run that first stored it
and `hidden` whether the editor left it out of the issue (/editor/blogs;
the issue reads the editor's list itself, so a change made after the last
run counts). Rewritten whole by each run: a post's first `first_seen` is
kept, and the posts of a feed removed from the list are dropped."""


def digest_blog_posts_schema() raises -> Schema:
    return Schema.parse(DIGEST_BLOG_POSTS_SCHEMA)


def measures_schema() raises -> Schema:
    return Schema.parse(MEASURES_SCHEMA)


def live_commits_schema() raises -> Schema:
    return Schema.parse(LIVE_COMMITS_SCHEMA)


def live_heads_schema() raises -> Schema:
    return Schema.parse(LIVE_HEADS_SCHEMA)


def refreshed_schema() raises -> Schema:
    return Schema.parse(REFRESHED_SCHEMA)


def repo_embeddings_schema() raises -> Schema:
    return Schema.parse(REPO_EMBEDDINGS_SCHEMA)


def repo_deps_schema() raises -> Schema:
    return Schema.parse(REPO_DEPS_SCHEMA)


def dep_forks_schema() raises -> Schema:
    return Schema.parse(DEP_FORKS_SCHEMA)


def dep_names_schema() raises -> Schema:
    return Schema.parse(DEP_NAMES_SCHEMA)


comptime FORGE_PACKAGES_SCHEMA = (
    '{"schema-id":0,"type":"struct","fields":['
    '{"id":1,"name":"package","required":true,"type":"string"},'
    '{"id":2,"name":"as_of","required":true,"type":"date"},'
    '{"id":3,"name":"fetched_at","required":true,"type":"timestamptz"},'
    '{"id":4,"name":"version","required":true,"type":"string"},'
    '{"id":5,"name":"repo","required":false,"type":"string"},'
    '{"id":6,"name":"summary","required":false,"type":"string"},'
    '{"id":7,"name":"published_at","required":false,"type":"timestamptz"},'
    '{"id":8,"name":"first_published","required":false,"type":"timestamptz"}]}'
)
"""The packages of the mojo-forge channel on prefix.dev (`forge.ForgePackage`),
one row per package and day (mojo_forge), so a day's rows are the number of
packages published there. `version` is the latest, `published_at` when a file
of the package was last added, `first_published` when its oldest file still
there was, and `repo` the GitHub repository whose workflow
published it, from the file's attestation; null without one."""


def forge_packages_schema() raises -> Schema:
    return Schema.parse(FORGE_PACKAGES_SCHEMA)


def forge_packages_spec() raises -> PartitionSpec:
    """By the month of `as_of`, as mojo.repo_stats."""
    return _month_spec(2, "as_of_month")


def checked_schema() raises -> Schema:
    return Schema.parse(CHECKED_SCHEMA)


def repos_schema() raises -> Schema:
    return Schema.parse(REPOS_SCHEMA)


def commits_schema() raises -> Schema:
    return Schema.parse(COMMITS_SCHEMA)


def migrations_schema() raises -> Schema:
    return Schema.parse(MIGRATIONS_SCHEMA)


def json_quote(s: String) -> String:
    """`s` as a quoted, escaped JSON string."""
    comptime HEX = "0123456789abcdef"
    var out = String('"')
    var b = s.as_bytes()
    var start = 0
    for k in range(len(b)):
        var c = b[k]
        var esc: String
        if c == 0x22:
            esc = '\\"'
        elif c == 0x5C:
            esc = "\\\\"
        elif c == 0x0A:
            esc = "\\n"
        elif c == 0x0D:
            esc = "\\r"
        elif c == 0x09:
            esc = "\\t"
        elif c == 0x08:
            esc = "\\b"
        elif c == 0x0C:
            esc = "\\f"
        elif c < 0x20:
            esc = String(
                "\\u00", HEX[byte = Int(c >> 4)], HEX[byte = Int(c & 0xF)]
            )
        else:
            continue
        out += StringSpan(unsafe_from_utf8=Span(b)[start:k])
        out += esc
        start = k + 1
    out += StringSpan(unsafe_from_utf8=Span(b)[start : len(b)])
    out += '"'
    return out^


def add_ts_or_null(mut b: BatchBuilder, c: Int, micros: Int64) raises:
    """A `timestamptz` value into column `c` of `b`, or a null for 0."""
    if micros == 0:
        b.add_null(c)
    else:
        b.add_int(c, micros)


def add_str_or_null(mut b: BatchBuilder, c: Int, s: String) raises:
    """A string into column `c` of `b`, or a null for an empty one."""
    if s.byte_length() == 0:
        b.add_null(c)
    else:
        b.add_str(c, s)


def add_strs(
    mut b: BatchBuilder, list_col: Int, element: Int, items: List[String]
) raises:
    """A `list<string>` value: `items` into `element` (the list's
    `<name>.element` column), then the list `list_col` ended."""
    for ref x in items:
        b.add_str(element, x)
    b.end_list(list_col)


def warehouse() -> String:
    """The lake: MORCA_WAREHOUSE (on AWS, the public bucket), else a directory."""
    return getenv("MORCA_WAREHOUSE", "build/warehouse")


def _dataset(namespace: String, name: String) -> String:
    """The dataset name, for `load_dataset` and `table_exists`, with
    `MORCA_WAREHOUSE` set to `warehouse()` if it isn't (the console and the
    tools run without morca, on the local default)."""
    if not getenv("MORCA_WAREHOUSE"):
        _ = setenv("MORCA_WAREHOUSE", warehouse())
    return String(namespace, ".", name)


def load(namespace: String, name: String) raises -> Table:
    return load_dataset(_dataset(namespace, name))


def exists(namespace: String, name: String) raises -> Bool:
    return table_exists(_dataset(namespace, name))


def try_load(namespace: String, name: String) raises -> Optional[Table]:
    """The table, or none when it doesn't exist. One round trip to the
    store when it does (`exists` then `load` is two or three)."""
    try:
        return load(namespace, name)
    except e:
        if exists(namespace, name):
            raise e^
        return None
