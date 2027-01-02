"""mojo.forge_packages: the packages of mojo-forge, the community channel for
Mojo packages on prefix.dev, as mojo_forge reads them each day and the
console shows them: how many there are per day, and each repo's packages.

A package's repository is the one its attestation names: prefix.dev keeps a
signed (sigstore) statement of which GitHub workflow uploaded each file, so
`zstd-mlake` is magmalake/zstd.mojo's without comparing names. The channel's
`urls` and the packages' own metadata name no repository.
"""

from morca.tables import BatchBuilder
from parquet import RecordBatch

from cols import col, i32_at, i64_at, str_at
from deps import norm_name
from jscan import Range, each, field, path, text, timestamp_micros
from lake import add_str_or_null, add_ts_or_null, forge_packages_schema, json_quote, try_load

comptime FORGE_CHANNEL = "mojo-forge"
comptime FORGE_URL = "https://prefix.dev/channels/mojo-forge"
"""The channel's page; a package's is `forge_url`."""
comptime FORGE_PAGE_SIZE = 50
"""Packages asked for at once: the most prefix.dev gives a page."""
comptime _GITHUB = "https://github.com/"


@fieldwise_init
struct ForgePackage(Copyable, Movable):
    """A row of `mojo.forge_packages`."""

    var package: String
    var as_of: Int64
    """The day it is for, days since the epoch."""
    var fetched_at: Int64
    var version: String
    """Its latest version."""
    var repo: String
    """`owner/name` of the GitHub repository that published it; "" when its
    latest file has no attestation or isn't from GitHub."""
    var summary: String
    var published_at: Int64
    """When its latest file was added, microseconds; 0 when not given."""
    var first_published: Int64
    """When its oldest file still there was added, microseconds; 0 when not
    given."""


@fieldwise_init
struct ForgePage(Copyable, Movable):
    """One page of the channel's packages."""

    var total: Int
    """How many packages the channel has, all pages together."""
    var pages: Int
    var packages: List[ForgePackage]


def forge_url(package: String) -> String:
    """The page of `package` on prefix.dev."""
    return String(FORGE_URL, "/packages/", package)


def packages_json(packages: List[ForgePackage]) -> String:
    """`packages` as a JSON list: each one's name, version and page."""
    var out = String("[")
    for i in range(len(packages)):
        ref p = packages[i]
        out.write(
            "," if i > 0 else "", '{"name":', json_quote(p.package), ',"version":', json_quote(p.version),
            ',"url":', json_quote(forge_url(p.package)), "}",
        )
    out += "]"
    return out^


def forge_query(page: Int) -> String:
    """The GraphQL request for page `page` (from 0) of the channel's
    packages, each with its latest file's attestations and its oldest
    file's date."""
    var q = String(
        '{ channel(name: "', FORGE_CHANNEL, '") { packages(limit: ', FORGE_PAGE_SIZE, ", page: ", page,
        ") { totalCount pages page { name summary lastCreatedDate latestVersion { version }",
        " variants(limit: 1) { page { attestations { page { certificateMetadata {",
        " fulcioExtensions { sourceRepositoryUri } } } } } }",
        " first: variants(limit: 1, orderBy: {byField: {field: CREATED_AT, direction: ASC}})",
        " { page { createdAt } } } } } }",
    )
    return String('{"query":', json_quote(q), "}")


def github_repo(uri: String) -> String:
    """`owner/name` of a `https://github.com/owner/name`, else ""."""
    if not uri.startswith(_GITHUB):
        return String()
    var repo = String(uri[byte = _GITHUB.byte_length() :])
    return repo if repo.count("/") == 1 else String()


def _source_repo(b: Span[UInt8, _], package: Range) raises -> String:
    """The first GitHub repository the attestations of `package`'s latest
    file name."""
    for v in each(b, path(b, package, "variants", "page")):
        for a in each(b, path(b, v, "attestations", "page")):
            var ext = path(b, a, "certificateMetadata", "fulcioExtensions")
            var repo = github_repo(text(b, field(b, ext, "sourceRepositoryUri")))
            if repo:
                return repo^
    return String()


