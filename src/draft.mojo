"""Drafts an issue of This Week in Mojo from a week's facts with Claude.

The model only rewrites what the pipeline gathered: `bundle` is the week's
facts as JSON, each with its id, and a changelog entry that changed as
its first line, the words it gained and the words it lost, apart; `SYSTEM` asks for an
intro and up to `MOJO_BULLETS` and `MAX_BULLETS` bullets, breaking changes
first, renames and other related changes grouped into one bullet that says
when its list is partial, each naming the fact ids it rests on, as JSON
that `SCHEMA` constrains (the API's structured outputs);
`parse_draft` reads the answer and drops a bullet that cites no fact of the
week; `render` writes the Markdown an editor reviews, with each bullet's
links made from its facts, and the nightlies and releases listed from the
facts themselves. `ask` makes the request (`fetch.claude_messages`), again
on a rate limit or a server error, and `draft_week` asks a second time if
the answer isn't the JSON asked for.
"""

from fetch import claude_messages
from jscan import Range, each, field, text
from lake import json_quote
from retry import backoff_ms, log_retry, nap_ms, retryable_status
from weekdigest import MAX, MOJO, WAS, Fact


comptime MODEL = "claude-sonnet-5-5"
comptime MAX_TOKENS = 16000
"""The answer's ceiling, thinking included; a draft is about 1,500."""
comptime EFFORT = "medium"
comptime MOJO_BULLETS = 6
comptime MAX_BULLETS = 4
comptime BULLET_FACTS = 4
"""Fact ids kept per bullet."""
comptime INPUT_USD_PER_MTOK = 2.0
comptime OUTPUT_USD_PER_MTOK = 10.0
"""Claude Sonnet 5.5's prices, for the cost a run logs."""

comptime SYSTEM = (
    "You draft the section of This Week in Mojo that says what changed in"
    " the modular/modular repository, where Mojo and MAX are developed. The"
    " readers write Mojo but don't follow the repository. An editor revises"
    " your draft before anything is published, so a short, accurate draft is"
    " worth more than a complete one.\n"
    "\n"
    "The user message is one week's facts as JSON. Every fact has an `id`."
    " There are three kinds:\n"
    "- `changelog`: entries the nightly changelog gained this week. Modular"
    " wrote them for users, so they are your best material. An entry with"
    ' `"change": "added"` is new, its whole `text` news. An entry with'
    ' `"change": "changed"` was already in the changelog before the week, so'
    " readers have seen what it says. It has no `text`: `first_line` is only"
    " there to tell you which entry it is, `gained` is the runs of words it"
    " gained and `lost` the runs it lost, each run with a few unchanged words"
    " around it and `…` where the entry goes on. The news is the difference"
    " between `lost` and `gained` and nothing else: a bullet about a changed"
    " entry says what is different now (a new name, a corrected detail, an"
    " added case), never what `first_line` says. When the difference is only"
    " rewording, the entry is not news.\n"
    "- `commits`: the week's commits by area, subject lines only. Use them to"
    " judge what mattered and to notice user-visible work the changelog"
    ' doesn\'t cover yet. `"notes": true` means the commit edited the'
    " changelog. Most commits (tests, refactors, build and CI work, bringing"
    " up one specific model) are not worth a bullet.\n"
    "- `nightlies` and `releases`: context only. The issue lists them itself,"
    " so don't write bullets about them.\n"
    "\n"
    "Write:\n"
    "- `intro`: one sentence on what kind of week it was for someone who"
    " writes Mojo.\n"
    "- `mojo`: at most 6 bullets about the language, standard library,"
    " tooling and GPU support.\n"
    "- `max`: at most 4 bullets about MAX, chosen for a Mojo developer who"
    " may also use MAX: the Mojo kernels, the Python API, models and serving"
    " features a user would notice.\n"
    "\n"
    "Order each list by what a reader must act on. First the breaking"
    " changes: code that compiled before and no longer does, or that now"
    " behaves differently. Then additions and other changes. A bullet may"
    " cover several related changes, and it need not list them all: give"
    " one or two concrete examples and end with \"and more\" or \"among"
    " others\" when it leaves some out, so the reader knows the list is"
    " partial. In particular:\n"
    "- Group renames (members, parameters, functions or aliases given a new"
    " spelling, with or without a deprecated alias) into one bullet that says"
    " what kind of renaming happened and gives an example or two, rather than"
    " a bullet per renamed type.\n"
    "- Treat a list of APIs declared stable as one change.\n"
    "- When breaking changes remain that have no bullet of their own, the"
    " last breaking bullet can name them briefly (\"Also breaking: ...\")."
    " Prefer that to leaving a breaking change out.\n"
    "- Bug fixes a user may have hit (wrong results, crashes, silent"
    " misbehavior) can share one bullet per product, after the others,"
    " naming the most notable and saying there are more when there are.\n"
    "\n"
    "Each bullet is one or two plain-English sentences, or three for a"
    " grouped one, that say what changed and who it affects: what a reader"
    " can do now, or what code they need to change. Prefer one concrete"
    " example (a name, a spelling) to a list of everything. Put code names in"
    " backticks. Fewer bullets is right for a quiet week, and an empty list"
    " is right when nothing in a product would matter to a reader.\n"
    "\n"
    "Each bullet's `facts` lists the ids it rests on, one to four of them,"
    " copied exactly from the input: the changelog entry, and the commit that"
    " made the change when you can tell which it is. Cite a fact for each"
    " change the bullet names, the most important first when there are more"
    " than four. Say nothing that the cited facts don't support, and don't"
    " add version numbers, dates, names or counts that aren't in them. Keep"
    " the scope a fact states: when an entry is about one command, model,"
    " platform or backend, or says what still works as before, say so rather"
    " than making the change sound general. Don't write links or raw ids in"
    " the text; links are added from `facts`.\n"
    "\n"
    "Keep the tone of release notes written by a careful engineer: no hype"
    " words (exciting, powerful, massive, game-changing and the like), no"
    " exclamation marks, no emoji, no addressing the reader as a group."
)

