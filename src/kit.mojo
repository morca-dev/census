"""Kit (kit.com), where This Week in Mojo is sent from: weekly_digest's
kit_broadcast step puts each week's issue into Kit as a draft broadcast
through API v4, and an editor sends it from there. Nothing here sends.

At most one broadcast per week, two ways: `digest.broadcasts` records the
broadcast made for each week, and before making one Kit's own list is read
for a broadcast with the issue's subject (`find_subject`), so a run that
made one and failed before recording it doesn't make a second.

weekly_publish updates a week's draft with a newer issue, and only one that
still holds what was put in it (`Broadcast.kept`): one edited in Kit is the
editor's, and one scheduled or sent is past changing."""

from jscan import Range, each, field, text
from lake import json_quote

comptime SITE = "https://mojourney.dev"


def _int(b: Span[UInt8, _], r: Range) -> Int64:
    if not r.found():
        return 0
    try:
        return Int64(Int(String(StringSpan(unsafe_from_utf8=b[r.start : r.end]))))
    except:
        return 0


def preview(summary: String, limit: Int = 150) -> String:
    """`summary` cut to `limit` bytes at a space, with an ellipsis when cut:
    the line an inbox shows after the subject."""
    var s = String(summary.strip())
    if s.byte_length() <= limit:
        return s^
    var b = s.as_bytes()
    var cut = limit
    while cut > 0 and b[cut] != 0x20:
        cut -= 1
    if cut == 0:
        cut = limit
    # Back off a UTF-8 continuation byte, so the cut is on a character.
    while cut > 0 and (b[cut] & 0xC0) == 0x80:
        cut -= 1
    return String(
        String(StringSpan(unsafe_from_utf8=Span(b)[0:cut])).rstrip(" ,;:"), "…"
    )


def content_html(week: String, html: String) -> String:
    """The broadcast's body: a link to the issue on the site, then the
    issue's HTML. Kit's template adds the unsubscribe link and address."""
    return String(
        "<p><em><a href=\"", SITE, "/weekly/", week,
        "\">Read this issue on mojourney.dev</a></em></p>\n", html,
    )


def broadcast_body(
    week: String, issue_id: String, subject: String, summary: String, html: String
) -> String:
    """The JSON for `POST /v4/broadcasts`: a draft (`send_at` null), not
    published on Kit's web feed (`public` false), to all subscribers (no
    `subscriber_filter`, which Kit takes as everyone)."""
    return String(
        '{"subject":', json_quote(subject),
        ',"preview_text":', json_quote(preview(summary)),
        ',"description":', json_quote(String("This Week in Mojo ", week, ", issue ", issue_id)),
        ',"content":', json_quote(content_html(week, html)),
        ',"public":false,"send_at":null}',
    )


def broadcast_id(body: String) raises -> Int64:
    """The id in a `{"broadcast": {"id": …}}` reply; raises without one."""
    var b = body.as_bytes()
    var id = _int(b, field(b, field(b, Range(0, len(b)), "broadcast"), "id"))
    if id <= 0:
        raise Error("no broadcast id in Kit's reply: ", body[byte = 0 : min(body.byte_length(), 300)])
    return id


def _raw(b: Span[UInt8, _], obj: Range, key: String) -> String:
    """A value as it is written in the JSON, `null` when absent."""
    var r = field(b, obj, key)
    if not r.found():
        return "null"
    return String(StringSpan(unsafe_from_utf8=b[r.start : r.end]))


def _text(b: Span[UInt8, _], obj: Range, key: String) -> String:
    """A string value, "" when null or absent."""
    return String() if _raw(b, obj, key) == "null" else text(b, field(b, obj, key))


@fieldwise_init
struct Broadcast(Copyable, Movable):
    """What `GET /v4/broadcasts/<id>` says of one."""

    var status: String
    var scheduled: Bool
    var public: Bool
    var subject: String
    var preview: String
    var content: String
    var email_address: String
    """As JSON: a string or `null`."""

    def kept(self, was: String, new: String) -> String:
        """Why it must be left as it is, "" when it may be updated. `was` is
        the content last put in it (`content_html`), `new` what would be."""
        if self.status != "draft" or self.scheduled or self.public:
            return "kept: scheduled or sent"
        var now = self.content.strip()
        if now != was.strip() and now != new.strip():
            return "kept: edited in Kit"
        return ""


def parse_broadcast(body: String) raises -> Broadcast:
    _ = broadcast_id(body)
    var b = body.as_bytes()
    var o = field(b, Range(0, len(b)), "broadcast")
    return Broadcast(
        _text(b, o, "status"), _raw(b, o, "send_at") != "null", _raw(b, o, "public") == "true",
        _text(b, o, "subject"), _text(b, o, "preview_text"), _text(b, o, "content"),
        _raw(b, o, "email_address"),
    )


def update_body(
    was: Broadcast, week: String, issue_id: String, was_summary: String, summary: String, html: String
) -> String:
    """The JSON for `PUT /v4/broadcasts/<id>`: the new issue's content, still
    a draft. The subject and sender are sent back as Kit has them, and so is
    the preview text if it isn't the one made from `was_summary`. The
    template and the recipients are left out, which keeps them."""
    var line = was.preview
    if not line or line == preview(was_summary):
        line = preview(summary)
    return String(
        '{"subject":', json_quote(was.subject),
        ',"preview_text":', json_quote(line),
        ',"description":', json_quote(String("This Week in Mojo ", week, ", issue ", issue_id)),
        ',"content":', json_quote(content_html(week, html)),
        ',"email_address":', was.email_address,
        ',"public":false,"send_at":null}',
    )


@fieldwise_init
struct ListPage(Copyable, Movable):
    """One page of `GET /v4/broadcasts`."""

    var found: Int64
    """The id of a broadcast with the subject looked for, or 0."""
    var status: String
    """That broadcast's `status` (`draft`, …)."""
    var next: String
    """The cursor of the next page, or empty on the last."""


def find_subject(body: String, subject: String) -> ListPage:
    """Looks through one page of Kit's broadcast list for `subject`."""
    var b = body.as_bytes()
    var all = Range(0, len(b))
    for r in each(b, field(b, all, "broadcasts")):
        if text(b, field(b, r, "subject")) == subject:
            return ListPage(_int(b, field(b, r, "id")), text(b, field(b, r, "status")), String())
    var p = field(b, all, "pagination")
    var more = field(b, p, "has_next_page")
    var next = String()
    if more.found() and String(StringSpan(unsafe_from_utf8=b[more.start : more.end])) == "true":
        next = text(b, field(b, p, "end_cursor"))
    return ListPage(0, String(), next^)


def kit_error(status: Int, body: String) -> String:
    """Kit's error reply (`{"errors": ["…"]}`) as one line."""
    var b = body.as_bytes()
    var msgs = String()
    for r in each(b, field(b, Range(0, len(b)), "errors")):
        if msgs:
            msgs += "; "
        msgs += text(b, r)
    if not msgs:
        msgs = String(body[byte = 0 : min(body.byte_length(), 300)])
    return String("Kit answered HTTP ", status, ": ", msgs)