def parse_forge(body: String, as_of: Int64, fetched: Int64) raises -> ForgePage:
    """prefix.dev's answer to `forge_query`. Raises when it isn't one (a
    GraphQL error comes with status 200 and no data)."""
    var b = body.as_bytes()
    var data = path(b, Range(0, len(b)), "data", "channel")
    var packages = field(b, data, "packages")
    var total = text(b, field(b, packages, "totalCount"))
    var pages = text(b, field(b, packages, "pages"))
    if not total or not pages:
        raise Error("prefix.dev: no packages in its answer: ", String(body[byte = : min(len(b), 300)]))
    var out = List[ForgePackage]()
    for p in each(b, field(b, packages, "page")):
        var first = Int64(0)
        for v in each(b, path(b, p, "first", "page")):
            first = timestamp_micros(b, field(b, v, "createdAt"))
        out.append(ForgePackage(
            text(b, field(b, p, "name")),
            as_of,
            fetched,
            text(b, path(b, p, "latestVersion", "version")),
            _source_repo(b, p),
            text(b, field(b, p, "summary")),
            timestamp_micros(b, field(b, p, "lastCreatedDate")),
            first,
        ))
    return ForgePage(Int(total), Int(pages), out^)


def forge_batch(rows: List[ForgePackage]) raises -> RecordBatch:
    """`rows` as a batch of `mojo.forge_packages`."""
    var b = BatchBuilder(forge_packages_schema())
    var c_package = b.col("package")
    var c_as_of = b.col("as_of")
    var c_fetched = b.col("fetched_at")
    var c_version = b.col("version")
    var c_repo = b.col("repo")
    var c_summary = b.col("summary")
    var c_published = b.col("published_at")
    var c_first = b.col("first_published")
    for ref r in rows:
        b.add_str(c_package, r.package)
        b.add_int(c_as_of, r.as_of)
        b.add_int(c_fetched, r.fetched_at)
        b.add_str(c_version, r.version)
        add_str_or_null(b, c_repo, r.repo)
        add_str_or_null(b, c_summary, r.summary)
        add_ts_or_null(b, c_published, r.published_at)
        add_ts_or_null(b, c_first, r.first_published)
    return b^.build()


def forge_rows(b: RecordBatch) raises -> List[ForgePackage]:
    """The rows of a scanned `mojo.forge_packages` batch."""
    var out = List[ForgePackage]()
    var c_package = col(b, "package")
    var c_as_of = col(b, "as_of")
    var c_fetched = col(b, "fetched_at")
    var c_version = col(b, "version")
    var c_repo = col(b, "repo")
    var c_summary = col(b, "summary")
    var c_published = col(b, "published_at")
    var c_first = col(b, "first_published")
    for r in range(b.num_rows):
        out.append(ForgePackage(
            str_at(b.column(c_package), r),
            i32_at(b.column(c_as_of), r),
            i64_at(b.column(c_fetched), r),
            str_at(b.column(c_version), r),
            str_at(b.column(c_repo), r),
            str_at(b.column(c_summary), r),
            i64_at(b.column(c_published), r),
            i64_at(b.column(c_first), r),
        ))
    return out^


struct Forge(Copyable, Movable):
    """The channel as the console shows it."""

    var days: List[Int64]
    """The days, oldest first: from the first upload to the day before
    `counted_from`, then the days read."""
    var counts: List[Int64]
    """How many packages the channel had on each."""
    var counted_from: Int64
    """The first day read. The counts before it are from when the packages
    of that day were first uploaded, so one removed by then isn't in them."""
    var latest: List[ForgePackage]
    """The packages of the newest day, by name."""

    def __init__(out self):
        self.days = List[Int64]()
        self.counts = List[Int64]()
        self.counted_from = 0
        self.latest = List[ForgePackage]()