comptime _BULLETS_SCHEMA = (
    '{"type":"array","items":{"type":"object","properties":{'
    '"text":{"type":"string"},'
    '"facts":{"type":"array","items":{"type":"string"}}},'
    '"required":["text","facts"],"additionalProperties":false}}'
)

comptime SCHEMA = (
    '{"type":"object","properties":{"intro":{"type":"string"},"mojo":'
    + _BULLETS_SCHEMA
    + ',"max":'
    + _BULLETS_SCHEMA
    + '},"required":["intro","mojo","max"],"additionalProperties":false}'
)


def _iso_day(micros: Int64) -> String:
    """`YYYY-MM-DD` of a time in microseconds."""
    var days = Int(micros // 86_400_000_000)
    # Howard Hinnant's civil_from_days.
    var z = days + 719468
    var era = (z if z >= 0 else z - 146096) // 146097
    var doe = z - era * 146097
    var yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    var doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    var mp = (5 * doy + 2) // 153
    var d = doy - (153 * mp + 2) // 5 + 1
    var m = mp + 3 if mp < 10 else mp - 9
    var y = yoe + era * 400 + (1 if m <= 2 else 0)
    var out = String(y, "-")
    if m < 10:
        out += "0"
    out += String(m, "-")
    if d < 10:
        out += "0"
    out += String(d)
    return out^


def _product_json(facts: List[Fact], product: String) -> String:
    """One product's changelog entries, then its commits by area in the
    order the areas first appear."""
    var out = String('{"changelog":[')
    var n = 0
    for ref f in facts:
        if f.kind != "changelog" or f.product != product:
            continue
        if n > 0:
            out += ","
        n += 1
        out += String(
            '\n{"id":', json_quote(f.id), ',"section":', json_quote(f.area),
            ',"change":', json_quote(f.change),
        )
        if f.change != "changed":
            out += String(',"text":', json_quote(f.body), "}")
            continue
        # The body is the first line, the runs gained, then `WAS` and the
        # runs lost (`weekdigest.changelog_diff`).
        var gained = f.body.copy()
        var lost = String()
        var at = f.body.find(WAS).or_else(-1)
        if at >= 0:
            lost = String(f.body[byte = at + WAS.byte_length() :])
            gained = String(f.body[byte=:at])
        var head = gained^
        var first = head.copy()
        gained = String()
        var nl = head.find("\n").or_else(-1)
        if nl >= 0:
            first = String(head[byte=:nl])
            gained = String(head[byte = nl + 1 :])
        out += String(
            ',"first_line":', json_quote(first), ',"gained":', json_quote(gained),
        )
        if lost.byte_length() > 0:
            out += String(',"lost":', json_quote(lost))
        out += "}"
    out += '],\n"commits":{'
    var areas = List[String]()
    for ref f in facts:
        if f.kind == "commit" and f.product == product and f.area not in areas:
            areas.append(f.area.copy())
    for a in range(len(areas)):
        if a > 0:
            out += ","
        out += String("\n", json_quote(areas[a]), ":[")
        n = 0
        for ref f in facts:
            if f.kind != "commit" or f.product != product or f.area != areas[a]:
                continue
            if n > 0:
                out += ","
            n += 1
            out += String('\n{"id":', json_quote(f.id), ',"subject":', json_quote(f.title))
            if f.notes:
                out += ',"notes":true'
            out += "}"
        out += "]"
    out += "}}"
    return out^


def bundle(week: String, start: Int64, facts: List[Fact]) -> String:
    """The user message: the week (`start` is its Monday, in seconds), its
    nightlies and releases, and each product's changelog entries and
    commits, as JSON."""
    var out = String(
        '{"week":', json_quote(week),
        ',"from":', json_quote(_iso_day(start * 1_000_000)),
        ',"to":', json_quote(_iso_day((start + 6 * 86400) * 1_000_000)),
        ',\n"nightlies":[',
    )
    var n = 0
    for ref f in facts:
        if f.kind == "nightly":
            if n > 0:
                out += ","
            n += 1
            out += json_quote(f.title)
    out += '],\n"releases":['
    n = 0
    for ref f in facts:
        if f.kind == "tag":
            if n > 0:
                out += ","
            n += 1
            out += json_quote(f.title)
    out += String(
        '],\n"mojo":', _product_json(facts, MOJO),
        ',\n"max":', _product_json(facts, MAX), "}",
    )
    return out^


def request_body(user: String) -> String:
    """The Messages request for a draft: `SYSTEM`, the bundle, and the
    answer constrained to `SCHEMA`. Thinking is left adaptive (the model's
    default); `"fallbacks": "default"` lets the API answer with another
    model if a safety classifier declines the request."""
    return String(
        '{"model":', json_quote(MODEL),
        ',"max_tokens":', MAX_TOKENS,
        ',"fallbacks":"default"',
        ',"output_config":{"effort":', json_quote(EFFORT),
        ',"format":{"type":"json_schema","schema":', SCHEMA, "}}",
        ',"system":', json_quote(SYSTEM),
        ',"messages":[{"role":"user","content":', json_quote(user), "}]}",
    )


@fieldwise_init
struct Answer(Copyable, Movable):
    """What a Messages reply said."""

    var error: String
    """Empty when `text` is the model's answer; else why not (the API's
    error message, or a stop reason other than `end_turn`)."""
    var text: String
    """The first text block: the JSON asked for."""
    var input_tokens: Int64
    var output_tokens: Int64


def _int(b: Span[UInt8, _], r: Range) -> Int64:
    if not r.found():
        return 0
    try:
        return Int64(Int(String(StringSpan(unsafe_from_utf8=b[r.start : r.end]))))
    except:
        return 0


def parse_reply(status: Int, body: String) -> Answer:
    """A Messages reply as an `Answer`. A refusal or an answer cut off at
    `max_tokens` is an error: its text isn't a whole draft."""
    var b = body.as_bytes()
    var all = Range(0, len(b))
    if status != 200:
        var message = text(b, field(b, field(b, all, "error"), "message"))
        return Answer(String("HTTP ", status, ": ", message), String(), 0, 0)
    var usage = field(b, all, "usage")
    var tokens_in = _int(b, field(b, usage, "input_tokens"))
    var tokens_out = _int(b, field(b, usage, "output_tokens"))
    var stop = text(b, field(b, all, "stop_reason"))
    if stop != "end_turn":
        return Answer(String("stop_reason ", stop), String(), tokens_in, tokens_out)
    for block in each(b, field(b, all, "content")):
        if text(b, field(b, block, "type")) == "text":
            return Answer(String(), text(b, field(b, block, "text")), tokens_in, tokens_out)
    return Answer(String("no text in the reply"), String(), tokens_in, tokens_out)


def ask(user: String, tries: Int = 4) raises -> Answer:
    """One draft request, tried again (up to `tries` in all, with backoff,
    or after the reply's `Retry-After`) on a rate limit or a server error;
    any other answer comes back as it is."""
    var body = request_body(user)
    var attempt = 1
    while True:
        var r = claude_messages(body)
        if not retryable_status(r.status) or attempt >= tries:
            return parse_reply(r.status, r.body)
        var wait = backoff_ms(attempt + 1, cap_ms=120_000)
        if r.retry_after > 0:
            wait = min(r.retry_after, 300) * 1000
        log_retry("claude", attempt, tries, wait, String("HTTP ", r.status))
        nap_ms(wait)
        attempt += 1


@fieldwise_init
struct Bullet(Copyable, Movable):
    var text: String
    var facts: List[String]


@fieldwise_init
struct Draft(Copyable, Movable):
    var intro: String
    var mojo: List[Bullet]
    var max: List[Bullet]
    var dropped: Int
    """Bullets left out: they cited no fact of the week, or came after the
    section's limit."""

    def bullets(self) -> Int:
        return len(self.mojo) + len(self.max)


def _bullets(
    b: Span[UInt8, _], arr: Range, known: Dict[String, Bool], limit: Int,
    mut dropped: Int,
) raises -> List[Bullet]:
    if not arr.found():
        raise Error("the draft lacks a section")
    var out = List[Bullet]()
    for item in each(b, arr):
        var words = String(text(b, field(b, item, "text")).strip())
        var ids = List[String]()
        for f in each(b, field(b, item, "facts")):
            var id = text(b, f)
            if id in known and id not in ids and len(ids) < BULLET_FACTS:
                ids.append(id^)
        if words.byte_length() == 0 or len(ids) == 0 or len(out) >= limit:
            dropped += 1
            continue
        out.append(Bullet(words^, ids^))
    return out^


def parse_draft(answer: String, facts: List[Fact]) raises -> Draft:
    """The model's JSON as a `Draft`, keeping in each bullet the ids that
    are facts of the week and dropping a bullet left with none; raises when
    the answer isn't the object asked for."""
    var b = answer.as_bytes()
    var all = Range(0, len(b))
    var intro = field(b, all, "intro")
    if not intro.found():
        raise Error("the draft is not the JSON object asked for")
    var known = Dict[String, Bool]()
    for ref f in facts:
        known[f.id] = True
    var dropped = 0
    var mojo = _bullets(b, field(b, all, "mojo"), known, MOJO_BULLETS, dropped)
    var max = _bullets(b, field(b, all, "max"), known, MAX_BULLETS, dropped)
    return Draft(String(text(b, intro).strip()), mojo^, max^, dropped)


def _month(m: StringSpan) -> String:
    var names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    try:
        return String(names[Int(String(m)) - 1])
    except:
        return String(m)


def _day_words(iso: String, year: Bool) -> String:
    """`2026-12-06` as `Dec 6`, or `Dec 6, 2026`."""
    var day = iso[byte=8:10]
    if day.startswith("0"):
        day = iso[byte=9:10]
    var out = String(_month(iso[byte=5:7]), " ", day)
    if year:
        out += String(", ", iso[byte=0:4])
    return out^


def _links(bullet: Bullet, facts: List[Fact]) -> String:
    """A bullet's sources as Markdown links: `changelog` once per page, and
    each commit by its short sha."""
    var out = String()
    var seen = List[String]()
    for ref id in bullet.facts:
        for ref f in facts:
            if f.id != id:
                continue
            var label: String
            var url = f.url.copy()
            if f.kind == "changelog":
                label = String("changelog")
            elif f.kind == "commit":
                label = String("`", f.sha[byte=:7], "`")
            else:
                label = f.title.copy()
            if url in seen:
                break
            seen.append(url.copy())
            if out.byte_length() > 0:
                out += ", "
            out += String("[", label, "](", url, ")")
            break
    return out^


def _section(title: String, bullets: List[Bullet], facts: List[Fact]) -> String:
    var out = String("## ", title, "\n\n")
    if len(bullets) == 0:
        out += "Nothing to report this week.\n\n"
        return out^
    for ref bl in bullets:
        out += String("- ", bl.text, " (", _links(bl, facts), ")\n")
    out += "\n"
    return out^


def render(
    week: String, start: Int64, draft_id: String, draft: Draft, facts: List[Fact]
) -> String:
    """The issue as Markdown: a title and a line saying it is a draft, the
    intro, the Mojo and MAX sections with each bullet's links, and the
    week's nightlies and releases, which come from the facts, not the
    model."""
    var first = _iso_day(start * 1_000_000)
    var last = _iso_day((start + 6 * 86400) * 1_000_000)
    var out = String(
        "# This Week in Mojo: ", week, "\n\n",
        "*", _day_words(first, first[byte=0:4] != last[byte=0:4]), " to ",
        _day_words(last, True), ". Draft ", draft_id, ", written by ", MODEL,
        " from ", len(facts), " facts and not yet edited or published.*\n\n",
        draft.intro, "\n\n",
    )
    out += _section("Mojo", draft.mojo, facts)
    out += _section("MAX", draft.max, facts)
    var nightlies = List[String]()
    var releases = String()
    for ref f in facts:
        if f.kind == "nightly":
            nightlies.append(f.title.copy())
        elif f.kind == "tag":
            if releases.byte_length() > 0:
                releases += ", "
            releases += String("[", f.title, "](", f.url, ")")
    out += "## Nightlies and releases\n\n"
    if len(nightlies) == 0:
        out += "No nightly shipped this week.\n"
    elif len(nightlies) == 1:
        out += String("One nightly shipped: `", nightlies[0], "`.\n")
    else:
        out += String(
            len(nightlies), " nightlies shipped, from `", nightlies[0], "` to `",
            nightlies[len(nightlies) - 1], "`.\n",
        )
    if releases.byte_length() > 0:
        out += String("\nReleased: ", releases, ".\n")
    return out^


@fieldwise_init
struct Drafted(Movable):
    """A week's draft and what it took."""

    var draft: Optional[Draft]
    """None when no request gave a draft; `error` then says why."""
    var error: String
    var prompt: String
    var raw: String
    """The model's last answer, as it came."""
    var input_tokens: Int64
    var output_tokens: Int64
    var calls: Int

    def usd(self) -> Float64:
        """What the requests cost at Sonnet 5.5's prices."""
        return (
            Float64(self.input_tokens) * INPUT_USD_PER_MTOK
            + Float64(self.output_tokens) * OUTPUT_USD_PER_MTOK
        ) / 1_000_000.0


def draft_week(week: String, start: Int64, facts: List[Fact]) raises -> Drafted:
    """Asks Claude for the week's draft, once more if the first answer
    isn't a draft (an API error that isn't worth retrying, a refusal, an
    answer cut off, JSON that doesn't parse)."""
    var user = bundle(week, start, facts)
    var out = Drafted(
        None, String(), String("system:\n", SYSTEM, "\n\nuser:\n", user), String(), 0, 0, 0,
    )
    for _ in range(2):
        var a = ask(user)
        out.calls += 1
        out.input_tokens += a.input_tokens
        out.output_tokens += a.output_tokens
        if a.error.byte_length() > 0:
            out.error = a.error.copy()
            continue
        out.raw = a.text.copy()
        try:
            out.draft = parse_draft(a.text, facts)
            out.error = String()
            return out^
        except e:
            out.error = String(e)
    return out^