def summarize_forge(rows: List[ForgePackage]) raises -> Forge:
    """The packages per day and the newest day's, from the rows of
    `mojo.forge_packages` in any order. The days before the first one read
    count its packages by when their oldest file was added."""
    var out = Forge()
    var per = Dict[Int64, Int64]()
    var last = Int64(0)
    for ref r in rows:
        per[r.as_of] = per.get(r.as_of, 0) + 1
        last = max(last, r.as_of)
    if len(per) == 0:
        return out^
    var read = List[Int64]()
    for d in per.keys():
        read.append(d)
    sort(read)
    out.counted_from = read[0]
    var uploads = Dict[Int64, Int64]()
    var day = out.counted_from
    for ref r in rows:
        if r.as_of == out.counted_from and r.first_published > 0:
            var d = r.first_published // 86_400_000_000
            uploads[d] = uploads.get(d, 0) + 1
            day = min(day, d)
    var total = Int64(0)
    while day < out.counted_from:
        total += uploads.get(day, 0)
        out.days.append(day)
        out.counts.append(total)
        day += 1
    for d in read:
        out.days.append(d)
        out.counts.append(per[d])
    for ref r in rows:
        if r.as_of == last:
            out.latest.append(r.copy())
    for i in range(1, len(out.latest)):
        var j = i
        while j > 0 and out.latest[j - 1].package > out.latest[j].package:
            out.latest.swap_elements(j - 1, j)
            j -= 1
    return out^


def read_forge_rows() raises -> List[ForgePackage]:
    """Every row of mojo.forge_packages; none before mojo_forge has run."""
    var rows = List[ForgePackage]()
    var t = try_load("mojo", "forge_packages")
    if t and t.value().metadata.has_current_snapshot:
        for b in t.value().scan().to_batches():
            rows.extend(forge_rows(b))
    return rows^


def read_forge() raises -> Forge:
    """`summarize_forge` of mojo.forge_packages."""
    return summarize_forge(read_forge_rows())


def forge_repos(latest: List[ForgePackage]) -> Dict[String, String]:
    """The repository that published each of the packages `latest`, by the
    package's name as `deps.resolve` compares it (`norm_name`); those with
    none left out."""
    var out = Dict[String, String]()
    for ref p in latest:
        if p.repo:
            out[norm_name(p.package)] = p.repo
    return out^


@fieldwise_init
struct ForgeWeek(Copyable, Movable):
    """What the channel published in a week."""

    var total: Int
    """The packages it had at the week's end."""
    var new: List[ForgePackage]
    """The ones first published in the week, by name."""
    var updated: List[ForgePackage]
    """The older ones with a file added in the week, by name, each as of the
    last such file the census saw."""


def forge_week(rows: List[ForgePackage], first_day: Int) raises -> Optional[ForgeWeek]:
    """The week of seven days from `first_day`, from the rows of
    `mojo.forge_packages`. New packages go by the date of their first file,
    not by comparing two days' rows, so a week before mojo_forge first ran
    has them too. None when the newest row is from before the week's last day
    (mojo_forge behind, or never run), or the channel had no package yet."""
    var lo = Int64(first_day) * 86_400_000_000
    var hi = Int64(first_day + 7) * 86_400_000_000
    var latest = summarize_forge(rows).latest.copy()
    if len(latest) == 0 or latest[0].as_of < Int64(first_day + 6):
        return None
    # Each package's newest file of the week, on whichever day it was seen:
    # one added after the week hides it from the later days' rows.
    var last = Dict[String, ForgePackage]()
    for ref r in rows:
        if r.published_at < lo or r.published_at >= hi:
            continue
        if r.package not in last or last[r.package].published_at < r.published_at:
            last[r.package] = r.copy()
    var out = ForgeWeek(0, List[ForgePackage](), List[ForgePackage]())
    for ref p in latest:
        if p.first_published >= hi:
            continue
        out.total += 1
        if p.first_published >= lo:
            out.new.append(last[p.package].copy() if p.package in last else p.copy())
        elif p.package in last:
            out.updated.append(last[p.package].copy())
    if out.total == 0:
        return None
    return out^
